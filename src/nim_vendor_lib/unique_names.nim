## Vendored libraries under file names nobody else uses (ADR-VENDORLIB-0009). macOS only.
##
## dyld looks in every directory of `DYLD_LIBRARY_PATH` for the file name of a
## linked library before the library's own path. When the one it finds there
## lacks a function, the program stops before `main`, where
## `relaunchWithoutShadowing` cannot help. A file name nobody else uses is not found
## there. This is a build step, so `nim_vendor_lib` does not export it:
##
##   nim r src/nim_vendor_lib/unique_names.nim vendor/lib vendor/unique myapp
##
## Then link with `-Lvendor/unique -lfoo-myapp`, or name `vendorDynlib("foo-myapp")`.

import std/[os, osproc, streams, strutils, tables, algorithm]
when defined(macosx):
  import std/tempfiles

type
  RenamedLibrary* = object
    old*: string   ## The file name in the source directory.
    name*: string  ## The file name in the destination directory.

  OutsideReference* = object
    ## A library that is needed but is neither in the source directory nor part of macOS.
    library*: string    ## The file name, in the source directory, of the library that refers to it.
    reference*: string  ## The path it is referred to by, which was left as it is.

  UniqueNames* = object
    ## What `uniqueVendorNames` did.
    renamed*: seq[RenamedLibrary]     ## Every library and link, by its old name.
    outside*: seq[OutsideReference]
    skipped*: seq[string]             ## Entries that are not a `.dylib` file; they were not copied.
    upToDate*: bool                   ## The destination was made from these files before; nothing was written.
    error*: string                    ## When not empty: why nothing was written.

  RenameError = object of CatchableError

const
  extension = ".dylib"
  stampName = ".unique_names"
    ## In the destination: its first line identifies what it was made from, the others are the files it was given.

proc tool(command: string, args: openArray[string]): string =
  ## The output of a developer tool; raises with it when the tool fails.
  let p = startProcess(command, args = args, options = {poUsePath, poStdErrToStdOut})
  defer: p.close()
  result = p.outputStream.readAll()
  let code = p.waitForExit()
  if code != 0:
    raise newException(RenameError, command & " " & args.join(" ") & " exited with " & $code & ": " & result.strip)

proc withSuffix(name, suffix: string): string =
  ## `libfoo.1.2.dylib` as `libfoo-<suffix>.1.2.dylib`: -l and the versions keep working.
  let stem = name[0 ..< name.len - extension.len]
  var at = stem.len
  for i in 0 ..< stem.len - 1:
    if stem[i] == '.' and stem[i + 1] in Digits:
      at = i
      break
  stem[0 ..< at] & "-" & suffix & stem[at .. ^1] & extension

proc installName(library: string): string =
  ## What programs linked with `library` refer to it by. otool prints the file
  ## name, then the install name; once per architecture, always the same.
  let lines = tool("otool", ["-D", library]).strip.splitLines
  if lines.len < 2:
    raise newException(RenameError, library & " is not a dynamic library: " & lines.join(" "))
  lines[^1].strip

proc references(library: string): seq[string] =
  ## The libraries `library` refers to, itself included.
  for line in tool("otool", ["-L", library]).splitLines:
    let at = line.find(" (compatibility")
    if line.startsWith("\t") and at > 0:
      let reference = line[1 ..< at]
      if reference notin result: result.add reference

proc looksBesideItself(library: string): bool =
  ## Whether `library` has the rpath @loader_path.
  for line in tool("otool", ["-l", library]).splitLines:
    if line.strip.startsWith("path @loader_path (offset"): return true

proc ofSystem(reference: string): bool =
  reference.startsWith("/usr/lib/") or reference.startsWith("/System/")

type Entry = tuple[name: string, isLink: bool]

proc libraryEntries(source: string): tuple[libraries: seq[Entry], others: seq[string]] =
  for kind, name in walkDir(source, relative = true, checkDir = true):
    if name.endsWith(extension) and fileExists(source / name): result.libraries.add (name, kind == pcLinkToFile)
    else: result.others.add name
  result.libraries.sort
  result.others.sort
  if result.libraries.len == 0:
    raise newException(RenameError, "no " & extension & " file in " & source)

proc identity(source, suffix: string, entries: seq[Entry]): string =
  ## The same for the same file names, contents and suffix.
  var files: seq[string]
  for (name, _) in entries: files.add source / name
  # The digest is of the digests of the files, which shasum prints with their names.
  let digests = tool("shasum", @["-a", "256"] & files).strip.splitLines
  for i, line in digests: result.add line.splitWhitespace[0] & " " & entries[i].name & "/"
  result = "1 " & suffix & " " & result.replace("\n", "?")

proc madeFrom(destination: string): string =
  ## The identity `destination` was made from; "" when it is missing, empty or no longer whole.
  ## Raises when it holds anything this module did not put there.
  if fileExists(destination) or symlinkExists(destination):
    raise newException(RenameError, destination & " exists and is not a directory")
  if not dirExists(destination): return ""
  var lines = @[""]
  if fileExists(destination / stampName): lines = readFile(destination / stampName).splitLines
  for entry in walkDir(destination, relative = true, checkDir = true):
    if entry.path != stampName and entry.path notin lines[1 .. ^1]:
      raise newException(RenameError, destination & " holds something this did not make: " & entry.path)
  for name in lines[1 .. ^1]:
    if not fileExists(destination / name): return ""
  lines[0]

proc rename(source, target, suffix: string, entries: seq[Entry], answer: var UniqueNames) =
  ## Fills the empty directory `target`.
  var names: Table[string, string]   # by the file name others refer to
  for (name, _) in entries:
    names[name] = withSuffix(name, suffix)
    answer.renamed.add RenamedLibrary(old: name, name: names[name])

  var libraries: seq[tuple[name, id: string]]
  for (name, isLink) in entries:
    if isLink:
      let to = expandSymlink(source / name)
      if to in names:   # a link within the directory
        createSymlink(names[to], target / names[name])
        continue
    copyFile(source / name, target / names[name])
    libraries.add (name, extractFilename(installName(source / name)))
  for (name, id) in libraries:
    # An install name that is no file's name: the library is still what is meant by it.
    if id notin names: names[id] = names[name]

  for (name, id) in libraries:
    let file = target / names[name]
    var args = @["-id", "@rpath/" & names[id]]
    var refersToVendored = false
    for reference in references(source / name):
      let leaf = extractFilename(reference)
      if leaf == id or ofSystem(reference): continue
      if leaf in names and "/../" notin reference:
        args.add ["-change", reference, "@rpath/" & names[leaf]]
        refersToVendored = true
      else:
        answer.outside.add OutsideReference(library: name, reference: reference)
    # Only where it is needed: the room for load commands is small.
    if refersToVendored and not looksBesideItself(source / name): args.add ["-add_rpath", "@loader_path"]
    discard tool("install_name_tool", args & file)
    # The edit invalidates the signature, and arm64 runs nothing unsigned.
    discard tool("codesign", ["--force", "--sign", "-", file])

proc uniqueVendorNames*(source, destination, suffix: string): UniqueNames {.raises: [].} =
  ## Copies the libraries directly in `source` to the new directory
  ## `destination` as `lib<name>-<suffix>`, with their versions and links, and
  ## makes them refer to each other by those names. `source` stays as it is. A
  ## `destination` made before is replaced if the libraries changed, and one that
  ## holds anything else is an error.
  ## A library that opens another by a name of its own (`dlopen`) still uses the
  ## old name. The signatures are ad hoc: sign again to distribute.
  when not defined(macosx):
    result.error = "only macOS looks for the file name of a library first; use addVendorRpath here"
  else:
    var partial = ""
    try:
      if suffix.len == 0 or not suffix.allCharsInSet(Letters + Digits + {'_', '-'}):
        raise newException(RenameError, "the suffix is not made of letters, digits, '_' and '-': '" & suffix & "'")
      let (entries, others) = libraryEntries(source)
      let wanted = identity(source, suffix, entries)
      if madeFrom(destination) == wanted: return UniqueNames(upToDate: true)
      result.skipped = others
      let parent = parentDir(absolutePath(destination))
      createDir(parent)
      partial = createTempDir(".unique_names_", "", parent)
      rename(source, partial, suffix, entries, result)
      var stamp = wanted
      for r in result.renamed: stamp.add "\n" & r.name
      writeFile(partial / stampName, stamp)
      setFilePermissions(partial, getFilePermissions(source))
      if dirExists(destination): removeDir(destination)   # only what this module made, as seen above
      moveDir(partial, destination)
    except CatchableError as e:
      result = UniqueNames(error: e.msg)
      if partial.len > 0:
        try: removeDir(partial)
        except OSError as left: result.error.add "; " & partial & " could not be removed: " & left.msg

when isMainModule:
  const usage = """
usage: unique_names <source> <destination> <suffix>

Copies the .dylib files of <source> to the directory <destination> as
lib<name>-<suffix>.dylib and makes them refer to each other by those names, so
that no library in DYLD_LIBRARY_PATH is loaded in their place. Then link with
-L<destination> -l<name>-<suffix>. Run again, it writes only if they changed; a
directory it did not make is left alone. macOS only.

  --help    this text; there is nothing more under --help=all

exit code: 0 done, 1 not done (nothing was written), 2 called wrongly"""

  proc main(args: seq[string]): int =
    if args.len == 1 and args[0] in ["--help", "--help=all"]:
      echo usage
      return 0
    if args.len != 3 or args[0].startsWith("-") or args[1].startsWith("-") or "" in args:
      stderr.writeLine usage
      return 2
    let answer = uniqueVendorNames(args[0], args[1], args[2])
    if answer.error.len > 0:
      stderr.writeLine "error: " & answer.error
      return 1
    if answer.upToDate: echo "up to date: ", args[1]
    for r in answer.renamed: echo r.old, " -> ", r.name
    for s in answer.skipped: echo "not copied: ", s
    for o in answer.outside: echo "not vendored: ", o.library, " needs ", o.reference

  quit main(commandLineParams())
