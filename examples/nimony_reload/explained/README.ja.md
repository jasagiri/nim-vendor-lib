# 動いているプログラムが使う C のライブラリも、替えられるか

> 想定読者: Nim を読めて、動画か題名だけを見た人。live reload のコードは読んでいない (聞いて確かめたのではなく、そう想定した)。省いたもの: 差し替えの内部のしくみ (PR の `doc/live_reload.md` にある)。目安: 3 分。

[English](README.md) · [動画 18](https://github.com/nim-lang/nimony/pull/3651#issuecomment-8109041263) · [ソース](https://github.com/jasagiri/nim-vendor-lib/tree/main/examples/nimony_reload)

**替えられる。新しいビルドを古いものの横に読み込み、求める関数がすべてあるときだけ切り替える。**

## 一枚で

![上から下へ順に並べた手順と、途切れない 2 本の帯 (使っているコードと、データ)](figures/story.ja.svg)

左の帯はコードで、数字は「これから呼ぶと、どの段のコードに届くか」。右の帯はデータ。どちらも、上から下まで動き続ける 1 つのプロセスのもの。

| 変わるもの | 残るもの | なぜ残せるか |
|---|---|---|
| `step` と、使うライブラリのビルド | プログラム。step 3 では版 2 のライブラリも | `load` は、先に名前を探し、最後に切り替える |

## 順に見る

### 1. ライブラリの版 1

C のライブラリ (版 1) の関数を呼ぶプログラム。

### 2. 版 2 と、もう 1 つの関数

ライブラリを版 2 に替え、もう 1 つの関数も使う。

<!-- output: diff2 -->
```diff
> var addAt {.threadvar.}: BoundProc
...
<   discard engine.load("./libengine.1" & ext, ["answer"])
<   echo "step1 ", answer()
>   discard engine.load("./libengine.2" & ext, ["answer", "add"])
>   echo "sum ", engine.at(addAt, "add", Add)(1, 2)
>   echo "step2 ", answer()
```

どちらも版 2 の答えになった。answer は 2、sum は 203。

<!-- source: recorded.txt -->
```
 11.26 | step1 1
 11.32 $ nifexec reload nimcache/n/enghoh0lq/enghoh0lq.asm.nif
         applied in 289.3 ms (build 239.8 ms, link 48.4 ms, program stopped 1.1 ms)
         changed: step.0.enghoh0lq
         exit code 0
 12.17 | sum 203
 12.17 | step2 2
```

### 3. 版 3 には関数が足りない

今度は版 3。ただし、版 3 に無い関数も求める。

<!-- output: diff3 -->
```diff
<   discard engine.load("./libengine.2" & ext, ["answer", "add"])
<   echo "sum ", engine.at(addAt, "add", Add)(1, 2)
<   echo "step2 ", answer()
>   let r = engine.load("./libengine.3" & ext, ["answer", "nope"])
>   echo r.kind, " ", r.missing
>   echo "step3 ", answer()
```

足りない関数の名前を挙げて断り、版 2 を使い続ける。

<!-- source: recorded.txt -->
```
 23.43 | step2 2
 24.13 $ nifexec reload nimcache/n/enghoh0lq/enghoh0lq.asm.nif
         applied in 747.8 ms (build 648.7 ms, link 97.4 ms, program stopped 1.7 ms)
         changed: step.0.enghoh0lq
         exit code 0
 24.34 | lkLacks nope
 24.34 | step3 2
```

## なぜ続けられるか

差し替えで `step` が替わり、新しい `step` は別のファイルを指定する。`load` はそれを開き、関数を 1 つずつ名前で探す。step 2 の答えは 2 つとも版 2 のもの。`answer` は版の番号を返す。`add(1, 2)` は 1 + 2 に版の番号の 100 倍を足すので、203 になる。

## どこまでできるか

- 確かめるのは名前だけ。同じ名前で引数が違っていても、気づけない。
- 古いビルドが自分のメモリーに持つ値は、新しいビルドには移らない。
- ライブラリ nim-vendor-lib が要り、PR には入っていない。
- 出力は動画の収録そのもの (macOS arm64)。目で追えるように、公開しているソースより間隔を長くしてある。`$` の行の時刻は、打った時でなく、答えが出た時。時間や回数は、動かすたびに変わる。

05 や 16 のような番号は、ほかの例を指す: [01〜14](https://github.com/jasagiri/nimony/tree/live-examples/examples/live)、[15〜22](https://github.com/nim-lang/nimony/pull/3651#issuecomment-8109041263)。

## 理解度チェック

1. step 3 は適用されたのに、`answer` は 2 のまま。なぜか。
<details><summary>答え</summary>コードは新しいが、ライブラリは替わっていない。版 3 に <code>nope</code> が無いので、版 2 を使い続ける。</details>

2. 版 3 にも `answer` はある。それだけでも使わないのはなぜか。
<details><summary>答え</summary>2 つのビルドが混ざってしまうから。全部そろうか、替えないかのどちらかにする。</details>

3. 版 3 の `add(1, 2)` はいくつになるか。
<details><summary>答え</summary>303。1 + 2 + 3 * 100。</details>

## 動かしてみる

PR で加わる `nifexec` を含む nimony が要る。動かし方は、この例の [README](https://github.com/jasagiri/nim-vendor-lib/blob/main/examples/nimony_reload/README.md) にある。
