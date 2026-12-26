# The program as it is started.
import std/syncio
import nim_vendor_lib/replaceable
proc msleep(us: cuint): cint {.importc: "usleep", cdecl, discardable.}
const ext = when defined(macosx): ".dylib" else: ".so"
type
  Answer = proc (): cint {.cdecl.}
  Add = proc (a, b: cint): cint {.cdecl.}
var engine {.threadvar.}: ReplaceableLib
var answerAt {.threadvar.}: BoundProc
proc answer(): cint = engine.at(answerAt, "answer", Answer)()
proc step(i: int) =
  discard engine.load("./libengine.1" & ext, ["answer"])
  echo "step1 ", answer()
  flushFile stdout
proc main() =
  var i = 0
  while i < 400:
    step i
    msleep 50000
    inc i
main()
