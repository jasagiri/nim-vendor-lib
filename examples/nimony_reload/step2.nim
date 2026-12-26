# Another build of the library, and a function that the program did not use before.
import std/syncio
import nim_vendor_lib/replaceable
proc msleep(us: cuint): cint {.importc: "usleep", cdecl, discardable.}
const ext = when defined(macosx): ".dylib" else: ".so"
type
  Answer = proc (): cint {.cdecl.}
  Add = proc (a, b: cint): cint {.cdecl.}
var engine {.threadvar.}: ReplaceableLib
var answerAt {.threadvar.}: BoundProc
var addAt {.threadvar.}: BoundProc
proc answer(): cint = engine.at(answerAt, "answer", Answer)()
proc step(i: int) =
  discard engine.load("./libengine.2" & ext, ["answer", "add"])
  echo "sum ", engine.at(addAt, "add", Add)(1, 2)
  echo "step2 ", answer()
  flushFile stdout
proc main() =
  var i = 0
  while i < 400:
    step i
    msleep 50000
    inc i
main()
