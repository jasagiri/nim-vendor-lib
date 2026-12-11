# G2 変異検出: vendor_lib.nim

- 対象: `src/nim_vendor_lib/vendor_lib.nim`
- E テスト: `tests/test_vendor_lib.nim`
- 道具: nim-muter 0.1.0 (`nim_muter.json`)
- 測定環境: macOS arm64, Nim 2.2.8
- 測定日: 2026-10-01

| 測定 | killed | survived | score |
|---|---|---|---|
| ADR-VENDORLIB-0003 実装直後 | 2 | 6 | 25.0% |
| 1 文字 subdir の境界テスト追加後 | 3 | 5 | 37.5% |

## 生き残った変異

| 位置 | 変異 | 判定 | 理由 |
|---|---|---|---|
| 59:33, 59:35 | `windowsName.len > 0` の ROR / CVR | 許容 (この環境で到達不能) | `when defined(windows)` 分岐。macOS ホストではコンパイルされず、テストから到達できない。Windows CI が無い限り殺せない |
| 65:31, 65:33 | `linuxName.len > 0` の ROR / CVR | 許容 (この環境で到達不能) | 同上。Linux 分岐 |
| 62:33 | `macosPath.len > 0` → `> 1` | 許容 | 境界は長さ 1 の `macosPath`。1 文字の絶対パス (`/`) はライブラリを指し得ないため、利用上意味のある入力が存在しない |

## lazy_dynlib.nim (ADR-VENDORLIB-0004)

- E テスト: `tests/test_lazy_dynlib.nim`
- 未測定 (2026-11-07)

## library_shadow.nim (ADR-VENDORLIB-0006)

- E テスト: `tests/test_library_shadow.nim`
- 未測定 (2026-12-11)
