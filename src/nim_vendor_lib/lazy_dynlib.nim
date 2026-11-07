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

import std/[macros, macrocache, dynlib, strutils]

type
  DynlibOpen* = object
    ## What opening a library found.
    ok*: bool
    path*: string     ## The library that was opened.
    missing*: string  ## When not ok: the library path if it did not open, or the first symbol it lacks.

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
  ## without opening the library again.
  let libraryName = $library
  let openName = ident("open" & capitalizeAscii(libraryName))
  let cached = ident("lazyDynlib_" & libraryName & "_opened")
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
    var `cached`: DynlibOpen
    proc `openName`*(): DynlibOpen =
      if `cached`.ok: return `cached`
      let `where`: string = `path`
      let `handle` = loadLib(`where`)
      if `handle`.isNil:
        return DynlibOpen(ok: false, path: `where`, missing: `where`)
      var `found`: array[`count`, pointer]
      `lookups`
      `assigns`
      `cached` = DynlibOpen(ok: true, path: `where`)
      `cached`
