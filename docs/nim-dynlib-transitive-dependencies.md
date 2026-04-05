# Nim の {.dynlib.} と推移的依存 — C/C++ ライブラリをベンダリングする際の落とし穴

Nim で C/C++ の共有ライブラリをラップするとき、`{.dynlib.}` pragma は最も手軽な手段だ。
しかし、ラップ対象のライブラリが別の共有ライブラリに依存している場合（推移的依存）、
実行時に突然 "image not found" や "undefined symbol" で落ちる。

この記事では、なぜそれが起きるのか、プラットフォームごとに何が違うのか、
そしてどう対処すればよいのかを解説する。

## Nim の dynlib は何をしているのか

まず前提を整理する。Nim の `{.dynlib.}` は一般的なリンカ連携ではない。

```nim
proc tts_init(): cint {.cdecl, importc, dynlib: "libqwen3tts.dylib".}
```

このコードをコンパイルすると、Nim は C コードとして以下のようなものを生成する:

```c
// 疑似コード
void* lib = dlopen("libqwen3tts.dylib", RTLD_NOW);
tts_init = dlsym(lib, "tts_init");
```

つまり **コンパイル時にリンカへライブラリを渡しているのではなく、実行時に `dlopen()` で動的にロードしている**。
これは通常の `-lfoo` リンクとは根本的に異なる。

### 通常のリンクとの違い

| | 通常の動的リンク (`-lfoo`) | Nim の `{.dynlib.}` |
|---|---|---|
| 依存の記録 | ELF/Mach-O の `DT_NEEDED` に記録 | 記録されない |
| 推移的依存の解決 | リンカが自動解決 | **自動解決されない** |
| `ldd` / `otool -L` での確認 | 表示される | **表示されない** |
| シンボル解決のタイミング | ロード時（ld.so / dyld） | `dlopen()` 呼び出し時 |

この違いが、推移的依存の問題を引き起こす。

## 推移的依存とは何か

具体例で説明する。音声合成ライブラリ `libqwen3tts` をラップするとしよう。

```
libqwen3tts.dylib
  └── libggml.0.dylib  （推論エンジン）
        └── libggml-metal.dylib  （Metal GPU バックエンド）
```

`libqwen3tts` は内部で `libggml` のシンボルを呼んでいる。
通常の動的リンクなら、OS のリンカがこの依存チェーンを自動的に解決する。

しかし Nim の `{.dynlib.}` は `dlopen("libqwen3tts.dylib")` を呼ぶだけだ。
`dlopen` は `libqwen3tts` 自体はロードできても、
**`libggml` をどこから探すかは `libqwen3tts` 自身の rpath 設定に完全に依存する**。

## パス解決の3層構造

Nim で C/C++ 共有ライブラリをベンダリングする際、パス解決には3つの異なるレイヤーがある。
それぞれの責務と対処する問題が異なる。

```
┌─────────────────────────────────────────────────────┐
│  Layer 1: nim.cfg                                   │
│  「Nim コンパイラがソースとリンカオプションを見つける」 │
│  → コンパイル時の問題を解決                           │
├─────────────────────────────────────────────────────┤
│  Layer 2: nim-vendor-lib                            │
│  「dlopen が対象ライブラリを見つける」                 │
│  → Nim バイナリ → ベンダーライブラリ間のパス解決      │
├─────────────────────────────────────────────────────┤
│  Layer 3: ライブラリ自身の rpath                     │
│  「ライブラリが自分の依存ライブラリを見つける」        │
│  → ベンダーライブラリ → 推移的依存間のパス解決        │
└─────────────────────────────────────────────────────┘
```

3層すべてが正しく設定されて初めて、ベンダーライブラリのロードが成功する。

---

### Layer 1: nim.cfg — コンパイル時のパス解決

nim.cfg（または config.nims）は **Nim コンパイラ自体の設定** を担う。
ライブラリのランタイムパス解決には直接関与しないが、
コンパイルとリンクを成功させるための前提条件を整える。

#### 何を解決するか

- Nim ソースの import パス（`--path`）
- C ヘッダの検索パス（`--cincludes`）
- リンカへのフラグ渡し（`--passL`）
- rpath のビルド時注入（`--passL:"-Wl,-rpath,..."` ）

#### 典型的な設定

```ini
# nim.cfg

# nim-vendor-lib の import パスを追加
--path:"../nim-vendor-lib/src"

# ベンダーライブラリの C ヘッダ
--cincludes:"vendor/include"

# rpath injection（addVendorRpath テンプレートの代替手段）
# macOS
--passL:"-Wl,-rpath,@executable_path/vendor/lib"
--passL:"-Wl,-rpath,@loader_path/vendor/lib"
# Linux
# --passL:"-Wl,-rpath,$ORIGIN/vendor/lib"
```

#### nim.cfg と config.nims の使い分け

| | nim.cfg | config.nims |
|---|---|---|
| 記法 | コンパイラフラグそのまま | NimScript |
| 条件分岐 | なし | `when defined(macosx):` 等が使える |
| 適用範囲 | 同ディレクトリ以下の全ビルド | 同左 |

プラットフォーム分岐が必要なら config.nims が便利だ:

```nim
# config.nims
when defined(macosx):
  switch("passL", "-Wl,-rpath,@executable_path/vendor/lib")
  switch("passL", "-Wl,-rpath,@loader_path/vendor/lib")
elif defined(linux):
  switch("passL", "-Wl,-rpath,$ORIGIN/vendor/lib")
```

#### この層で解決できないこと

- dlopen がベンダーライブラリを見つけること（→ Layer 2）
- ベンダーライブラリの推移的依存の解決（→ Layer 3）

nim.cfg で rpath を注入しても、それは実行バイナリの rpath に追加されるだけだ。
Nim の `{.dynlib.}` は dlopen を使うため、バイナリの rpath ではなく
**dynlib に渡すパス文字列** がロード成功の鍵になる。

---

### Layer 2: nim-vendor-lib — dlopen パスの解決

nim-vendor-lib は **Nim バイナリからベンダーライブラリへの直接パス** を解決する。
Nim の `{.dynlib.}` pragma に渡す文字列を、プラットフォームに応じて正しく生成する。

#### 何を解決するか

- ベアネーム問題（`"libfoo.dylib"` だとシステムパスしか探さない）
- `"./"` プレフィックスの付与（macOS/Linux で CWD 相対パスとして認識させる）
- プラットフォーム間のファイル名規約（`lib` prefix、拡張子）
- `addVendorRpath` による実行バイナリへの rpath injection

#### なぜ必要か

```nim
# NG: ベアネームはシステムパスのみ検索される
proc tts_init(): cint {.cdecl, importc, dynlib: "libqwen3tts.dylib".}

# NG: macOS/Linux では "./" がないと CWD を探してくれない
proc tts_init(): cint {.cdecl, importc, dynlib: "vendor/lib/libqwen3tts.dylib".}

# OK: CWD 相対パスとして明示
proc tts_init(): cint {.cdecl, importc, dynlib: "./vendor/lib/libqwen3tts.dylib".}
```

`dlopen` はパスにスラッシュが含まれているかどうかで挙動を変える。
`"./"` をつけることで「これはパスである」と dlopen に認識させ、
CWD からの相対パスとして解決させる。

#### 使い方

```nim
import nim_vendor_lib

const ttsLib = vendorDynlib("qwen3tts")
# macOS:   ./vendor/lib/libqwen3tts.dylib
# Linux:   ./vendor/lib/libqwen3tts.so
# Windows: vendor/lib/qwen3tts.dll

proc tts_init(): cint {.cdecl, importc, dynlib: ttsLib.}
```

用途別にサブディレクトリを分離することもできる:

```nim
# TTS と VLM でディレクトリを分ける（ggml バージョン競合を回避）
const ttsLib = vendorDynlib("qwen3tts", vendorDir = "vendor/lib/tts")
const vlmLib = vendorDynlib("qwen3vlm", vendorDir = "vendor/lib/vlm")
```

#### この層で解決できないこと

- `libqwen3tts` が内部で依存する `libggml` のロード（→ Layer 3）
- Nim コンパイラ自体の設定（→ Layer 1）

nim-vendor-lib は **Nim コードから直接 `{.dynlib.}` で指定するライブラリ** のパスだけを扱う。
そのライブラリが内部で依存する他のライブラリの解決は、ライブラリ自身の仕事だ。

---

### Layer 3: ライブラリ自身の rpath — 推移的依存の解決

この層は **Nim の管轄外** であり、ベンダーライブラリのビルド時に設定する。
C/C++ のビルドシステム（CMake, Meson, Makefile）の責務だ。

#### 何を解決するか

- ベンダーライブラリ間の依存（例: `libqwen3tts` → `libggml`）
- 推移的依存の連鎖（例: `libggml` → `libggml-metal`）

#### 前提: 全依存を同一ディレクトリに配置する

推移的依存を含む全ライブラリを同一ディレクトリに配置する。
これが最もシンプルで確実な方法だ。

```
vendor/lib/
├── libqwen3tts.dylib      # Nim が直接ロード（Layer 2 で解決）
├── libggml.0.dylib        # libqwen3tts の推移的依存（Layer 3 で解決）
└── libggml-metal.dylib    # libggml の推移的依存（Layer 3 で解決）
```

#### macOS: install_name_tool

```bash
# libqwen3tts が同ディレクトリの libggml を見つけられるようにする
install_name_tool -add_rpath @loader_path/ libqwen3tts.dylib

# libggml の install name を @rpath 形式にする
install_name_tool -id @rpath/libggml.0.dylib libggml.0.dylib
```

**`@loader_path` vs `@executable_path`**:

| トークン | 展開先 | 用途 |
|---|---|---|
| `@executable_path` | 実行バイナリのディレクトリ | バイナリ → ライブラリ |
| `@loader_path` | ロード元ライブラリのディレクトリ | ライブラリ → ライブラリ |
| `@rpath` | LC_RPATH エントリのリストから順に検索 | 汎用 |

推移的依存には **`@loader_path` を使う**。`@executable_path` は常に実行バイナリを指すため、
ライブラリの配置場所がバイナリと異なるディレクトリの場合に破綻する。

#### Linux: patchelf

```bash
# RUNPATH に $ORIGIN を設定（自身のディレクトリを検索パスに追加）
patchelf --set-rpath '$ORIGIN' libqwen3tts.so
```

`$ORIGIN` は macOS の `@loader_path` に相当し、ライブラリ自身のディレクトリに展開される。

**RUNPATH の注意点**: RUNPATH は推移的依存に継承されない。
`libggml.so` が更に別のライブラリに依存している場合、
`libggml.so` 自身にも `$ORIGIN` の RUNPATH を設定する必要がある。

| | RPATH (`DT_RPATH`) | RUNPATH (`DT_RUNPATH`) |
|---|---|---|
| 推移的依存に継承 | する | **しない** |
| `LD_LIBRARY_PATH` で上書き | できない | できる |
| 推奨度 | 非推奨 | 推奨 |

#### Windows

Windows の `LoadLibrary` は推移的依存を **DLL 名のみ** で検索する。
ベンダーディレクトリの DLL の推移的依存は、
実行バイナリと同じディレクトリにコピーするか、`PATH` に追加する必要がある。

#### 確認コマンド

```bash
# macOS: ライブラリの依存関係を表示
otool -L libqwen3tts.dylib
# 出力例:
#   @rpath/libggml.0.dylib (compatibility version 0.0.0, ...)
#   /usr/lib/libc++.1.dylib (...)

# macOS: rpath エントリを確認
otool -l libqwen3tts.dylib | grep -A2 LC_RPATH

# macOS: install name を確認
otool -D libggml.0.dylib
# 出力例: @rpath/libggml.0.dylib

# Linux: 依存関係と RUNPATH の確認
readelf -d libqwen3tts.so | grep -E 'NEEDED|RPATH|RUNPATH'
# 出力例:
#  0x0000000000000001 (NEEDED)  Shared library: [libggml.so.0]
#  0x000000000000001d (RUNPATH) Library runpath: [$ORIGIN]

# Linux: RUNPATH の確認・変更
patchelf --print-rpath libqwen3tts.so
```

---

## 3層の関係を整理する

```
Nim ソースコード
  │
  │ import nim_vendor_lib  ← Layer 1: nim.cfg の --path で解決
  │
  │ const lib = vendorDynlib("qwen3tts")
  │ proc tts_init() {.dynlib: lib.}
  │
  ▼
dlopen("./vendor/lib/libqwen3tts.dylib")  ← Layer 2: nim-vendor-lib が生成したパス
  │
  │ libqwen3tts の内部で libggml のシンボルを参照
  │
  ▼
dlopen("@rpath/libggml.0.dylib")  ← Layer 3: libqwen3tts 自身の rpath で解決
  │
  │ @loader_path/ → vendor/lib/ → libggml.0.dylib を発見
  │
  ▼
ロード成功
```

各層が解決する問題をまとめると:

| 層 | 何のパスを解決するか | 設定場所 | 設定タイミング |
|---|---|---|---|
| Layer 1: nim.cfg | Nim ソースの import パス、リンカフラグ | `nim.cfg` / `config.nims` | プロジェクト設定時 |
| Layer 2: nim-vendor-lib | `{.dynlib.}` に渡すパス文字列 | Nim ソースコード | FFI バインディング記述時 |
| Layer 3: ライブラリ rpath | ライブラリ間の推移的依存パス | ライブラリバイナリ自体 | ライブラリビルド時 |

## よくあるエラーと原因層

エラーメッセージから、どの層の問題かを特定できる:

| エラーメッセージ | 層 | 原因 |
|---|---|---|
| `cannot open file: nim_vendor_lib` | Layer 1 | nim.cfg に `--path` がない |
| `could not load: ./vendor/lib/libfoo.dylib` | Layer 2 | ライブラリがベンダーディレクトリにない |
| `image not found` (macOS) | Layer 2 or 3 | パスが間違っている、または推移的依存が見つからない |
| `Library not loaded: @rpath/libfoo.dylib` | Layer 3 | ライブラリの rpath に依存先ディレクトリがない |
| `undefined symbol: foo_bar` | Layer 3 | 推移的依存がロードされていない |
| `cannot open shared object file` (Linux) | Layer 2 or 3 | ライブラリが検索パスにない |
| `The specified module could not be found` (Windows) | Layer 2 or 3 | DLL が検索パスにない |

**Layer 2 と Layer 3 の切り分け方**: Nim が直接ロードするライブラリが見つからないなら Layer 2。
そのライブラリは見つかるが、その依存が見つからないなら Layer 3。

```bash
# Layer 2 の確認: ベンダーディレクトリにファイルが存在するか
ls -la vendor/lib/libqwen3tts.dylib

# Layer 3 の確認: ライブラリの依存が解決可能か
otool -L vendor/lib/libqwen3tts.dylib   # macOS
ldd vendor/lib/libqwen3tts.so           # Linux
```

## トラブルシューティング: dlopen のトレース

どの層の問題かわからない場合、dlopen のトレースが最も確実だ:

```bash
# macOS: ロードされるライブラリを全表示
DYLD_PRINT_LIBRARIES=1 ./my_app 2>&1 | head -20

# macOS: 検索パスの詳細を表示
DYLD_PRINT_SEARCHING=1 ./my_app 2>&1

# Linux: 検索パスの詳細を表示
LD_DEBUG=libs ./my_app 2>&1 | grep -E 'trying|calling'

# Linux: dlopen 呼び出しをシステムコールレベルでトレース
strace -e trace=openat ./my_app 2>&1 | grep '\.so'
```

## Nim の dynlib が抱える構造的課題

Nim の `{.dynlib.}` が `dlopen` を使うことには、推移的依存以外にも影響がある:

- **`ldd` で依存を追跡できない**: Nim バイナリの ELF ヘッダには `DT_NEEDED` が記録されないため、
  `ldd` の出力は不完全になる。パッケージマネージャによる依存解析も機能しない。
- **バージョニングが手動**: 通常の動的リンクでは `soname` (`libfoo.so.1`) によるバージョン管理が自動化されるが、
  Nim の dynlib ではライブラリ名の文字列を自分で管理する必要がある。
- **デバッガとの相性**: `gdb` がシンボル情報を正しく認識しないことがある。

[RFC #58](https://github.com/nim-lang/RFCs/issues/58) はこの問題の解決を提案しているが、
クロスプラットフォームの一貫性と、dlopen ならではの柔軟性（オプショナルな依存のロードなど）
とのトレードオフがあり、現時点では未実装のままだ。

## まとめ

Nim で C/C++ ライブラリをベンダリングする際のパス解決は3層に分かれる:

| 層 | やること | ツール |
|---|---|---|
| **Layer 1** | nim.cfg で import パスとリンカフラグを設定 | `nim.cfg` / `config.nims` |
| **Layer 2** | `{.dynlib.}` に CWD 相対パスを渡す | `nim-vendor-lib` の `vendorDynlib()` |
| **Layer 3** | ライブラリに rpath を埋め込む | `install_name_tool` (macOS) / `patchelf` (Linux) |

エラーが起きたらまず **どの層の問題か** を特定する。
ライブラリのメタデータ（`otool -L` / `readelf -d`）を確認する習慣をつけておくと、
トラブルシューティングの時間を大幅に短縮できる。

## 参考資料

- [Nim RFC #58: Change dynlib handling on Linux](https://github.com/nim-lang/RFCs/issues/58)
- [Nim Issue #9203: dynlib standard tools incompatibility](https://github.com/nim-lang/Nim/issues/9203)
- [dlopen(3) Linux manual](https://man7.org/linux/man-pages/man3/dlopen.3)
- [Understanding @rpath on macOS](https://blog.krzyzanowskim.com/2018/12/05/rpath-what/)
- [macOS @executable_path, @loader_path, @rpath](https://itwenty.me/posts/01-understanding-rpath/)
