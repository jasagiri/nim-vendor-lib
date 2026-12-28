# ADR-VENDORLIB-0008: どこから起動しても vendor のライブラリを読み、外したフォルダのほかのライブラリも残す
**ADR ID**: ADR-VENDORLIB-0008

## Status
Accepted (2026-12-28、jasagiri の指示「読み手が止まった箇所はライブラリとして吸収できるなら吸収して下さい」による。形は AI が決めた)

## Date
2026-12-28

## Author
drafted by Claude Opus 5.6

## Context

ADR-VENDORLIB-0006 の `relaunchWithoutShadowing` を紹介する記事を読んだ人が、2 つの所で止まった。どちらも、macOS arm64 で試すと実際に困ることだった [測った 2026-12-28]。

- `relaunchWithoutShadowing(["vendor/lib"])` は、相対パスを作業フォルダだけから見る。ほかのフォルダから起動すると vendor のフォルダが見つからず、「隠すものは無い」と答えて、別のライブラリが読まれたまま続いた。`addVendorRpath` の rpath はプログラムの場所から見るので、結んだライブラリの vendor はそこにある。
- 隠しているフォルダは丸ごと外れる。パッケージマネージャのフォルダ (`/opt/homebrew/lib`) を外すと、そこにだけある別のライブラリも、名前だけでは開けなくなった。

ADR-VENDORLIB-0006 の測定では、`DYLD_FALLBACK_LIBRARY_PATH` のフォルダは vendor を隠さない。dyld は、ライブラリが自分のパスに無いときだけ、そこを見る (`man dyld`)。

### 要件

- 起動した場所によって、黙って別のライブラリが読まれることが無い。
- 外したフォルダにだけあるライブラリは、名前で開ける。
- そのために、vendor のパスが開けないときに同じ名前の別のファイルが読まれる道を増やさない。

### 選択肢

- A: 相対の vendor のフォルダを、作業フォルダとプログラムの場所の両方から見る。外したフォルダは `DYLD_FALLBACK_LIBRARY_PATH` に移す。
- B: 絶対パスだけを受け付け、相対パスは `error` にする。
- C: 外したフォルダから、vendor と名前の重なるファイルを除いたリンクのフォルダを作り、探す変数に入れる。

### トレードオフ

- A は、呼ぶ側の書き方を変えない。フォルダを移すと、vendor のパスが開けないときに、外したはずの同じ名前のファイルが読まれる。作業フォルダに vendor が無い場合がこれに当たるので、そのときは移さない。
- B は、記事と README の書き方を使えなくする。
- C は、書ける場所と後始末が要る。

## 支配軸

仮説の層は「実装」(ローダーの振る舞い。測定とテストで確かめる)。支配軸は目的適合性 (vendor のライブラリが読まれること)。ほかのライブラリが見つかることは二次の条件で、両立しない場合は前者を採る。

## Decision

A を採る。

## 規則

1. **(MUST)** `relaunchWithoutShadowing`・`withoutShadowing`・`foreignVendorImages` は、相対の vendor のフォルダを、作業フォルダとプログラムのあるフォルダの両方から見る。
2. **(MUST)** macOS の `relaunchWithoutShadowing` は、外したフォルダを `DYLD_FALLBACK_LIBRARY_PATH` の先頭に移す。そこにだけあるライブラリは、名前で開ける。
3. **(MUST)** 相対の vendor のフォルダが、プログラムの場所にあって作業フォルダに無いときは、2 を行わない。`./vendor/lib/…` は開けずに終わり、外したフォルダの同じ名前のファイルは読まれない。
4. **(MUST)** macOS の `shadowingFile(path)` は、`path` にファイルが無ければ `DYLD_FALLBACK_LIBRARY_PATH` も見る。`open<名>` と `replaceable` の `load` は、その答えに従って読み込みを断る。

E テストは `tests/test_library_shadow.nim` の後半の組。

## 決めないこと

- Linux で、外したフォルダのほかのライブラリを残すこと。ld.so には、最後に見る変数が無い。結んだライブラリは `addVendorRpath` の `DT_RPATH` が先に見られるので、起動し直さなくても vendor が読まれる。
- `vendorDynlib` の相対パスを、プログラムの場所から開くこと。作業フォルダからのパスとする約束は ADR-VENDORLIB-0001 のまま。絶対パスは ADR-VENDORLIB-0003 で渡せる。
- `{.dynlib.}` で結んだライブラリのファイルが vendor に無いとき。変数にある同じ名前のものが読まれうる。

## 採らなかった案

- B と C (上のトレードオフ)。

## Consequences

- 記事と README の 1 行が、起動した場所によらず働く。
- 起動し直した後は、子のプロセスにも `DYLD_FALLBACK_LIBRARY_PATH` が渡る。
- 2023 年秋より前の SDK で組んだプログラムは、この変数が無いときに `/usr/local/lib` と `/usr/lib` を見る。起動し直すと、その既定は外したフォルダに置き換わる。
