## E tests for addVendorRpath (ADR-VENDORLIB-0001): the built program's own
## search path names the vendor directory relative to the program.
import std/[unittest, os, osproc, strutils]

let work = getTempDir() / ("vendor_rpath_" & $getCurrentProcessId())
createDir(work)
let source = work / "rpathprobe.nim"
writeFile(source, "import nim_vendor_lib\naddVendorRpath(\"vendor/lib\")\necho 1\n")
let binary = work / "rpathprobe"
let built = execCmdEx("nim c --hints:off --path:" & quoteShell(currentSourcePath().parentDir.parentDir / "src") &
                      " -o:" & quoteShell(binary) & " " & quoteShell(source))
doAssert built.exitCode == 0, built.output

suite "addVendorRpath":
  test "Given a program built with addVendorRpath(\"vendor/lib\"), When its dynamic section is read, Then the search path is relative to the program":
    # SPEC: ADR-VENDORLIB-0001
    when defined(macosx):
      let loadCommands = execCmdEx("otool -l " & quoteShell(binary)).output
      check "@executable_path/vendor/lib" in loadCommands
      check "@loader_path/vendor/lib" in loadCommands
    elif defined(linux):
      let dynamic = execCmdEx("readelf -d " & quoteShell(binary)).output
      check "$ORIGIN/vendor/lib" in dynamic
      check "$ORIGIN/../vendor/lib" in dynamic

  test "Given a program built with addVendorRpath on Linux, When its dynamic section is read, Then the entries are DT_RPATH, looked in before LD_LIBRARY_PATH":
    # SPEC: ADR-VENDORLIB-0006#5
    when defined(linux):
      let dynamic = execCmdEx("readelf -d " & quoteShell(binary)).output
      check "(RPATH)" in dynamic
      check "(RUNPATH)" notin dynamic
    else:
      skip()
