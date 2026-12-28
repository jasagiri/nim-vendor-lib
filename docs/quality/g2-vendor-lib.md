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
- 設定: `tests/mutation/library_shadow.json` (`nim-muter run --config tests/mutation/library_shadow.json`)
- 測定環境: macOS arm64, Nim 2.4 (ref:version-2-4)
- 測定日: 2026-12-11

| 測定 | killed | survived | score |
|---|---|---|---|
| 実装直後 | 32 | 31 | 50.79% |
| 読めない vendor のフォルダ・無い vendor のパス・起動し直した後の引数と印のテスト追加後 | 39 | 24 | 61.90% |

ADR-VENDORLIB-0008 で足した所 (`besideProgram`・`mayFallBack`・`shadowingFile` の最後に見る変数) は未測定 (2026-12-28)。下の表の行番号は 2026-12-11 のもの。

組めなかった変異 2 件 (76・116 の `dir / leaf` の AOR) は数に入れない。

### 生き残った変異

| 位置 | 変異 | 判定 | 理由 |
|---|---|---|---|
| 179:54, 180:23, 180:26, 180:28, 180:39, 180:58, 180:69, 181:24, 181:36 | `/proc/self/maps` の読み方 | 許容 (この環境で到達不能) | `when defined(linux)` の分岐。macOS では組まれない。Linux で流すまで殺せない |
| 172:14 | `0'u32 ..< dyldImageCount()` の 0 → 1 | 許容 (等価) | 0 番は実行ファイル自身で、vendor のライブラリではない |
| 172:20 | `..<` → `..` | 許容 (等価) | 範囲の外の番号で `_dyld_get_image_name` は NULL を返し、`isNil` で読み飛ばす |
| 194:36, 194:38 | `filesError.len > 0` の境界 | 許容 (この環境で等価) | macOS では `imagesError` が常に空なので、どちらを選んでも同じ。Linux で `/proc/self/maps` が読めないときだけ違う |
| 55:14 | `var same = false` → `true` | 許容 (等価) | すぐ後で `sameFile` の値が入る。例外のときは 59 行で `false` に戻す |
| 59:12 | 例外のときの `same = false` → `true` | 許容 (到達不能) | 両方のファイルが在ると確かめた後に `sameFile` が OSError を出すのは、その間に消されたときだけ |
| 65:14 | 読めないときの `true` → `false` | 許容 (到達不能) | `sameFileContent` は開けないと `false` を返し、例外を出さない (読めないファイルは「中身が違う」に入る) |
| 72:22 | `return ""` → `return default` | 許容 (等価) | `string` の既定は `""` |
| 75:19 | 空の項目を読み飛ばす `dir.len == 0` → `== 1` | 許容 (等価) | 空の項目は `"" / leaf` で作業フォルダの名前になり、そこにライブラリが無ければ結果は同じ。長さ 1 のフォルダ (`/`) にライブラリは置かない |
| 109:18, 137:20 | `error.len > 0` → `> 1` | 許容 (等価) | 誤りの文は常に 1 文字より長い |
| 150:22 | `kept.len == 0` → `== 1` | 許容 (等価) | 長さ 1 の探す場所 (`/`) は無い。空でないのに `delEnv` しないだけで、残す項目は同じ |
| 152:13 | `putEnv(relaunchMarker, "1")` を消す | 許容 (到達不能) | 起動し直した先でもまだ隠されているときの、2 度目を止める防御。起動し直す前に変数から外すので、テストでは起こせない。印が残らないことは 140 行の変異 (殺した) で確かめている |
| 162:24 | `deallocCStringArray(argv)` を消す | 許容 (到達不能) | `execv` が失敗したときだけ走る |
| 208:23 | `expected.len > 0` → `> 1` | 許容 (等価) | `expected` はファイルのパスで、1 文字より長い |
