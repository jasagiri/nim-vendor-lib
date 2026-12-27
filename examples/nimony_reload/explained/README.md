# Can the C library under a running program be replaced as well?

> Written for: someone who can read Nim and has seen the video, or only its title, but has not read the code of the live reload (assumed, not asked). Left out: how a reload works inside, which is in `doc/live_reload.md` of the pull request. Time: 3 minutes.

[日本語](README.ja.md) · [Video 18](https://github.com/nim-lang/nimony/pull/3651#issuecomment-8109041263) · [Source](https://github.com/jasagiri/nim-vendor-lib/tree/main/examples/nimony_reload)

**Yes. The new build is loaded next to the old one, and the program switches only if it has all the functions that are asked for.**

## On one page

![The steps from top to bottom, beside two lanes that never break: the code in use and the data](figures/story.en.svg)

The left lane is the code: the number is the step whose code new calls reach. The right lane is the data. Both belong to one process, which runs from top to bottom.

| What changes | What stays | Why it can stay |
|---|---|---|
| `step`, and which build of the library is in use | The program; in step 3 build 2, too | `load` looks up the names first and switches last |

## Step by step

### 1. Build 1 of the library

A program calls a function of a C library, build 1.

### 2. Build 2, one more function

Take build 2 of the library, and use a second function.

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

Both come from build 2 now: the answer is 2, the sum 203.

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

### 3. Build 3 lacks a function

Build 3, and a function that it does not have.

<!-- output: diff3 -->
```diff
<   discard engine.load("./libengine.2" & ext, ["answer", "add"])
<   echo "sum ", engine.at(addAt, "add", Add)(1, 2)
<   echo "step2 ", answer()
>   let r = engine.load("./libengine.3" & ext, ["answer", "nope"])
>   echo r.kind, " ", r.missing
>   echo "step3 ", answer()
```

The library is refused, with the name of what it lacks. Build 2 stays in use.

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

## Why it goes on

The reload replaces `step`, and the new `step` names another file. `load` opens it and looks for each function by name. Both results of step 2 come from build 2: `answer` returns the number of the build, and `add(1, 2)` is 1 + 2 plus 100 times that number, 203.

## Where it ends

- Only names are looked up. If a function has the same name and other parameters, nobody notices.
- What the old build keeps in its own memory does not move over to the new one.
- Needs the library nim-vendor-lib; the pull request does not contain it.
- The outputs are from the recording of the video (macOS arm64). Its pauses are longer than in the published source, so that one can follow. The time at `$` is when the answer came, not when the command was given. Times and counts differ from run to run.

Numbers such as 05 or 16 are other examples: [01 to 14](https://github.com/jasagiri/nimony/tree/live-examples/examples/live), [15 to 22](https://github.com/nim-lang/nimony/pull/3651#issuecomment-8109041263).

## Check yourself

1. In step 3 the reload is applied, but `answer` still says 2. Why?
<details><summary>Answer</summary>The code is new, the library is not. Build 3 lacks <code>nope</code>, so build 2 stays in use.</details>

2. Build 3 has `answer`. Why is not at least that one taken from it?
<details><summary>Answer</summary>Then two builds would be in use at once. It is all or nothing.</details>

3. What would `add(1, 2)` be with build 3?
<details><summary>Answer</summary>303: 1 + 2 + 3 * 100.</details>

## Run it

It needs a nimony with `nifexec`, which the pull request adds. How to start it is in the [README](https://github.com/jasagiri/nim-vendor-lib/blob/main/examples/nimony_reload/README.md) of the example.
