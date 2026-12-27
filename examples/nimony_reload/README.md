# Video 18: the C library is replaced as well

Video 18 in [the comment on nimony#3651](https://github.com/nim-lang/nimony/pull/3651#issuecomment-8109041263).

[Explained on one page](explained/README.md), with a figure and what was printed in the video ([Japanese](explained/README.ja.md)); `explained/dist/` has it as HTML.

| File | In the video |
|---|---|
| `engine.c` | The C library. It is built three times, as build 1, 2 and 3 |
| `step1.nim` | The program as it is started, with build 1: the answer is 1 |
| `step2.nim` | Takes build 2 and uses a second function: the answer is 2, the sum 203 |
| `step3.nim` | Asks build 3 for a function that it does not have: refused by name, build 2 stays in use |

`tools/check_nimony_reload.sh` runs all steps. It needs a nimony with `nifexec`, which
[nimony#3651](https://github.com/nim-lang/nimony/pull/3651) adds. The video pauses longer between two rounds of the loop.
