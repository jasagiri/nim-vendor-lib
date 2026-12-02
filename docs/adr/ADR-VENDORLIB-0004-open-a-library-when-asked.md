# ADR-VENDORLIB-0004: ライブラリを、プログラムの起動ではなく、求められたときに開く
**ADR ID**: ADR-VENDORLIB-0004

## Status
Accepted (2026-11-07。jasagiri が cusinart-model-runner を Linux で動かす計画で「B: 使うときに読む」を選んだ。その仕組みをここに置く)

## Date
2026-11-07

## Context

`{.importc, dynlib: path.}` は、プログラムの起動のときに、全部のライブラリと記号を開く。1 つでも無ければ、`main` より前に止まる。そこを使うコードが走らなくても止まる。

cusinart-model-runner は、LLM・ASR・TTS・埋め込みなど 8 つほどのライブラリを結んでいる。Linux の機械 (ZimaCube) で LLM だけを動かそうとすると、ほかのライブラリが無いので起動できない。

nim-cuda-compute の `ffi/loader.nim` は、同じ問題を手書きの関数の表と `std/dynlib` で解いている。同じ形を、宣言を書き換えずに使えるようにする。

## Decision

`nim_vendor_lib/lazy_dynlib` に、次の 2 つを置く。

- `{.lazyImport: <名>.}`: `{.importc, dynlib.}` の代わりに、手続きの宣言に付ける。宣言の名前・引数・export はそのままで、呼ぶ側は変わらない。
- `lazyDynlibOpen(<名>, <パス>)`: その名の `lazyImport` の後に置く。`open<名>*(): DynlibOpen` を作る。

規則:

1. `lazyImport` で結んだライブラリは、プログラムの起動では開かない。無くても、プログラムは起動する。
2. `open<名>` は、ライブラリが開けないとき、または記号が 1 つでも無いとき、`ok = false` と、無かったもの (ライブラリのパス、または最初の無い記号の名前) を返す。そのとき、どの手続きも結ばない (全部か無し)。結ばれていない手続きを呼ぶのは、プログラムの誤りとして AssertionDefect にする。
3. `open<名>` が成功した後は、同じライブラリを開き直さずに、同じ答えを返す。結ばれた手続きは、ライブラリの関数を C の呼び出し規約で呼ぶ。

開くのが失敗したことをどう扱うか (記録に書く、その機能を欠かす) は、呼ぶ側が決める。

### 採らなかった案

- **組むときの define で、結ぶライブラリを選ぶ**: cusinart-model-runner では、HTTP サーバー自身が 8 つのエンジンの部品を import していて、切り分けがサーバーの中に広がる。組み方ごとに別の実行ファイルにもなる。
- **呼ぶ側ごとに関数の表を手で書く (nim-cuda-compute の形)**: 140 ほどの宣言を表に書き直すことになり、呼ぶ側もすべて変わる。

## 安全のための例外 (jasagiri が 2026-11-07 に承認した)

- `lazyDynlibOpen` は、`symAddr` が返した番地を、宣言の手続きの型に `cast` する。動的に開いたライブラリの関数を呼ぶには、これ以外の道が無い。型の正しさは、`{.dynlib.}` のときと同じく、宣言が C の header と合っていることに頼る。

## Consequences

### Positive
- 一部のライブラリが無い機械でも、プログラムが起動する。無いことは `open` の答えで分かる。
- 宣言の書き換えは、プラグマを替えるだけで済む。

### Negative
- `open` を呼び忘れると、最初に呼んだときに AssertionDefect で止まる。起動のときに止まる今の形より、遅く分かる。
- `open` は、最初の 1 回を、スレッドが手続きを呼び始める前に済ませること。結ぶ変数を書くのは、成功した 1 回だけである。

## References
- `tests/test_lazy_dynlib.nim` (`SPEC: ADR-VENDORLIB-0004#1`、`#2`、`#3`)
- nim-cuda-compute `src/nim_cuda_compute/ffi/loader.nim` (同じ問題の、手書きの形)

## 訂正 (2026-12-02)

- Negative の「`open` は、最初の 1 回を、スレッドが手続きを呼び始める前に済ませること」は、ADR-VENDORLIB-0005 で要らなくなった (RC-5)。`open<名>` は、どのスレッドからでも同時に呼べ、`path` の式が gcsafe なら gcsafe である。
