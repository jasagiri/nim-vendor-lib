## E tests for ADR-VENDORLIB-0009 #7 and #8: linkVendored links vendored libraries that nothing shadows.
import std/[unittest, os, osproc, strutils, strtabs, streams]
import nim_vendor_lib/library_shadow

const libExt = when defined(macosx): ".dylib" else: ".so"
let work = getTempDir() / ("link_vendored_" & $getCurrentProcessId())
let app = work / "app"
let lib = app / "vendor" / "lib"
let brew = work / "brew"
let srcDir = currentSourcePath().parentDir.parentDir / "src"
for d in [lib, brew]: createDir(d)

proc sh(command: string, dir = work): tuple[output: string, code: int] =
  let (output, code) = execCmdEx(command, workingDir = dir)
  (output.strip, code)

proc library(dir, name, code: string, flags = "") =
  let c = work / (name & ".c")
  writeFile(c, code)
  let id = when defined(macosx): " -install_name @rpath/lib" & name & libExt else: ""
  let made = sh("cc -shared -fPIC" & id & " -o " & quoteShell(dir / ("lib" & name & libExt)) & " " & quoteShell(c) & " " & flags)
  doAssert made.code == 0, made.output

proc run(program, searchPath: string): string =
  let env = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    if k != searchVariable: env[k] = v
  if searchPath.len > 0: env[searchVariable] = searchPath
  let p = startProcess(program, workingDir = work, env = env, options = {poStdErrToStdOut})
  result = p.outputStream.readAll().strip
  discard p.waitForExit()
  p.close()

proc compile(source: string, name = "app"): tuple[output: string, code: int] =
  writeFile(app / (name & ".nim"), source)
  sh("nim c --hints:off --path:" & quoteShell(srcDir) & " -o:" & name & " " & name & ".nim", app)

const calls = """
proc which(): cint {.cdecl, importc.}
proc newer(): cint {.cdecl, importc.}
echo which(), " ", newer()
"""
const linking = "import nim_vendor_lib\nlinkVendored(\"vendor/lib\", \"myapp\", [\"foo\", \"dep\"])\n" & calls
const depFlags = when defined(macosx): "-Wl,-rpath,@loader_path" else: "'-Wl,-rpath,$ORIGIN'"

library(lib, "dep", "int dep(void){return 1;} int depnew(void){return 9;}")
library(lib, "foo", "int dep(void); int depnew(void); int which(void){return dep();} int newer(void){return depnew();}",
  "-L" & quoteShell(lib) & " -ldep " & depFlags)
library(brew, "foo", "int which(void){return 2;}")
library(brew, "dep", "int dep(void){return 2;}")

suite "ADR-VENDORLIB-0009: linkVendored links vendored libraries that nothing shadows":
  test "Given another library of the same name without a function in the search path, When a program linked by linkVendored starts, Then it calls the vendored ones, and calls the rebuilt ones after a rebuild":
    # SPEC: ADR-VENDORLIB-0009#7
    # SPEC: ADR-VENDORLIB-0009#8
    let built = compile(linking)
    check built == (output: "", code: 0)
    check run(app / "app", "") == "1 9"
    check run(app / "app", brew) == "1 9"
    when defined(macosx):
      check fileExists(app / "vendor" / "lib-myapp" / "libfoo-myapp.dylib")
      let inode = getFileInfo(app / "vendor" / "lib-myapp").id
      check compile(linking).code == 0
      check getFileInfo(app / "vendor" / "lib-myapp").id == inode   # nothing changed, nothing written
    else:
      check not dirExists(app / "vendor" / "lib-myapp")
    library(lib, "dep", "int dep(void){return 5;} int depnew(void){return 6;}")
    check compile(linking).code == 0
    check run(app / "app", brew) == "5 6"

  test "Given an absolute directory, When linked, Then the program holds no path of this machine and finds the libraries by the rpath it adds":
    # SPEC: ADR-VENDORLIB-0009#8
    let source = "import nim_vendor_lib\nconst dir = \"" & lib & "\"\nlinkVendored(dir, \"myapp\", [\"foo\", \"dep\"])\n"
    check compile(source & calls, "bare").code == 0
    let headers = when defined(macosx): sh("otool -l bare", app) else: sh("readelf -d bare", app)
    check headers.code == 0
    check lib notin headers.output
    check compile(source & "addVendorRpath(linkedVendorDir(\"vendor/lib\", \"myapp\"))\n" & calls, "added").code == 0
    check run(app / "added", brew) == "5 6"

  test "Given a module in a directory below the vendor directory's, When a program of another place imports it, Then the libraries beside the module's package are linked":
    # SPEC: ADR-VENDORLIB-0009#7
    createDir(app / "src" / "deep")
    writeFile(app / "src" / "deep" / "binding.nim", "import nim_vendor_lib\nlinkVendored(\"vendor/lib\", \"myapp\", [\"foo\", \"dep\"])\n" &
      "proc newer*(): cint {.cdecl, importc.}\n")
    let other = work / "other"
    createDir(other)
    writeFile(other / "user.nim", "import binding\necho newer()\n")
    let built = sh("nim c --hints:off --path:" & quoteShell(srcDir) & " --path:" & quoteShell(app / "src" / "deep") &
      " -o:" & quoteShell(app / "user") & " user.nim", other)
    check built == (output: "", code: 0)
    check run(app / "user", brew) == "6"

  test "Given a vendor directory that is missing, When compiled, Then the compiler stops and says why":
    # SPEC: ADR-VENDORLIB-0009#7
    let failed = compile("import nim_vendor_lib\nlinkVendored(\"vendor/absent\", \"myapp\", [\"foo\"])\n", "failed")
    check failed.code != 0
    check "linkVendored: " in failed.output
    check "vendor/absent" in failed.output

  when defined(macosx):
    test "Given a vendored library that needs one that is not vendored, When compiled, Then the compiler names it and goes on":
      # SPEC: ADR-VENDORLIB-0009#7
      createDir(app / "partly")
      copyFile(lib / "libfoo.dylib", app / "partly" / "libfoo.dylib")
      let told = compile("import nim_vendor_lib\nlinkVendored(\"partly\", \"myapp\", [])\n", "told")
      check told.code == 0
      check "linkVendored: not vendored: libfoo.dylib needs @rpath/libdep.dylib" in told.output

    test "Given a library that cannot be renamed, When compiled, Then the compiler stops and says why":
      # SPEC: ADR-VENDORLIB-0009#7
      createDir(app / "broken")
      writeFile(app / "broken" / "libfoo.dylib", "text")
      let failed = compile("import nim_vendor_lib\nlinkVendored(\"broken\", \"myapp\", [\"foo\"])\n", "failed2")
      check failed.code != 0
      check "linkVendored: " in failed.output
      check "libfoo.dylib" in failed.output

removeDir(work)
