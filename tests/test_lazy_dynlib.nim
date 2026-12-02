## E tests for ADR-VENDORLIB-0004: a library bound with `lazyImport` is opened
## when the program asks for it, not when the program starts.
import std/[unittest, os, osproc, typedthreads]
import nim_vendor_lib/lazy_dynlib

const libExt = when defined(macosx): ".dylib" elif defined(windows): ".dll" else: ".so"

proc buildLibrary(name, source: string): string =
  ## A shared library built from `source` in a fresh directory; its path.
  let dir = getTempDir() / ("lazy_dynlib_" & name & "_" & $getCurrentProcessId())
  createDir(dir)
  let c = dir / (name & ".c")
  writeFile(c, source)
  result = dir / ("lib" & name & libExt)
  let (output, code) = execCmdEx("cc -shared -fPIC -o " & quoteShell(result) & " " & quoteShell(c))
  doAssert code == 0, output

# The path is a variable so that each test can point the library where it wants.
var arithmeticPath = ""
proc add2(a, b: cint): cint {.lazyImport: arithmetic.}
proc mul2(a, b: cint): cint {.lazyImport: arithmetic.}
proc store(value: cint, result: ptr cint): cint {.lazyImport: arithmetic.}   # a C parameter named `result`
lazyDynlibOpen(arithmetic, arithmeticPath)

var partialPath = ""
proc present(a: cint): cint {.lazyImport: partial.}
proc absent(a: cint): cint {.lazyImport: partial.}
lazyDynlibOpen(partial, partialPath)

# A path any thread can compute: open<Name> is gcsafe when its path is.
proc threadedPath(): string = getEnv("LAZY_DYNLIB_THREADED")
proc inc3(a: cint): cint {.lazyImport: threaded.}
lazyDynlibOpen(threaded, threadedPath())

var threadedAnswers: Channel[tuple[ok: bool, path: string, called: cint]]

proc openAndCall() {.thread.} =
  let opened = openThreaded()
  threadedAnswers.send((ok: opened.ok, path: opened.path, called: (if opened.ok: inc3(4) else: 0)))

suite "ADR-VENDORLIB-0004: open a library when it is asked for":
  test "Given a program that binds a library which does not exist, When it starts, Then it runs":
    # SPEC: ADR-VENDORLIB-0004#1
    arithmeticPath = getTempDir() / ("no_such_library_" & $getCurrentProcessId() & libExt)
    check true   # reaching this line is the test: a {.dynlib.} binding would have stopped the program

  test "Given a library path that does not exist, When it is opened, Then the answer names the path and nothing is bound":
    # SPEC: ADR-VENDORLIB-0004#2
    arithmeticPath = getTempDir() / ("no_such_library_" & $getCurrentProcessId() & libExt)
    let opened = openArithmetic()
    check not opened.ok
    check opened.missing == arithmeticPath
    expect AssertionDefect:
      discard add2(1, 2)

  test "Given a library without one of the bound symbols, When it is opened, Then the answer names the symbol and nothing is bound":
    # SPEC: ADR-VENDORLIB-0004#2
    partialPath = buildLibrary("partial", "int present(int a) { return a + 1; }\n")
    let opened = openPartial()
    check not opened.ok
    check opened.path == partialPath
    check opened.missing == "absent"
    expect AssertionDefect:
      discard present(1)

  test "Given a library with every bound symbol, When it is opened, Then the bound procs call into it and opening again answers the same":
    # SPEC: ADR-VENDORLIB-0004#3
    arithmeticPath = buildLibrary("arithmetic",
      "int add2(int a, int b) { return a + b; }\nint mul2(int a, int b) { return a * b; }\n" &
      "int store(int value, int *result) { *result = value; return 1; }\n")
    let opened = openArithmetic()
    check opened.ok
    check opened.missing.len == 0
    check add2(2, 3) == 5
    check mul2(4, 5) == 20
    var stored: cint = 0
    check store(7, addr stored) == 1 and stored == 7
    check openArithmetic().ok

suite "ADR-VENDORLIB-0005: open a library from any thread":
  test "Given 8 threads, When each opens the same library at once and calls into it, Then every one gets ok, the same path and the call's value":
    # SPEC: ADR-VENDORLIB-0005#1
    let path = buildLibrary("threaded", "int inc3(int a) { return a + 3; }\n")
    putEnv("LAZY_DYNLIB_THREADED", path)
    threadedAnswers.open()
    var threads: array[8, Thread[void]]
    for t in threads.mitems: createThread(t, openAndCall)
    joinThreads(threads)
    for _ in 0 ..< threads.len:
      let a = threadedAnswers.recv()
      check a.ok
      check a.path == path
      check a.called == 7
    threadedAnswers.close()
    check openThreaded().ok and openThreaded().path == path
