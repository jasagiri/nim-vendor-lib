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

## unique_names.nim (ADR-VENDORLIB-0009)

- E テスト: `tests/test_unique_names.nim`
- 設定: `tests/mutation/unique_names.json` (`nim-muter run --config tests/mutation/unique_names.json`)
- 測定環境: macOS 27.2.1 arm64, Nim 2.4.4, nim-muter 0.2.27
- 測定日: 2026-12-28

| 測定 | killed | survived | compileError |
|---|---|---|---|
| 実装直後 (全 107 件) | 71 | 27 | 9 |
| 試験を足し、要らない 2 行を消した後 (生き残りのあった 14 行の 31 件だけ) | 27 | 3 | 1 |

最初の測定で、`@loader_path` の rpath を足す処理を消しても試験が通っていた。rpath の無いプログラムから開く試験を足した。

生き残りは次のとおり。行番号は 2 回目の測定のもの。

| 位置 | 変異 | 判定 | 理由 |
|---|---|---|---|
| 82、142 | `checkDir = true` → `false` | 許容 | 読めないフォルダは空に見え、82 は「.dylib が無い」、142 は後の `moveDir` で失敗する |
| 139 | `fileExists or symlinkExists` → `and` | 許容 | ふつうのファイルなら、後の `moveDir` が失敗して元のファイルは残る |
| 177、152 | `len > 0` → `len > 1`・`>= 0` | 許容 | 1 文字の誤りの文や道は無い。空の道の `removeDir` は何もしない |
| 39 | `p.close()` を消す | 許容 | 短いコマンドで、すぐ終わる |
| 49 | 走査の始まりと終わり | 許容 | 名前は `lib` で始まり、点の次の文字は範囲の中にある |
| 67 | `at > 0` の境界と `and` | 許容 | otool の行は、どちらの条件も一緒に成り立つ |
| 154 | 片付けの失敗を書き足す処理を消す | 許容 | 自分で作ったフォルダを消せない場面を作れない |

作り直しの判断 (印と一覧) を足した後に、その行だけを測った (51 件、2026-12-28)。killed 35、survived 8、時間切れ 1、compileError 7。時間切れは、ファイルの一覧を空にする変異で `shasum` が標準入力を待つもの (元のコードでは、一覧が空なら先に止まる)。

生き残り 8 件のうち 1 件は、リンクの行き先を印に足す処理を消すものだった。中身の照合で足りるので、処理のほうを消した。残りは、上の表と同じ `checkDir`・`fileExists or symlinkExists`・`partial.len` の 5 件と、`return ""` を既定値 (同じ空の文字列) にする 2 件で、どれも許容。その後に足した「一覧のファイルが揃っているか」の確かめは、試験だけで変異は測っていない。

## link_vendored.nim (ADR-VENDORLIB-0009)

- E テスト: `tests/test_link_vendored.nim`
- 設定: `tests/mutation/link_vendored.json`
- 測定環境と測定日: unique_names.nim と同じ

13 件のうち killed 2、survived 3、runError 2 (試験がコンパイルに失敗して例外で終わったもので、見つけたのと同じ)、compileError 6。生き残りの 1 件は、vendor に無いライブラリの知らせを消すもので、試験を足した。残り 2 件は、上へたどる繰り返しの終わりの条件で、根のフォルダの確かめが先に止めるので許容。
