# ADR-VENDORLIB-0001: Vendor Dynamic Library Path Resolution
**ADR ID**: ADR-VENDORLIB-0001

## Status
Accepted

## Date
2026-04-05

## Context

macOS で Nim の `{.dynlib: "libfoo.dylib".}` pragma は `dlopen("libfoo.dylib")` を呼ぶ。ベアネームの場合、dlopen は以下のみを検索する:

1. `$DYLD_LIBRARY_PATH` (SIP 制限あり)
2. `LC_RPATH` エントリ
3. `/usr/local/lib`, `/usr/lib`

MonoRepo 内の各プロジェクトは `vendor/lib/` にプリビルド共有ライブラリを配置するが、上記検索パスに含まれないためロードに失敗する。

### 試行した解決策と棄却理由

1. **`DYLD_LIBRARY_PATH` 環境変数** -- macOS SIP でユーザーバイナリでも効果が不安定。プロセス起動時の外部設定に依存し脆弱
2. **`/usr/local/lib` へのシンボリックリンク** -- sudo 要求、マシン固有、チーム共有不可
3. **`install_name_tool` でバイナリに rpath 追加** -- Nim の dynlib は dlopen 経由のため、バイナリのリンク時依存には直接効かない
4. **`@rpath` トークン + `{.passL: "-Wl,-rpath,..."}` 注入** -- LLM の ggml バックエンドプラグイン検索と競合。`@executable_path/vendor/lib/tts` rpath 追加で ggml が vendor 側の古いバージョンを発見し CPU バックエンドが見つからない致命的エラー

### 根本問題

- Nim の `{.dynlib.}` は **コンパイル時定数文字列** のみ受け付ける
- macOS の dlopen はパスにスラッシュが含まれるとシステムパス検索をスキップし、指定パスから直接解決する
- `./` プレフィックス付きの相対パスなら CWD から解決される
- vendor dylib 内の推移的依存 (`@rpath/libggml.0.dylib` 等) は dylib 自体の `@loader_path` rpath で同ディレクトリから解決可能

## Decision

### CWD 相対パス方式

`foundation/nim-vendor-lib` パッケージを作成し、`vendorDynlib()` コンパイル時関数で CWD 相対パスを生成する。

```nim
import nim_vendor_lib
const qwen3TtsLib = vendorDynlib("qwen3tts", vendorDir = "vendor/lib/tts")
# macOS: "./vendor/lib/tts/libqwen3tts.dylib"
# Linux: "./vendor/lib/tts/libqwen3tts.so"
```

### 設計原則

1. **CWD 相対パス** (`./vendor/lib/xxx/libfoo.dylib`) -- dlopen がパスとして認識、バイナリの rpath に影響なし
2. **用途別サブディレクトリ分離** -- TTS は `vendor/lib/tts/`、VLM は `vendor/lib/vlm/` で LLM の ggml バックエンドと衝突しない
3. **推移的依存は `@loader_path`** -- vendor dylib に `install_name_tool` で設定。同ディレクトリの依存を自動解決
4. **バイナリの rpath を汚染しない** -- ggml プラグイン検索等の副作用を防止
5. **未提供ライブラリはスタブ dylib** -- Nim の dynlib は遅延ロードだが、一部の条件で即座にロードされるケースがあるため安全策

### パッケージ API

```nim
proc vendorDynlib*(baseName: string, vendorDir = "vendor/lib",
                   subdir = ""): string {.compileTime.}

proc systemDynlib*(baseName: string, macosPath = "",
                   linuxName = "", windowsName = ""): string {.compileTime.}

template addVendorRpath*(vendorDir = "vendor/lib")  # 将来の @rpath 方式用に保持
```

## Consequences

### Positive
- **17+ FFI ファイル**の dylib パス問題を統一的に解決
- 各ファイルの移行は 2-3 行の変更のみ (`import` + `const` 変更)
- LLM の ggml バックエンドとの競合が完全に解消
- クロスプラットフォーム対応 (macOS, Linux, Windows)
- `{.strdefine.}` パターンとの完全互換

### Negative
- **CWD 依存** -- バイナリは正しいディレクトリから起動する必要がある
- スタブ dylib の保守コスト (未提供ライブラリ用)

### Migration
- cusinart-model-runner: 7 FFI ファイル移行完了
- 他プロジェクト (probe-device, nim-cuda-compute 等): 段階的に移行予定

## References
- macOS `dlopen(3)` manpage -- パス解決ルール
- Nim `lib/system/dyncalls.nim` -- `nimLoadLibrary` = `dlopen(path, RTLD_NOW)`
- ADR-0172: IG Voice Trait Synthesis (TTS 動作確認の動機)

## 訂正 (2026-12-11)

- Context の「macOS の dlopen はパスにスラッシュが含まれるとシステムパス検索をスキップし、指定パスから直接解決する」は事実と違う (RC-1)。`DYLD_LIBRARY_PATH` が置かれていると、dyld はスラッシュのあるパス (相対・絶対とも) でも、その各フォルダで同じファイル名を先に探す。測った結果と対処は ADR-VENDORLIB-0006 (RC-5)。
