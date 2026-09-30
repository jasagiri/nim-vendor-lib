# ADR-VENDORLIB-0003: Absolute vendorDir Is Used Verbatim
**ADR ID**: ADR-VENDORLIB-0003

## Status
Accepted

## Date
2026-10-01

## Context

ADR-VENDORLIB-0001 は `vendorDynlib()` を CWD 相対パス (`./vendor/lib/...`) に固定し、Negative に「バイナリは正しいディレクトリから起動する必要がある」を残した。

`~/.local/bin` に置く CLI (例: `ja-prose-lint` が `libsudachi_c` をロードする) は任意の CWD から起動されるため、この制約を満たせない。利用側が絶対パスを渡そうとしても、従来の実装は無条件に `./` を前置するため `.//opt/...` という壊れたパスになっていた。

## Decision

`vendorDir` が絶対パス (`std/os.isAbsolute`) のときは `./` を前置せず、そのまま使う。相対パスの挙動は変えない。

1. 絶対パスの `vendorDir` は `<vendorDir>[/<subdir>]/lib<name>.<ext>` になる
2. `subdir` は相対・絶対いずれでも同じ規則で連結する
3. Windows は従来どおり前置なし

絶対パスの決め方 (インストール先の選択) は利用側の責務とし、このモジュールは受け取ったパスを加工しない。

## Consequences

### Positive
- インストール済みバイナリが CWD に依存せず vendor ライブラリをロードできる
- 既存の相対パス利用者に影響がない

### Negative
- 絶対パスはコンパイル時に埋め込まれるため、ライブラリを移動したら再ビルドが必要

## References
- ADR-VENDORLIB-0001: Vendor Dynamic Library Path Resolution
- tests/test_vendor_lib.nim (`SPEC: ADR-VENDORLIB-0003#1`, `#2`)
