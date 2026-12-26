# A build that lacks a function: it is refused, and the one in use goes on.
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
  let r = engine.load("./libengine.3" & ext, ["answer", "nope"])
  echo r.kind, " ", r.missing
  echo "step3 ", answer()
  flushFile stdout
proc main() =
  var i = 0
  while i < 400:
    step i
    msleep 50000
    inc i
main()
