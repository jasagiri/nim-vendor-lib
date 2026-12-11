## A C library bound so that it is opened when the program asks for it, not
## when the program starts (ADR-VENDORLIB-0004).
##
## `{.importc, dynlib: path.}` opens every library at program start: one
## missing library or symbol stops the program before `main`, even when the
## code that would use it never runs. A program that has optional parts (a
## model runner whose speech engines are absent on one machine) cannot start.
##
## Usage, in the module that binds the library:
##
## .. code-block:: nim
##   const sherpaLib = vendorDynlib("sherpa-onnx-c-api", vendorDir = "vendor/lib/tts")
##   proc SherpaOnnxDestroyOfflineRecognizer*(r: ptr Recognizer) {.lazyImport: sherpaOnnx.}
##   ...
##   lazyDynlibOpen(sherpaOnnx, sherpaLib)   # after the last lazyImport; defines openSherpaOnnx*()
##
## Each `lazyImport` proc keeps its name, parameters and export marker, so its
## callers do not change. It calls through a pointer that `open<Name>` fills;
## calling it before a successful open is a programming error (AssertionDefect).

import std/[macros, macrocache, dynlib, strutils, locks, atomics]
import ./library_shadow

type
  DynlibOpen* = object
    ## What opening a library found.
    ok*: bool
    path*: string     ## The library that was opened.
    missing*: string  ## When not ok: the library path if it did not open, or the first symbol it lacks.
    shadowedBy*: string ## When not empty: the file the loader would have taken in place of `path` (ADR-VENDORLIB-0006); nothing was loaded.

const registry = CacheSeq"nim_vendor_lib.lazy_dynlib"
  ## (library name, pointer variable, C symbol) of every lazyImport, in order.

proc pointerVar(library, symbol: string): string =
  "lazyDynlib_" & library & "_" & symbol

proc stripExport(n: NimNode): NimNode =
  if n.kind == nnkPostfix: n[1] else: n

macro lazyImport*(library: untyped, definition: untyped): untyped =
  ## Binds a C function of `library` by its Nim name; see the module comment.
  definition.expectKind nnkProcDef
  if definition.body.kind != nnkEmpty:
    error("a lazyImport proc has no body: the library gives it", definition)
  let libraryName = $library
  let symbol = $definition.name.stripExport
  let variable = ident(pointerVar(libraryName, symbol))
  # The pointer's type: the proc's parameters, the C calling convention.
  let params = definition.params.copyNimTree
  let pointerType = nnkProcTy.newTree(params,
    nnkPragma.newTree(ident"cdecl", ident"gcsafe",
      nnkExprColonExpr.newTree(ident"raises", nnkBracket.newTree())))
  # The wrapper's parameters get fresh names: a C parameter may be called
  # `result`, which a proc with a return value cannot have.
  var arguments: seq[NimNode]
  var wrapperParams = nnkFormalParams.newTree(params[0].copyNimTree)
  for i in 1 ..< params.len:
    var group = nnkIdentDefs.newTree()
    for j in 0 ..< params[i].len - 2:
      let fresh = ident("lazyDynlibArg" & $arguments.len)
      group.add fresh
      arguments.add fresh
    group.add params[i][^2].copyNimTree
    group.add params[i][^1].copyNimTree
    wrapperParams.add group
  let call = newCall(variable, arguments)
  let message = newLit(libraryName & ": " & symbol & " was called before open" &
    capitalizeAscii(libraryName) & "() succeeded")
  var wrapper = definition.copyNimTree
  wrapper.params = wrapperParams
  wrapper.pragma = nnkPragma.newTree(ident"inline")
  wrapper.body = quote do:
    if `variable`.isNil: raiseAssert `message`
    `call`
  registry.add nnkPar.newTree(newLit(libraryName), newLit($variable), newLit(symbol))
  result = newStmtList(
    nnkVarSection.newTree(nnkIdentDefs.newTree(variable, pointerType, newEmptyNode())),
    wrapper)

macro lazyDynlibOpen*(library: untyped, path: untyped): untyped =
  ## Defines `open<Library>*(): DynlibOpen`, which opens the library at
  ## `path` and binds every `lazyImport` of `library` declared before it.
  ## It binds all of them or none. Once it has succeeded, it answers the same
  ## without opening the library again. It does not load a library that the
  ## loader would take from its search variable instead of `path`
  ## (ADR-VENDORLIB-0006): `shadowedBy` names that file.
  ##
  ## Any thread may call it, at once with others (ADR-VENDORLIB-0005): one
  ## lock serialises the opening, and what a success leaves behind (a flag,
  ## the path copied to shared memory, the bound pointers) is not GC'd
  ## memory, so the proc is gcsafe whenever `path` is.
  let libraryName = $library
  let openName = ident("open" & capitalizeAscii(libraryName))
  let lock = ident("lazyDynlib_" & libraryName & "_lock")
  let opened = ident("lazyDynlib_" & libraryName & "_opened")
  let savedPath = ident("lazyDynlib_" & libraryName & "_path")
  let savedLen = ident("lazyDynlib_" & libraryName & "_pathLen")
  let answer = genSym(nskProc, "answer")
  let handle = genSym(nskLet, "handle")
  let where = genSym(nskLet, "where")
  let found = genSym(nskVar, "found")
  var lookups = newStmtList()
  var assigns = newStmtList()
  var index = 0
  for entry in registry:
    if entry[0].strVal != libraryName: continue
    let symbol = entry[2].strVal
    let variable = ident(entry[1].strVal)
    let symbolLit = newLit(symbol)
    let i = newLit(index)
    lookups.add quote do:
      `found`[`i`] = symAddr(`handle`, `symbolLit`)
      if `found`[`i`].isNil:
        unloadLib(`handle`)
        return DynlibOpen(ok: false, path: `where`, missing: `symbolLit`)
    # A symbol's address taken as the function it is declared to be: the
    # declaration above is the only description of it there is.
    assigns.add quote do:
      `variable` = cast[typeof(`variable`)](`found`[`i`])
    inc index
  if index == 0:
    error("no lazyImport of " & libraryName & " is declared before lazyDynlibOpen", library)
  let count = newLit(index)
  result = quote do:
    var `lock`: Lock
    initLock(`lock`)
    var `opened`: Atomic[bool]
    var `savedPath`: ptr char
    var `savedLen`: int
    proc `answer`(): DynlibOpen =
      ## The success, rebuilt from what the opening thread left.
      var p = newString(`savedLen`)
      if `savedLen` > 0: copyMem(addr p[0], `savedPath`, `savedLen`)
      DynlibOpen(ok: true, path: p)
    proc `openName`*(): DynlibOpen =
      if `opened`.load(moAcquire): return `answer`()
      withLock `lock`:
        if `opened`.load(moRelaxed): return `answer`()
        let `where`: string = `path`
        # The loader looks in its search variable before the path; a library
        # of the same name there would be loaded instead (ADR-VENDORLIB-0006).
        let shadow = shadowingFile(`where`)
        if shadow.len > 0:
          return DynlibOpen(ok: false, path: `where`, missing: `where`, shadowedBy: shadow)
        let `handle` = loadLib(`where`)
        if `handle`.isNil:
          return DynlibOpen(ok: false, path: `where`, missing: `where`)
        var `found`: array[`count`, pointer]
        `lookups`
        `assigns`
        `savedLen` = `where`.len
        `savedPath` = createSharedU(char, max(1, `savedLen`))
        var source = `where`
        if `savedLen` > 0: copyMem(`savedPath`, addr source[0], `savedLen`)
        # Released after the pointers and the path: a thread that sees the
        # flag sees them too.
        `opened`.store(true, moRelease)
        return DynlibOpen(ok: true, path: `where`)
