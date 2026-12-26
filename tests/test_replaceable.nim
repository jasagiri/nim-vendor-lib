## E tests for ADR-VENDORLIB-0007: a running program exchanges a C library.
import std/[unittest, os, osproc, strutils]
import nim_vendor_lib/replaceable

const libExt = when defined(macosx): ".dylib" elif defined(windows): ".dll" else: ".so"

let dir = getTempDir() / ("replaceable_" & $getCurrentProcessId())
createDir(dir)

proc build(name, source: string): string =
  ## A shared library built from `source`; its path.
  let c = dir / (name & ".c")
  writeFile(c, source)
  result = dir / ("lib" & name & libExt)
  # A new file, moved into place: writing over a mapped library breaks the program that uses it.
  let fresh = result & ".new"
  let (output, code) = execCmdEx("cc -shared -fPIC -o " & quoteShell(fresh) & " " & quoteShell(c))
  doAssert code == 0, output
  moveFile(fresh, result)

type IntProc = proc (): cint {.cdecl.}

let one = build("one", "static int n = 0; int answer(void) { return 1; } int count(void) { return ++n; }")
let two = build("two", "static int n = 0; int answer(void) { return 2; } int count(void) { return ++n; } int extra(void) { return 20; }")
let poor = build("poor", "int other(void) { return 3; }")

suite "ADR-VENDORLIB-0007: exchange a library while the program runs":
  test "Given no library was loaded, When a function is asked for, Then it is an error that names it":
    # SPEC: ADR-VENDORLIB-0007#1
    var lib: ReplaceableLib
    var answer: BoundProc
    try:
      discard lib.at(answer, "answer", IntProc)
      check false
    except AssertionDefect as e:
      check "answer" in e.msg

  test "Given a build in use, When another build is loaded, Then the next call goes there":
    # SPEC: ADR-VENDORLIB-0007#2
    var lib: ReplaceableLib
    var answer: BoundProc
    check lib.load(one, ["answer"]).kind == lkNew
    check lib.at(answer, "answer", IntProc)() == 1
    check lib.load(two, ["answer"]).kind == lkNew
    check lib.at(answer, "answer", IntProc)() == 2

  test "Given a build in use, When a path without a library or a build without a needed function is loaded, Then it says which and the old build stays":
    # SPEC: ADR-VENDORLIB-0007#3
    var lib: ReplaceableLib
    var answer, count: BoundProc
    check lib.load(one, ["answer"]).kind == lkNew
    check lib.at(answer, "answer", IntProc)() == 1
    let gone = lib.load(dir / "libnone" & libExt, ["answer"])
    check gone.kind == lkMissing and gone.missing == dir / "libnone" & libExt
    let lacks = lib.load(poor, ["other", "answer"])
    check lacks.kind == lkLacks and lacks.missing == "answer"
    check lib.at(answer, "answer", IntProc)() == 1
    check lib.at(count, "count", IntProc)() >= 1      # looked up only now, in the old build

  test "Given a build in use, When it is loaded again, Then nothing changes and it says so":
    # SPEC: ADR-VENDORLIB-0007#4
    var lib: ReplaceableLib
    var count: BoundProc
    check lib.load(two, ["count"]).kind == lkNew
    let before = lib.at(count, "count", IntProc)()
    check lib.load(two, ["count"]).kind == lkSame
    check lib.at(count, "count", IntProc)() == before + 1

  test "Given the file of the build in use was exchanged, When its path is loaded, Then lkNew means the new code and lkSame the old":
    # SPEC: ADR-VENDORLIB-0007#5
    var lib: ReplaceableLib
    var answer: BoundProc
    let path = build("moving", "int answer(void) { return 5; }")
    check lib.load(path, ["answer"]).kind == lkNew
    check lib.at(answer, "answer", IntProc)() == 5
    check build("moving", "int answer(void) { return 6; }") == path
    let again = lib.load(path, ["answer"]).kind
    when defined(linux): check again == lkSame       # glibc goes by the name
    elif defined(macosx): check again == lkNew
    check lib.at(answer, "answer", IntProc)() == (if again == lkNew: 6 else: 5)

  test "Given a pointer to a function of the first build, When another build is in use, Then the pointer still works":
    # SPEC: ADR-VENDORLIB-0007#6
    var lib: ReplaceableLib
    var answer: BoundProc
    check lib.load(one, ["answer"]).kind == lkNew
    let kept = lib.at(answer, "answer", IntProc)
    check lib.load(two, ["answer"]).kind == lkNew
    check kept() == 1

  test "Given the first build lacks a function, When the second has it, Then it can be called without a start of the program":
    # SPEC: ADR-VENDORLIB-0007#2
    var lib: ReplaceableLib
    var extra: BoundProc
    check lib.load(one, []).kind == lkNew
    expect AssertionDefect: discard lib.at(extra, "extra", IntProc)
    check lib.load(two, ["extra"]).kind == lkNew
    check lib.at(extra, "extra", IntProc)() == 20

removeDir(dir)
