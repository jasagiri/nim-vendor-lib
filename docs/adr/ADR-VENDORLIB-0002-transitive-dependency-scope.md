# ADR-VENDORLIB-0002: Transitive Dependency Resolution is Out of Scope
**ADR ID**: ADR-VENDORLIB-0002

## Status
Accepted

## Date
2026-04-05

## Context

Nim の `{.dynlib.}` は `dlopen()` を使用するため、ELF/Mach-O のリンカが管理する依存グラフに登録されない。
結果として、ベンダーライブラリ A がライブラリ B に依存する場合（例: `libqwen3tts.dylib` → `libggml.0.dylib`）、
B のロードパス解決は A 自身の install name と rpath 設定に完全に依存する。

### nim-vendor-lib が提供できること

- `addVendorRpath` による `@loader_path`/`$ORIGIN` rpath の injection
  → 実行バイナリからベンダーディレクトリを探す rpath を追加する
- `vendorDynlib` による CWD 相対パスの生成
  → 直接 `{.dynlib.}` で指定するライブラリは CWD から解決される

### nim-vendor-lib では解決できないこと

- ベンダーライブラリ自体の `LC_ID_DYLIB` / `LC_RPATH` 設定
  → ライブラリのビルド時に `install_name_tool` (macOS) や `patchelf` (Linux) で設定が必要
- 推移的依存のバージョン競合
  → 同名ライブラリの異なるバージョンが複数ベンダーディレクトリに存在する場合、
    ディレクトリ分離（ADR-0202 の設計原則 2）で対処する
- Nim の dlopen 方式の根本的制約（[RFC #58](https://github.com/nim-lang/RFCs/issues/58)）
  → `ldd` / `otool -L` で依存を追跡できない問題は Nim 言語側の課題

## Decision

推移的依存の解決はこのモジュールの範囲外とする。

利用者はベンダーライブラリのビルド時に以下を自ら対処する:

### macOS

```bash
# 推移的依存を同ディレクトリから解決するよう rpath を設定
install_name_tool -add_rpath @loader_path/ libqwen3tts.dylib

# install name を @rpath 形式に変更（推移的依存用）
install_name_tool -id @rpath/libggml.0.dylib libggml.0.dylib
```

### Linux

```bash
# RUNPATH に $ORIGIN を設定
patchelf --set-rpath '$ORIGIN' libqwen3tts.so
```

### nim-vendor-lib 側の責務

`addVendorRpath` テンプレートは、実行バイナリの rpath にベンダーディレクトリを追加する。
これにより、ベンダーライブラリが `@rpath/libfoo.dylib` 形式の依存を持つ場合でも解決できる。
ただしこれは補助的な手段であり、推移的依存の主な解決手段はライブラリ自体の `@loader_path` 設定である。

## Consequences

### Positive
- モジュールの責務が明確（パス解決と rpath injection のみ）
- ベンダーライブラリのビルドパイプラインはプロジェクト固有の要件に合わせられる

### Negative
- 利用者がベンダーライブラリの install name / rpath を自ら管理する必要がある
- トラブルシューティングに `otool -L` / `readelf -d` の知識が必要

## References
- ADR-VENDORLIB-0001: Vendor Dynamic Library Path Resolution
- [Nim RFC #58: Change dynlib handling on Linux](https://github.com/nim-lang/RFCs/issues/58)
- macOS `install_name_tool(1)` manpage
- Linux `patchelf` -- https://github.com/NixOS/patchelf
