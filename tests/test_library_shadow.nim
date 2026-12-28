## E tests for ADR-VENDORLIB-0006: a library of the same name in the loader's
## search variable (put there by a package manager) does not silently replace
## a vendored library.
import std/[unittest, os, osproc, strutils, strtabs, streams]
import nim_vendor_lib/library_shadow

const libExt = when defined(macosx): ".dylib" else: ".so"
let work = getTempDir() / ("library_shadow_" & $getCurrentProcessId())
let vendor = work / "vendor"
let brew = work / "brew"
let other = work / "other"
let srcDir = currentSourcePath().parentDir.parentDir / "src"

proc buildLibrary(dir: string, value: int) =
  ## libfoo in dir, whose which() returns value.
  createDir(dir)
  let c = dir / "foo.c"
  writeFile(c, "int which(void) { return " & $value & "; }\n")
  let installName = when defined(macosx): " -install_name @rpath/libfoo.dylib" else: ""
  let (output, code) = execCmdEx("cc -shared -fPIC" & installName & " -o " &
    quoteShell(dir / ("libfoo" & libExt)) & " " & quoteShell(c))
  doAssert code == 0, output

proc buildProgram(name, source: string): string =
  result = work / name
  let file = work / (name & ".nim")
  writeFile(file, source)
  let (output, code) = execCmdEx("nim c --hints:off --path:" & quoteShell(srcDir) &
    " -o:" & quoteShell(result) & " " & quoteShell(file))
  doAssert code == 0, output

proc run(program: string, args: openArray[string], searchPath: string, workingDir = ""): string =
  ## The program's output, started with the loader's search variable set to searchPath ("" unsets it).
  let env = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    if k != searchVariable: env[k] = v
  if searchPath.len > 0: env[searchVariable] = searchPath
  let p = startProcess(program, workingDir = workingDir, args = args, env = env, options = {poStdErrToStdOut})
  result = p.outputStream.readAll().strip
  p.close()

createDir(work)
buildLibrary(vendor, 1)
buildLibrary(brew, 2)
createDir(other)
let vendorLib = vendor / ("libfoo" & libExt)
let brewLib = brew / ("libfoo" & libExt)

# Opens libfoo lazily; with a second argument, first relaunches without the
# directories that shadow that vendor directory.
let lazyProbe = buildProgram("lazyprobe", """
import std/os
import nim_vendor_lib
proc which(): cint {.lazyImport: foo.}
proc libPath(): string = paramStr(1)
lazyDynlibOpen(foo, libPath())
if paramCount() >= 2:
  let r = relaunchWithoutShadowing([paramStr(2)])
  if r.error.len > 0:
    echo "relaunch-error ", r.error
    quit 2
let o = openFoo()
echo "ok=", o.ok, " shadowedBy=", o.shadowedBy, " which=", (if o.ok: $which() else: "-"),
  " search=", getEnv(searchVariable)
if paramCount() >= 2:
  echo "args=", extractFilename(paramStr(0)), " ", paramCount(), " marker=", getEnv(relaunchMarker)
""")

# Linked with libfoo through an rpath, as cusinart-model-runner links libllama.
let linkedProbe = buildProgram("linkedprobe", """
import nim_vendor_lib
{.passL: "-L" & """" & vendor & """" & " -lfoo".}
addVendorRpathAbsolute("""" & vendor & """")
proc which(): cint {.importc, cdecl.}
import std/os
if paramCount() >= 1:
  let r = relaunchWithoutShadowing(["""" & vendor & """"])
  if r.error.len > 0:
    echo "relaunch-error ", r.error
    quit 2
let found = foreignVendorImages(["""" & vendor & """"])
echo "which=", which(), " error=", found.error, " both=", foreignVendorImages(["""" & brew & """", """" & vendor & """"]).images.len
for f in found.images: echo "foreign ", f.expected, " ", f.loaded
""")

# An installed program: libfoo is in vendor/lib beside it, and both the link and the
# relaunch name that directory relative to the program.
let app = work / "app"
buildLibrary(app / "vendor" / "lib", 1)
let installedProbe = buildProgram("app" / "installedprobe", """
import std/dynlib
import nim_vendor_lib
{.passL: "-L" & """" & app & """/vendor/lib -lfoo".}
addVendorRpath("vendor/lib")
proc which(): cint {.importc, cdecl.}
let r = relaunchWithoutShadowing(["vendor/lib"])
if r.error.len > 0:
  echo "relaunch-error ", r.error
  quit 2
const ext = when defined(macosx): ".dylib" else: ".so"
echo "which=", which(), " foreign=", foreignVendorImages(["vendor/lib"]).images.len,
  " bar=", loadLib("libbar" & ext) != nil,
  " vendored=", loadLib("./vendor/lib/libfoo" & ext) != nil
""")

suite "ADR-VENDORLIB-0006: a package manager's library directory does not replace a vendored library":
  test "Given a search path holding a library of the same file name, When the vendored path is checked, Then that file is named":
    # SPEC: ADR-VENDORLIB-0006#1
    check shadowingFile(vendorLib, other & ":" & brew) == brewLib
    check shadowingFile("./" & relativePath(vendorLib, getCurrentDir()), brew) == brewLib

  test "Given a search path without such a file, or holding the vendor directory itself, When checked, Then nothing shadows":
    # SPEC: ADR-VENDORLIB-0006#1
    check shadowingFile(vendorLib, other) == ""
    check shadowingFile(vendorLib, vendor) == ""
    check shadowingFile(vendorLib, "") == ""
    check shadowingFile("libfoo" & libExt, brew) == ""   # a bare name is meant to be searched for

  test "Given a vendored path that does not exist, When the search path holds that file name, Then the loader would take it":
    # SPEC: ADR-VENDORLIB-0006#1
    check shadowingFile(work / "absent" / ("libfoo" & libExt), brew) == brewLib

  test "Given a search path holding a byte-identical copy of the library, When checked, Then nothing shadows":
    # SPEC: ADR-VENDORLIB-0006#1
    let copy = work / "copy"
    createDir(copy)
    copyFile(vendorLib, copy / ("libfoo" & libExt))
    check shadowingFile(vendorLib, copy) == ""
    check withoutShadowing(copy, [vendor]).dropped.len == 0

  test "Given DYLD_LIBRARY_PATH holding a libfoo, When the vendored libfoo is opened lazily, Then nothing is loaded and the answer names the shadowing file":
    # SPEC: ADR-VENDORLIB-0006#2
    when defined(macosx):
      check run(lazyProbe, [vendorLib], brew) ==
        "ok=false shadowedBy=" & brewLib & " which=- search=" & brew
    else:
      # ld.so opens a path with a slash directly: nothing shadows it.
      check run(lazyProbe, [vendorLib], brew) == "ok=true shadowedBy= which=1 search=" & brew
    check run(lazyProbe, [vendorLib], "") == "ok=true shadowedBy= which=1 search="

  test "Given a search path whose directories partly shadow the vendor directory, When split, Then only those are dropped and the rest keep their order":
    # SPEC: ADR-VENDORLIB-0006#3
    let split = withoutShadowing(other & ":" & brew & "::" & vendor, [vendor])
    check split.dropped == @[brew]
    check split.kept == other & ":" & vendor
    check split.error == ""
    check withoutShadowing(brew, [work / "absent"]).dropped.len == 0

  test "Given a vendor directory that cannot be read, When the search path is split, Then the error names it and nothing is dropped":
    # SPEC: ADR-VENDORLIB-0006#3
    let closed = work / "closed"
    createDir(closed)
    setFilePermissions(closed, {})
    let split = withoutShadowing(brew, [closed, vendor])
    setFilePermissions(closed, {fpUserRead, fpUserWrite, fpUserExec})
    check closed in split.error
    check split.dropped.len == 0
    check split.kept == brew

  test "Given a search path with a shadowing directory and another, When the program relaunches first, Then it calls the vendored library and keeps the other directory":
    # SPEC: ADR-VENDORLIB-0006#3
    check run(lazyProbe, [vendorLib, vendor], brew & ":" & other) ==
      "ok=true shadowedBy= which=1 search=" & other & "\nargs=lazyprobe 2 marker="
    check run(lazyProbe, [vendorLib, vendor], brew) == "ok=true shadowedBy= which=1 search=\nargs=lazyprobe 2 marker="
    check run(lazyProbe, [vendorLib, vendor], other) == "ok=true shadowedBy= which=1 search=" & other & "\nargs=lazyprobe 2 marker="

  test "Given a program linked with the vendored libfoo, When the search path holds another libfoo, Then the loaded one is listed as foreign":
    # SPEC: ADR-VENDORLIB-0006#4
    let lines = run(linkedProbe, [], brew).splitLines
    check lines.len == 2
    check lines[0] == "which=2 error= both=0"
    let fields = lines[^1].split(' ')
    check fields.len == 3 and fields[0] == "foreign"
    check fields.len == 3 and sameFile(fields[1], vendorLib) and sameFile(fields[2], brewLib)
    check run(linkedProbe, [], "") == "which=1 error= both=0"

  test "Given a program linked with the vendored libfoo and a shadowing search path, When it relaunches first, Then it calls the vendored library":
    # SPEC: ADR-VENDORLIB-0006#3
    check run(linkedProbe, ["relaunch"], brew & ":" & other) == "which=1 error= both=0"

suite "ADR-VENDORLIB-0008: the relaunch works from any directory and leaves the other libraries of a dropped one":
  copyFile(vendorLib, brew / ("libbar" & libExt))   # any library will do: only its name matters
  let elsewhere = work / "elsewhere"
  createDir(elsewhere)

  test "Given a program started from another directory, When it names its vendor directory relative to itself, Then it calls the vendored library":
    # SPEC: ADR-VENDORLIB-0008#1
    check run(installedProbe, [], brew, workingDir = elsewhere).startsWith("which=1 foreign=0 ")

  test "Given a dropped directory that holds another library, When the program asks for that one by its name, Then it is found":
    # SPEC: ADR-VENDORLIB-0008#2
    when defined(macosx):
      check run(installedProbe, [], brew, workingDir = app) == "which=1 foreign=0 bar=true vendored=true"

  test "Given a vendor directory that is not in the working directory, When a vendored path does not open, Then the dropped directory does not answer in its place":
    # SPEC: ADR-VENDORLIB-0008#3
    when defined(macosx):
      check run(installedProbe, [], brew, workingDir = elsewhere) == "which=1 foreign=0 bar=false vendored=false"

  test "Given DYLD_FALLBACK_LIBRARY_PATH holding a libfoo, When a vendored path that does not exist is checked, Then that file is named":
    # SPEC: ADR-VENDORLIB-0008#4
    when defined(macosx):
      let before = getEnv("DYLD_FALLBACK_LIBRARY_PATH")
      putEnv("DYLD_FALLBACK_LIBRARY_PATH", brew)
      check shadowingFile(work / "absent" / ("libfoo" & libExt)) == brewLib
      check shadowingFile(vendorLib) == ""
      if before.len == 0: delEnv("DYLD_FALLBACK_LIBRARY_PATH")
      else: putEnv("DYLD_FALLBACK_LIBRARY_PATH", before)
