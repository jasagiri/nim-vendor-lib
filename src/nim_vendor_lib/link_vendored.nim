## Links vendored libraries so that no library of the same name is loaded in
## their place (ADR-VENDORLIB-0009):
##
##   linkVendored("vendor/lib", "myapp", ["llama", "ggml"])
##
## stands for `{.passL: "-Lvendor/lib -lllama -lggml".}` and `addVendorRpath("vendor/lib")`.
## On macOS it links copies with names nobody else uses, which it makes while
## compiling and makes again when the libraries changed. Elsewhere it links the
## libraries as they are: `addVendorRpath` is enough on Linux (ADR-VENDORLIB-0006).

import std/[os, strutils]
import ./vendor_rpath

const renames = defined(macosx)

func linkedVendorDir*(dir, suffix: string): string =
  ## The directory `linkVendored(dir, suffix, ...)` links from, for `addVendorRpath`
  ## and for the list of files a distribution holds.
  if renames: dir.strip(leading = false, chars = {'/'}) & "-" & suffix else: dir

proc vendorDirFrom*(dir, file: string): string {.compileTime.} =
  ## The directory `dir` of `linkVendored` called in `file`, or "" when there is none:
  ## the nearest one going up from `file`, so that `src/app.nim` finds `vendor/lib`
  ## beside `src`, also when another package imports it.
  if dir.isAbsolute: return (if dirExists(dir): dir else: "")
  var base = file.parentDir
  while base.len > 0:
    if dirExists(base / dir): return base / dir
    if base.isRootDir: break
    base = base.parentDir

func linkFlags*(dir, suffix: string, names: openArray[string]): string =
  ## The linker flags of `linkVendored`.
  result = quoteShellPosix("-L" & linkedVendorDir(dir, suffix))
  for name in names: result.add " " & quoteShellPosix("-l" & name & (if renames: "-" & suffix else: ""))

proc makeLinked*(source, suffix: string): string {.compileTime.} =
  ## Makes the copies `linkVendored` links on macOS; answers why it could not.
  when renames:
    let tool = currentSourcePath().parentDir / "unique_names.nim"
    let done = gorgeEx(quoteShellCommand([getCurrentCompilerExe(), "r", "--hints:off", "--warnings:off", tool,
      source, linkedVendorDir(source, suffix), suffix]))
    if done.exitCode != 0: return "linkVendored: " & done.output
    for line in done.output.splitLines:
      if line.startsWith("not vendored: "): echo "linkVendored: ", line

template linkVendored*(dir, suffix: static string, names: static openArray[string]) =
  ## Links `names` of the vendor directory `dir`. A relative `dir` is the nearest one
  ## going up from the file that calls this, and gets the rpath of
  ## `addVendorRpath(linkedVendorDir(dir, suffix))`. An absolute one gets none, so that the program holds no
  ## path of this machine: call `addVendorRpath(linkedVendorDir(<relative>, suffix))`.
  ## `suffix` is the program's name, or anything no other program's libraries use.
  when not defined(nimsuggest):
    const vendorSource = vendorDirFrom(dir, instantiationInfo(-1, true).filename)
    when vendorSource.len == 0: {.error: "linkVendored: there is no directory " & dir & " here or above".}
    const failure = makeLinked(vendorSource, suffix)
    when failure.len > 0: {.error: failure.}
    {.passL: linkFlags(vendorSource, suffix, names).}
  when not isAbsolute(dir): addVendorRpath(linkedVendorDir(dir, suffix))
