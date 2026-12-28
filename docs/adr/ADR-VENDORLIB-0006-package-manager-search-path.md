# ADR-VENDORLIB-0006: パッケージマネージャの置いた探す場所に、vendor のライブラリを隠させない
**ADR ID**: ADR-VENDORLIB-0006

## Status
Accepted (2026-12-11、jasagiri の指示「パッケージマネージャが指定するパスも考慮した実装にできますか」と、提案 1〜5 の承認「進めてください」による。形は AI が決めた)

## Date
2026-12-11

## Author
drafted by Claude Opus 5.5

## Context

mise の nim プラグイン (asdf-nim) が、対話のシェルに `DYLD_LIBRARY_PATH=/opt/homebrew/lib` を置いた。cusinart-model-runner は vendor/lib の libllama を `-lllama` と `LC_RPATH` で結んでいたが、Homebrew の古い libllama が読まれ、`main` の前に `Symbol not found` で止まった (lessons L-0238)。

この Mac (Darwin 27、arm64) で、同じ名前の `libfoo.dylib` を vendor (1 を返す) と brew (2 を返す) に置いて測った [測った]:

| 読み方 | 変数なし | `DYLD_LIBRARY_PATH=brew` |
|---|---|---|
| `dlopen("./vendor/libfoo.dylib")` | vendor | brew |
| `dlopen("<絶対パス>/vendor/libfoo.dylib")` | vendor | brew |
| `-lfoo` と `LC_RPATH` で結ぶ | vendor | brew |
| `DYLD_FALLBACK_LIBRARY_PATH=brew` | vendor | vendor |

dyld は、パスにスラッシュがあっても、`DYLD_LIBRARY_PATH` の各フォルダで同じファイル名を先に探す。dyld は変数を起動のときに読むので、プロセスの中で変数を変えても効かない。Hardened Runtime で署名すると `DYLD_*` は無視されるが、相対パスの `dlopen` が禁止され (`relative path not allowed in hardened program`)、`vendorDynlib` の既定の形が使えなくなる [測った]。

Linux の ld.so は、スラッシュのあるパスをそのまま開く。結んだライブラリとその依存は、`DT_RPATH` → `LD_LIBRARY_PATH` → `DT_RUNPATH` の順に探す。今のリンカの既定は `DT_RUNPATH` なので、`LD_LIBRARY_PATH` が vendor より先になる [未確認: Linux では測っていない]。

### 要件

- vendor のパスとして渡したライブラリが、実際に読まれたものであること。違うものが読まれるなら、黙って動かず、何が先に読まれるかを言うこと。
- パッケージマネージャの置いた探す場所のうち、vendor を隠さないものは残す。
- 今の `vendorDynlib`・`lazyImport`・`open<名>` の書き方を変えない。

### 選択肢

- A: `open<名>` が開く前に、探す変数の中に同じ名前のファイルがないかを見て、あれば開かない。
- B: プログラムの最初に、vendor を隠すフォルダだけを変数から外して、自分を `execv` で起動し直す。
- C: 読み込まれたライブラリの一覧を vendor のフォルダと照らし、違うファイルから読まれたものを挙げる。
- D: Linux で `addVendorRpath` の rpath を `DT_RPATH` で書く (`--disable-new-dtags`)。
- E: Hardened Runtime で署名して `DYLD_*` を無視させる。
- F: 環境の側 (mise の設定) だけで直す。

### トレードオフ

- A は `lazyImport` の分しか守れないが、違うライブラリの初期化を走らせずに止まれる。
- B は、プログラムの中から vendor を勝たせる唯一の道である。ただしライブラリがプロセスを起動し直すのは意外なので、呼んだときだけ動く形にする。結んだライブラリの記号が揃わずに `main` の前に止まる場合は、B も走れない。
- C は、止められない `main` の前の読み込みを、後から見つけるだけである。
- D は、その実行ファイルの rpath の全部を `LD_LIBRARY_PATH` より先にする。
- E は相対パスの `vendorDynlib` を壊す。
- F だけでは、別のパッケージマネージャで同じことが起きる。

## Decision

A・B・C・D を採る。新しいモジュール `nim_vendor_lib/library_shadow` に置き、`nim_vendor_lib` から export する。「探す変数の中に、同じ名前で別の (中身の違う) ファイルがある」という規則は `library_shadow` の 1 か所 (`shadows`) だけが持ち、A・B・C はそれを使う。

仮説の層は「実装」(ローダーの振る舞い。測定とテストで確かめる)。支配軸は目的適合性 (vendor のライブラリが読まれること)。二次条件は整合性 (今の API と書き方を変えない) と、リスク (起動し直しは呼んだときだけ)。

## 規則

1. **(MUST)** `shadowingFile(path, searchPath)` は、`searchPath` の各フォルダに `path` と同じファイル名があり、それが `path` と別のファイルで中身 (バイト) も違うなら、最初のそれを返す。中身の同じ写し (ビルドのフォルダと、そこから写した vendor のフォルダ) は同じライブラリとする。無ければ空。スラッシュの無い名前は空 (探す変数で探すのが正しい名前だから)。`shadowingFile(path)` は macOS ではプロセスの `DYLD_LIBRARY_PATH` を使い、ほかでは空。
2. **(MUST)** `open<名>` は、`shadowingFile(path)` が空でなければライブラリを読み込まず、`ok = false`、`shadowedBy` にそのファイルを入れて返す。
3. **(MUST)** `relaunchWithoutShadowing(vendorDirs)` は、探す変数 (macOS は `DYLD_LIBRARY_PATH`、ほかは `LD_LIBRARY_PATH`) から、vendor のフォルダのファイルを隠すフォルダだけを外し、残りの順を保ったまま、同じ引数で自分を起動し直す。外すものが無ければ何もせず返る。起動し直した後もまだ隠されていれば、もう一度は起動せず `error` を返す。vendor のフォルダが無いのは隠すものが無いこととし、読めないのは `error` にする。
4. **(MUST)** `foreignVendorImages(vendorDirs)` は、読み込まれたライブラリのうち、ファイル名が vendor のフォルダのファイルと同じで、その名のどの vendor のファイルでもないものを挙げる (2 つの vendor のフォルダに同じ名前があってよい)。一覧か vendor のフォルダが読めなければ `error` に書く。
5. **(MUST)** Linux の `addVendorRpath` は `-Wl,--disable-new-dtags` を渡し、rpath を `DT_RPATH` で書く。

読み込めなかったこと・隠されていたことをどう扱うかは、呼ぶ側が決める。

## 決めないこと

- `DYLD_INSERT_LIBRARIES`・`LD_PRELOAD`・`DYLD_FRAMEWORK_PATH`・`DYLD_VERSIONED_LIBRARY_PATH` で入るもの。
- Windows (`PATH` で探す)。`relaunchWithoutShadowing` は何もせず、`foreignVendorImages` は `error` を返す。
- 結んだライブラリの記号が揃わず `main` の前に止まる場合。プログラムの中からは防げず、環境の側 (L-0238 の mise の設定) で防ぐ。

## 採らなかった案

- E: 相対パスの `vendorDynlib` を壊す (上の測定)。
- F だけ: 別のパッケージマネージャが同じ変数を置けば、また黙って違うライブラリが読まれる。F は A〜D と並べて使う。
- 開いた後に `dladdr` で読まれたファイルを確かめる: 違うライブラリの初期化が走った後で、閉じても戻らないことがある。A で開く前に止め、読まれた後のことは C で見る。

## Consequences

### Positive
- `lazyImport` のライブラリは、隠されていれば読み込まずに、隠したファイルの名前と一緒に失敗する。
- `relaunchWithoutShadowing` を `main` の最初に呼べば、パッケージマネージャの置いた探す場所を残したまま、vendor のライブラリが読まれる。結んだライブラリも、記号が揃って起動できる限り、起動し直した後は vendor のものになる (`tests/test_library_shadow.nim`)。

### Negative
- `DynlibOpen` に `shadowedBy` が増えた。読むだけの呼ぶ側は変わらない。
- 起動し直すと、プロセスの番号はそのままだが、`main` より前の副作用は 2 回起きる。
- Linux で `addVendorRpath` を使う実行ファイルは、ほかの rpath も `LD_LIBRARY_PATH` より先に探す。

## References
- `tests/test_library_shadow.nim` (`SPEC: ADR-VENDORLIB-0006#1`〜`#4`)、`tests/test_vendor_rpath.nim` (`#5`、Linux だけで走る)
- lessons L-0238 (mise の `DYLD_LIBRARY_PATH`)
- ADR-VENDORLIB-0001 (CWD 相対パス)、ADR-VENDORLIB-0004 (`lazyImport`)

## 訂正 (2026-12-11)

- 背景の「今のリンカの既定は `DT_RUNPATH` なので、`LD_LIBRARY_PATH` が vendor より先になる [未確認: Linux では測っていない]」を、ZimaCube (Linux 6.18、x86_64、gcc、Nim 2.4.2) で測った [測った]。同じ名前の `libwhich.so` を vendor/lib (1 を返す) と別のフォルダ (2 を返す) に置き、`-lwhich` で結んだ実行ファイルを `LD_LIBRARY_PATH=<別のフォルダ>` で走らせた。
  - `addVendorRpath` のまま (`(RPATH)`): 1。vendor のものが読まれた。
  - `--enable-new-dtags` を足した対照 (`(RUNPATH)`): 2。`LD_LIBRARY_PATH` のものが読まれた。
- 同じ機械で `nimble test` は rc=0。`tests/test_vendor_rpath.nim` の `#5` (`(RPATH)` があり `(RUNPATH)` が無い) と `tests/test_library_shadow.nim` も Linux で通った。

## 訂正 (2026-12-28)

- 「決めないこと」の「結んだライブラリの記号が揃わず `main` の前に止まる場合。プログラムの中からは防げず、環境の側で防ぐ」は、結んだライブラリだけのことではなかった。`{.dynlib.}` も `main` より前に記号を探すので、足りなければ `could not import` で止まり、`relaunchWithoutShadowing` に届かない [測った]。`lazyImport` で宣言し、起動し直した後に `open<名>` を呼べば避けられる [測った]。
- 結んだライブラリも、環境を直さずに防ぐ方法があった。macOS 27.2.1 (arm64) で、別のほうに記号が足りない組を作って測った [測った]。「間接」は、vendor のライブラリが使う別の vendor のライブラリが隠された場合。

| 方法 | 直接 | 間接 | 備考 |
|---|---|---|---|
| 何もしない | 止まる | 止まる | `Symbol not found` |
| vendor のファイル名と install name を、ほかに無い名前にする | 動く | 動く | 起動し直しも要らない。依存の参照も書き換え、署名し直す |
| `-weak-l` で結び、`relaunchWithoutShadowing` を呼ぶ | 動く | 止まる | vendor のほうに記号が無いときも起動時に止まらなくなる |
| Hardened Runtime と `disable-library-validation` で署名する | 動く | 動く | 相対パスの `dlopen` が使えない (選択肢 E) |
| `__RESTRICT` の節を足す | 起動しない | 起動しない | `@` で始まるパスが使えなくなる |
| `-dyld_env` で `DYLD_LIBRARY_PATH` を埋め込む | 止まる | 止まる | 環境の変数が先に使われる |

- 背景の libllama の実物の写しでも、libllama と、それが使う 6 つのライブラリの名前を変えると、`DYLD_LIBRARY_PATH=/opt/homebrew/lib` のもとで 7 つとも vendor のものが読まれた [測った]。確かめたのは起動と初期化までで、推論は走らせていない。
- 名前を変える道具は ADR-VENDORLIB-0009 が決める。
