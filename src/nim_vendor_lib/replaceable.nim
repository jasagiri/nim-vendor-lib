## A C library that a running program can exchange for a newer build
## (ADR-VENDORLIB-0007). Compiles with Nim 2 and with nimony.
##
## `{.dynlib.}` binds each proc once, when the program starts. That is too early
## for a proc that a code reload adds, and it is final: the old build stays bound.
## Here each proc is looked up when it is first called, and again after `load`
## has taken another build.
##
## .. code-block:: nim
##   type Answer = proc (): cint {.cdecl.}
##   var engine: ReplaceableLib
##   var answerAt: BoundProc              # one per C function; needs no initial value
##   proc answer(): cint = engine.at(answerAt, "answer", Answer)()
##
##   let r = engine.load("./libengine.2.dylib", ["answer"])
##   if r.kind in {lkMissing, lkLacks}: echo "still the old build: ", r.missing
##
## The build in use before stays mapped, as C code may hold pointers into it: a
## callback, a thread, a handle. What the old build has in its own globals and
## heap is not carried over; the program has to end its use of it first.
##
## `load` and calls through `at` must not run at the same time in several threads.

import std/dynlib
when defined(nimony):
  import std/[assertions, syncio]
else:
  import library_shadow

proc stop(message: string) {.noreturn.} =
  when defined(nimony): quit message
  else: raiseAssert message

when defined(nimony):
  type Address = nil pointer   # nimony: a plain `pointer` is never nil
  template toCName(s: var string): cstring = s.toCString
else:
  type Address = pointer
  template toCName(s: var string): cstring = cstring(s)

type
  ReplaceableLib* = object
    ## The build in use. Zeroed: none yet.
    handle: LibHandle
    version: int
  BoundProc* = object
    ## Where one C function is. Zeroed: not looked up yet.
    version: int
    address: Address
  LoadKind* = enum
    lkNew       ## this build is in use now
    lkSame      ## the loader gave the build that is in use already
    lkMissing   ## there is no library at the path; nothing changed
    lkLacks     ## the library lacks a function that is needed; nothing changed
    lkShadowed  ## the loader would take another file (ADR-VENDORLIB-0006); nothing changed
  LoadResult* = object
    kind*: LoadKind
    missing*: string  ## the path, the function or the other file; empty for lkNew and lkSame

proc load*(lib: var ReplaceableLib; path: string; needs: openArray[string]): LoadResult =
  ## Puts the library at `path` into use, if it has all functions of `needs`.
  ##
  ## glibc finds a library that is open by its name: a new file at the path in use is
  ## `lkSame` there, and the old code goes on. Give every build a path of its own.
  when not defined(nimony):
    let shadow = shadowingFile(path)
    if shadow.len > 0: return LoadResult(kind: lkShadowed, missing: shadow)
  let handle = loadLib(path)
  if handle == nil: return LoadResult(kind: lkMissing, missing: path)
  for name in needs:
    var symbol = name
    if symAddr(handle, symbol.toCName) == nil:
      unloadLib(handle)
      return LoadResult(kind: lkLacks, missing: name)
  if handle == lib.handle:
    unloadLib(handle)   # gives back the reference that this `loadLib` took
    return LoadResult(kind: lkSame, missing: "")
  lib.handle = handle
  inc lib.version
  result = LoadResult(kind: lkNew, missing: "")

proc find*(lib: ReplaceableLib; slot: var BoundProc; name: string): Address =
  ## The address of `name` in the build in use. It is an error to ask before a
  ## `load` succeeded, or for a function the build lacks.
  if slot.version != lib.version or slot.address == nil:
    let handle = lib.handle
    if handle == nil: stop(name & " was called before a library was loaded")
    var symbol = name
    let found = symAddr(handle, symbol.toCName)
    if found == nil: stop("the library in use lacks " & name)
    slot.address = found
    slot.version = lib.version
  result = slot.address

proc at*[T](lib: ReplaceableLib; slot: var BoundProc; name: string; t: typedesc[T]): T =
  ## The C function `name` as a `T`, a `cdecl` proc type.
  # cast: the loader gives an untyped address, and `T` is the only description of it.
  cast[T](find(lib, slot, name))
