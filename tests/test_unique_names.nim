## E tests for ADR-VENDORLIB-0009: vendored libraries get file names nobody else uses.
import std/[unittest, os, osproc, strutils, strtabs, streams, sequtils, algorithm]
import nim_vendor_lib/unique_names

let work = getTempDir() / ("unique_names_" & $getCurrentProcessId())
let srcDir = currentSourcePath().parentDir.parentDir / "src"
createDir(work)

proc sh(command: string): string =
  let (output, code) = execCmdEx(command, workingDir = work)
  doAssert code == 0, command & "\n" & output
  output.strip

proc run(program: string, args: openArray[string] = [], searchPath = ""): tuple[output: string, code: int] =
  let env = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    if k != "DYLD_LIBRARY_PATH": env[k] = v
  if searchPath.len > 0: env["DYLD_LIBRARY_PATH"] = searchPath
  let p = startProcess(program, workingDir = work, args = args, env = env, options = {poStdErrToStdOut})
  result.output = p.outputStream.readAll().strip
  result.code = p.waitForExit()
  p.close()

proc entries(dir: string): seq[string] =
  toSeq(walkDir(dir, relative = true)).mapIt(it.path).filterIt(it != ".unique_names").sorted

when defined(macosx):
  let vendor = work / "vendor"
  let stale = work / "stale"        # another libfoo and libdep, each without a function vendor's has
  createDir(vendor)
  createDir(stale)
  writeFile(work / "dep.c", "int dep(void){return 1;} int depnew(void){return 9;}\n")
  writeFile(work / "foo.c", "int dep(void); int depnew(void); int which(void){return dep();} int newer(void){return depnew();}\n")
  writeFile(work / "olddep.c", "int dep(void){return 2;}\n")
  writeFile(work / "oldfoo.c", "int which(void){return 2;}\n")
  # As llama.cpp installs them: libfoo.dylib -> libfoo.1.dylib -> libfoo.1.2.0.dylib, referred to by .1
  discard sh("cc -shared -install_name @rpath/libdep.1.dylib -o vendor/libdep.1.2.0.dylib dep.c")
  createSymlink("libdep.1.2.0.dylib", vendor / "libdep.1.dylib")
  createSymlink("libdep.1.dylib", vendor / "libdep.dylib")
  discard sh("cc -shared -install_name @rpath/libfoo.1.dylib -Wl,-rpath,@loader_path -o vendor/libfoo.1.2.0.dylib foo.c vendor/libdep.dylib")
  createSymlink("libfoo.1.2.0.dylib", vendor / "libfoo.1.dylib")
  createSymlink("libfoo.1.dylib", vendor / "libfoo.dylib")
  writeFile(vendor / "notes.txt", "not a library")
  discard sh("cc -shared -o stale/libdep.1.dylib olddep.c && cc -shared -o stale/libfoo.1.dylib oldfoo.c")

  proc linked(name, dir, library: string): string =
    ## A program linked with `library` of `dir` that prints which() and newer().
    result = work / name
    writeFile(work / (name & ".nim"), """
import nim_vendor_lib
{.passL: "-L""" & dir & " -l" & library & """".}
addVendorRpathAbsolute("""" & dir & """")
proc which(): cint {.importc, cdecl.}
proc newer(): cint {.importc, cdecl.}
echo which(), " ", newer()
""")
    discard sh("nim c --hints:off --path:" & quoteShell(srcDir) & " -o:" & quoteShell(result) & " " & name & ".nim")

  let unique = work / "unique"
  let before = sh("cat vendor/*.dylib | shasum")
  let answer = uniqueVendorNames(vendor, unique, "myapp")

  suite "ADR-VENDORLIB-0009: vendored libraries get file names nobody else uses":
    test "Given a vendor directory with versioned names and links, When renamed, Then every library and link has the suffix before its version":
      # SPEC: ADR-VENDORLIB-0009#1
      check answer.error == ""
      check entries(unique) == @["libdep-myapp.1.2.0.dylib", "libdep-myapp.1.dylib", "libdep-myapp.dylib",
        "libfoo-myapp.1.2.0.dylib", "libfoo-myapp.1.dylib", "libfoo-myapp.dylib"]
      check expandSymlink(unique / "libfoo-myapp.dylib") == "libfoo-myapp.1.dylib"
      check expandSymlink(unique / "libfoo-myapp.1.dylib") == "libfoo-myapp.1.2.0.dylib"
      check answer.renamed.len == 6
      check answer.renamed.anyIt(it.old == "libfoo.1.dylib" and it.name == "libfoo-myapp.1.dylib")

    test "Given a link to a library outside the vendor directory, When renamed, Then the library itself is copied":
      # SPEC: ADR-VENDORLIB-0009#1
      let linking = work / "linking"
      createDir(linking)
      createSymlink(vendor / "libdep.1.2.0.dylib", linking / "libdep.dylib")
      check uniqueVendorNames(linking, work / "copied", "x").error == ""
      check entries(work / "copied") == @["libdep-x.dylib"]
      check not symlinkExists(work / "copied" / "libdep-x.dylib")

    test "Given names with dots and digits that are no version, When renamed, Then the suffix goes before the version only":
      # SPEC: ADR-VENDORLIB-0009#1
      let dotted = work / "dotted"
      createDir(dotted)
      for name in ["libqt5.core.1.dylib", "lib2d.x.dylib"]:
        copyFile(vendor / "libdep.1.2.0.dylib", dotted / name)
      check uniqueVendorNames(dotted, work / "dotted2", "my_app-2").error == ""
      check entries(work / "dotted2") == @["lib2d.x-my_app-2.dylib", "libqt5.core-my_app-2.1.dylib"]

    test "Given libraries of the old names that lack a function, When a linked program starts with them in the search path, Then it calls the vendored ones":
      # SPEC: ADR-VENDORLIB-0009#2
      let plain = linked("plain", vendor, "foo")
      let renamed = linked("renamed", unique, "foo-myapp")
      let staleDep = work / "staledep"
      createDir(staleDep)
      copyFile(stale / "libdep.1.dylib", staleDep / "libdep.1.dylib")
      check run(plain).output == "1 9"
      check run(plain, searchPath = stale).code != 0      # what the renaming is for
      check run(plain, searchPath = staleDep).code != 0   # the same through libfoo's own dependency
      check run(renamed) == (output: "1 9", code: 0)
      check run(renamed, searchPath = stale) == (output: "1 9", code: 0)
      check run(renamed, searchPath = staleDep) == (output: "1 9", code: 0)

    test "Given the renamed libraries, When their load commands and signatures are read, Then no old name is left and the signatures hold":
      # SPEC: ADR-VENDORLIB-0009#2
      let loads = sh("otool -L unique/libfoo-myapp.1.2.0.dylib")
      check "@rpath/libfoo-myapp.1.dylib" in loads
      check "@rpath/libdep-myapp.1.dylib" in loads
      check "libdep.1.dylib" notin loads
      discard sh("codesign --verify unique/libfoo-myapp.1.2.0.dylib unique/libdep-myapp.1.2.0.dylib")

    test "Given a library without an rpath that names its dependency by an absolute path, When renamed, Then the vendored dependency beside it is loaded":
      # SPEC: ADR-VENDORLIB-0009#2
      let absolute = work / "absolute"
      createDir(absolute)
      discard sh("cc -shared -install_name " & quoteShell(absolute / "libdep.dylib") & " -o absolute/libdep.dylib dep.c && " &
        "cc -shared -install_name @rpath/libfoo.dylib -o absolute/libfoo.dylib foo.c absolute/libdep.dylib")
      let a = uniqueVendorNames(absolute, work / "absolute2", "myapp")
      check a.error == ""
      check a.outside.len == 0
      moveDir(absolute, work / "absolute.gone")
      check run(linked("absolutely", work / "absolute2", "foo-myapp")).output == "1 9"
      # Opened by a program without an rpath: the library itself has to find the other one.
      writeFile(work / "opens.nim", """
import nim_vendor_lib
const fooLib = vendorDynlib("foo-myapp", vendorDir = "absolute2")
proc newer(): cint {.importc, cdecl, dynlib: fooLib.}
echo newer()
""")
      discard sh("nim c --hints:off --path:" & quoteShell(srcDir) & " -o:opens opens.nim")
      check run(work / "opens").output == "9"

    test "Given a reference to a library that is not vendored, When renamed, Then it is reported and left, and system libraries are not reported":
      # SPEC: ADR-VENDORLIB-0009#3
      check answer.outside.len == 0
      check answer.skipped == @["notes.txt"]
      let alone = work / "alone"
      createDir(alone)
      copyFile(vendor / "libfoo.1.2.0.dylib", alone / "libfoo.dylib")
      let a = uniqueVendorNames(alone, work / "alone2", "myapp")
      check a.error == ""
      check a.outside == @[OutsideReference(library: "libfoo.dylib", reference: "@rpath/libdep.1.dylib")]
      check "@rpath/libdep.1.dylib" in sh("otool -L alone2/libfoo-myapp.dylib")

    test "Given a destination that holds something, When renamed, Then nothing is written there":
      # SPEC: ADR-VENDORLIB-0009#4
      let full = work / "full"
      createDir(full)
      writeFile(full / "keep", "mine")
      check full in uniqueVendorNames(vendor, full, "myapp").error
      check entries(full) == @["keep"]
      check uniqueVendorNames(vendor, vendor, "myapp").error.len > 0
      check sh("cat vendor/*.dylib | shasum") == before

    test "Given a destination it made, When renamed again, Then it is written only if the libraries or the suffix changed":
      # SPEC: ADR-VENDORLIB-0009#4
      let changing = work / "changing"
      let made = work / "made"
      createDir(changing)
      copyFile(vendor / "libdep.1.2.0.dylib", changing / "libdep.1.dylib")
      createSymlink("libdep.1.dylib", changing / "libdep.dylib")
      let first = uniqueVendorNames(changing, made, "myapp")
      check first.error == "" and not first.upToDate and first.renamed.len == 2
      let inode = getFileInfo(made).id
      check uniqueVendorNames(changing, made, "myapp") == UniqueNames(upToDate: true)
      check getFileInfo(made).id == inode
      removeFile(made / "libdep-myapp.1.dylib")
      check not uniqueVendorNames(changing, made, "myapp").upToDate   # made whole again
      check entries(made) == @["libdep-myapp.1.dylib", "libdep-myapp.dylib"]
      copyFile(stale / "libdep.1.dylib", changing / "libdep.1.dylib")
      check not uniqueVendorNames(changing, made, "myapp").upToDate
      check "_depnew" notin sh("nm -gU made/libdep-myapp.1.dylib")
      removeFile(changing / "libdep.dylib")               # one link less
      check uniqueVendorNames(changing, made, "myapp").error == ""
      check entries(made) == @["libdep-myapp.1.dylib"]
      check uniqueVendorNames(changing, made, "other").error == ""
      check entries(made) == @["libdep-other.1.dylib"]

    test "Given a destination it made that somebody added a file to, or a library that cannot be renamed, When the libraries changed, Then the destination stays":
      # SPEC: ADR-VENDORLIB-0009#4
      let changing = work / "changing2"
      let made = work / "made2"
      createDir(changing)
      copyFile(vendor / "libdep.1.2.0.dylib", changing / "libdep.dylib")
      check uniqueVendorNames(changing, made, "myapp").error == ""
      let bytes = readFile(made / "libdep-myapp.dylib")
      writeFile(changing / "libdep.dylib", "text")
      check "libdep.dylib" in uniqueVendorNames(changing, made, "myapp").error
      check readFile(made / "libdep-myapp.dylib") == bytes
      copyFile(stale / "libdep.1.dylib", changing / "libdep.dylib")
      writeFile(made / "mine", "added")
      check "mine" in uniqueVendorNames(changing, made, "myapp").error
      check readFile(made / "libdep-myapp.dylib") == bytes
      check readFile(made / "mine") == "added"
      check not entries(work).anyIt(it.startsWith(".unique_names_"))

    test "Given a destination that is a file, When renamed, Then it stays, and an empty directory or a new one in a new directory is filled":
      # SPEC: ADR-VENDORLIB-0009#4
      writeFile(work / "afile", "mine")
      check "afile" in uniqueVendorNames(vendor, work / "afile", "myapp").error
      check readFile(work / "afile") == "mine"
      createDir(work / "empty")
      for place in [work / "empty", work / "deep" / "er"]:
        check uniqueVendorNames(vendor, place, "myapp").error == ""
        check entries(place).len == 6
        check getFilePermissions(place) == getFilePermissions(vendor)   # others can read it, too

    test "Given a file that is not a library under a library's name, When renamed, Then the error names it and no destination is left":
      # SPEC: ADR-VENDORLIB-0009#4
      let broken = work / "broken"
      createDir(broken)
      copyFile(vendor / "libdep.1.2.0.dylib", broken / "liba.dylib")
      writeFile(broken / "libz.dylib", "text")
      let siblings = entries(work).filterIt(it != "broken2")
      check "libz.dylib" in uniqueVendorNames(broken, work / "broken2", "myapp").error
      check not dirExists(work / "broken2")
      check entries(work) == siblings
      check uniqueVendorNames(work / "absent", work / "broken2", "myapp").error.len > 0
      check not dirExists(work / "broken2")

    test "Given a suffix that cannot be part of a file name or is empty, When renamed, Then it is an error":
      # SPEC: ADR-VENDORLIB-0009#5
      for bad in ["", "a/b", "a.b", "a b", ".."]:
        check uniqueVendorNames(vendor, work / "bad", bad).error.len > 0
        check not dirExists(work / "bad")

    test "Given the command, When run, Then it exits with 0 when done, 1 when it could not, 2 when called wrongly":
      # SPEC: ADR-VENDORLIB-0009#6
      let command = work / "unique_names"
      discard sh("nim c --hints:off -o:" & quoteShell(command) & " " & quoteShell(srcDir / "nim_vendor_lib" / "unique_names.nim"))
      let done = run(command, ["vendor", "commanded", "myapp"])
      check done.code == 0
      check "libfoo.dylib -> libfoo-myapp.dylib" in done.output
      check fileExists(work / "commanded" / "libfoo-myapp.dylib")
      check "not copied: notes.txt" in done.output
      let again = run(command, ["vendor", "commanded", "myapp"])
      check again == (output: "up to date: commanded", code: 0)
      let full = run(command, ["vendor", "full", "myapp"])
      check full.code == 1
      check "full" in full.output and "keep" in full.output
      check run(command, ["alone", "alone3", "myapp"]).output.contains("@rpath/libdep.1.dylib")
      for wrong in [newSeq[string](), @["vendor", "x"], @["vendor", "x", "y", "z"], @["--force", "x", "y"], @["vendor", "-x", "y"]]:
        let refused = run(command, wrong)
        check refused.code == 2
        check "usage:" in refused.output
      let help = run(command, ["--help"])
      check help.code == 0
      check "<source> <destination> <suffix>" in help.output
      check run(command, ["--help=all"]) == help
else:
  suite "ADR-VENDORLIB-0009: vendored libraries get file names nobody else uses":
    test "Given a system other than macOS, When asked to rename, Then it is an error":
      # SPEC: ADR-VENDORLIB-0009#5
      check uniqueVendorNames(work, work / "x", "myapp").error.len > 0
      check not dirExists(work / "x")

removeDir(work)
