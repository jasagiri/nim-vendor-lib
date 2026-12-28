## Libraries that the dynamic loader would take from somewhere other than the
## path a program names (ADR-VENDORLIB-0006).
##
## Package managers put their library directories in the loader's search
## variable: mise's Nim plugin sets `DYLD_LIBRARY_PATH=/opt/homebrew/lib`.
## macOS dyld looks in every directory of `DYLD_LIBRARY_PATH` for the *file
## name* of a library before it tries the library's own path, absolute or
## relative, and before `LC_RPATH`. A library of the same name there (an older
## libllama from Homebrew) is loaded in place of the vendored one, silently
## when its symbols happen to match. Linux's ld.so opens a path with a slash
## directly, but looks in `LD_LIBRARY_PATH` before `RUNPATH` for a library a
## library depends on.
##
## The loader reads its variable when the program starts; changing it later in
## the process changes nothing for that process. So this module can refuse to
## open a shadowed library (`shadowingFile`, used by `open<Name>`), start the
## program again without the directories that shadow vendored libraries
## (`relaunchWithoutShadowing`), and list libraries already loaded from
## somewhere other than their vendor directory (`foreignVendorImages`).

import std/[os, strutils]
when not defined(windows):
  import std/posix

const
  searchVariable* = when defined(macosx): "DYLD_LIBRARY_PATH" else: "LD_LIBRARY_PATH"
    ## The loader's search variable that is looked in before a program's own search path.
  fallbackVariable* = "DYLD_FALLBACK_LIBRARY_PATH"
    ## Where macOS dyld looks last, when a library is not at its own path (ADR-VENDORLIB-0008).
  relaunchMarker* = "NIM_VENDOR_LIB_RELAUNCHED"
    ## Set across the relaunch so that a program that is still shadowed stops instead of relaunching again.

type
  Relaunch* = object
    ## What `relaunchWithoutShadowing` found when it returned. A relaunch that
    ## succeeds does not return.
    dropped*: seq[string]  ## Directories of the search variable that shadow a vendored library.
                           ## On macOS they are looked in last from then on, see `relaunchWithoutShadowing`.
    error*: string         ## When not empty: why the program was not started again with `dropped` removed.

  ForeignImage* = object
    ## A loaded library whose file name is in a vendor directory but whose file is not.
    expected*: string  ## The file in the vendor directory.
    loaded*: string    ## The file the loader took instead.

  ForeignImages* = object
    ## What `foreignVendorImages` found.
    images*: seq[ForeignImage]
    error*: string  ## When not empty: a vendor directory or the list of loaded libraries could not be read, and `images` may be short.

proc shadows(candidate, wanted: string): bool {.raises: [].} =
  ## `candidate` exists and is another library than `wanted`: another file
  ## whose bytes differ. A byte-identical copy (a build directory and the vendor
  ## directory it was copied to) is the same library. When `wanted` does not
  ## exist the loader takes `candidate`, so it shadows.
  if not fileExists(candidate): return false
  if not fileExists(wanted): return true
  var same = false
  try:
    same = sameFile(candidate, wanted)
  except OSError:
    same = false   # not known to be one file: the bytes decide below
  if same: return false
  try:
    result = not sameFileContent(candidate, wanted)
  except IOError, OSError:
    # Cannot be read to compare: the loader still looks at candidate first.
    result = true

proc shadowingFile*(path, searchPath: string): string {.raises: [].} =
  ## The file that dyld would load in place of `path` when its search variable
  ## holds `searchPath` (directories separated by ':'), or "" when none. A bare
  ## name (no '/') is not shadowed: the search variable is where it is meant to
  ## be found.
  if '/' notin path: return ""
  let leaf = extractFilename(path)
  for dir in searchPath.split(':'):
    if dir.len == 0: continue
    let candidate = dir / leaf
    if shadows(candidate, path): return candidate
  ""

proc shadowingFile*(path: string): string {.raises: [].} =
  ## The file the loader of this platform would load in place of `path`, from
  ## the search variable of this process, or "". Only macOS dyld looks in its
  ## variable before a path with a slash; when there is no file at `path`, it
  ## goes on to look in `fallbackVariable`.
  when defined(macosx):
    result = shadowingFile(path, getEnv(searchVariable))
    if result.len == 0 and not fileExists(path):
      result = shadowingFile(path, getEnv(fallbackVariable))
  else:
    ""

proc besideProgram(dir: string): string {.raises: [].} =
  ## A relative `dir` as seen from the program's own directory, where the
  ## rpath of `addVendorRpath` looks; "" for an absolute one.
  if isAbsolute(dir): "" else: getAppDir() / dir

proc vendorFiles(vendorDirs: openArray[string]): tuple[files: seq[string], error: string] {.raises: [].} =
  ## The files (and links to files) directly in the vendor directories. A
  ## relative one is looked up in the working directory, as `dlopen` does, and
  ## beside the program, as its rpath does (ADR-VENDORLIB-0008). A
  ## directory that does not exist holds nothing to shadow (a machine may lack
  ## an optional library, ADR-VENDORLIB-0004); one that cannot be read is an error.
  var places: seq[string]
  for dir in vendorDirs:
    places.add dir
    let beside = besideProgram(dir)
    if beside.len > 0: places.add beside
  for dir in places:
    if not dirExists(dir): continue
    try:
      for entry in walkDir(dir, checkDir = true):
        if entry.kind in {pcFile, pcLinkToFile}: result.files.add entry.path
    except OSError as e:
      result.error = "cannot read vendor directory " & dir & ": " & e.msg
      return

proc withoutShadowing*(searchPath: string, vendorDirs: openArray[string]):
    tuple[kept: string, dropped: seq[string], error: string] {.raises: [].} =
  ## `searchPath` split into the directories that hold a file of the same name
  ## as a file in `vendorDirs` but not that file (`dropped`), and the rest
  ## (`kept`, in order, joined by ':'). When a vendor directory cannot be read,
  ## `error` says so and nothing is dropped.
  let (files, error) = vendorFiles(vendorDirs)
  if error.len > 0:
    return (kept: searchPath, dropped: @[], error: error)
  var kept: seq[string]
  for dir in searchPath.split(':'):
    if dir.len == 0: continue
    var shadowing = false
    for f in files:
      if shadows(dir / extractFilename(f), f):
        shadowing = true
        break
    if shadowing: result.dropped.add dir
    else: kept.add dir
  result.kept = kept.join(":")

proc mayFallBack(vendorDirs: openArray[string]): bool {.raises: [].} =
  ## dyld answers a path that does not open with a file of that name from
  ## `fallbackVariable`. A vendor directory that is only beside the program
  ## does not open as `./vendor/lib` from here, so the dropped directories would
  ## be back for exactly the libraries they were dropped for.
  for dir in vendorDirs:
    let beside = besideProgram(dir)
    if beside.len > 0 and dirExists(beside) and not dirExists(dir): return false
  true

proc relaunchWithoutShadowing*(vendorDirs: openArray[string]): Relaunch {.raises: [].} =
  ## Starts this program again, with the same arguments and process id, without
  ## the directories of the search variable that shadow a library in
  ## `vendorDirs`; the other directories stay. On macOS the
  ## dropped ones move to `fallbackVariable`: what only they hold is still found
  ## by its name, after the vendored libraries. They do not move when a relative
  ## vendor directory is beside the program but not in the working directory
  ## (ADR-VENDORLIB-0008). Call it first in `main`, before
  ## any vendored library is opened. Returns when nothing shadows (`dropped`
  ## empty) or when it could not start the program again (`error`). Does
  ## nothing on Windows or Android. Android's application process and
  ## argument list belong to the runtime, not the loaded JNI library.
  when defined(windows) or defined(android):
    result = Relaunch()
  else:
    let relaunched = existsEnv(relaunchMarker)
    let (kept, dropped, error) = withoutShadowing(getEnv(searchVariable), vendorDirs)
    result.dropped = dropped
    result.error = error
    if error.len > 0: return
    if relaunched:
      try:
        delEnv(relaunchMarker)
      except OSError as e:
        result.error = "cannot unset " & relaunchMarker & ": " & e.msg
        return
    if dropped.len == 0: return
    if relaunched:
      result.error = "still shadowed after a relaunch: " & dropped.join(":")
      return
    var exe = ""
    try:
      if kept.len == 0: delEnv(searchVariable)
      else: putEnv(searchVariable, kept)
      when defined(macosx):
        if mayFallBack(vendorDirs):
          let last = getEnv(fallbackVariable)
          putEnv(fallbackVariable, dropped.join(":") & (if last.len > 0: ":" & last else: ""))
      putEnv(relaunchMarker, "1")
      exe = getAppFilename()
    except OSError as e:
      result.error = "cannot prepare the relaunch: " & e.msg
      return
    var args = @[paramStr(0)]
    for i in 1 .. paramCount(): args.add paramStr(i)
    let argv = allocCStringArray(args)
    let code = execv(exe.cstring, argv)
    # execv returns only when it failed.
    deallocCStringArray(argv)
    result.error = "execv " & exe & " returned " & $code & ": " & osErrorMsg(osLastError())

when defined(macosx):
  proc dyldImageCount(): uint32 {.importc: "_dyld_image_count", header: "<mach-o/dyld.h>".}
  proc dyldImageName(i: uint32): cstring {.importc: "_dyld_get_image_name", header: "<mach-o/dyld.h>".}

proc loadedImages(): tuple[images: seq[string], error: string] {.raises: [].} =
  ## The files of the libraries loaded in this process.
  when defined(macosx):
    for i in 0'u32 ..< dyldImageCount():
      let name = dyldImageName(i)
      if not name.isNil: result.images.add $name
  elif defined(linux):
    # /proc/self/maps: the sixth column is the mapped file.
    try:
      for line in lines("/proc/self/maps"):
        let fields = line.splitWhitespace(maxsplit = 5)
        if fields.len == 6 and fields[5].startsWith("/") and fields[5] notin result.images:
          result.images.add fields[5]
    except IOError as e:
      result.error = "cannot read /proc/self/maps: " & e.msg
  else:
    result.error = "listing loaded libraries is not implemented on this platform"

proc foreignVendorImages*(vendorDirs: openArray[string]): ForeignImages {.raises: [].} =
  ## The libraries loaded in this process whose file name is that of a file in
  ## `vendorDirs` but which were loaded from none of the files of that name there. Covers libraries the
  ## program was linked with (`-l` and `LC_RPATH`/`RUNPATH`): they are loaded
  ## before `main`, so they cannot be refused, only found.
  let (files, filesError) = vendorFiles(vendorDirs)
  let (images, imagesError) = loadedImages()
  result.error = if filesError.len > 0: filesError else: imagesError
  for image in images:
    let leaf = extractFilename(image)
    # Foreign only when it is none of the vendored files of its name: two vendor
    # directories may each hold a library of that name.
    var expected = ""
    var vendored = false
    for f in files:
      if extractFilename(f) != leaf: continue
      if shadows(image, f):
        if expected.len == 0: expected = f
      else:
        vendored = true
        break
    if expected.len > 0 and not vendored:
      result.images.add ForeignImage(expected: expected, loaded: image)
