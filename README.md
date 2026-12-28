# nim-vendor-lib

Vendor dynamic library path resolution for Nim FFI.

Solves the `dlopen` path resolution problem when using `{.dynlib.}` with
vendored (bundled) shared libraries across macOS, Linux, and Windows.

## Problem

Nim's `{.dynlib: "libfoo.dylib".}` calls `dlopen("libfoo.dylib")` at runtime.
Bare library names only search system paths — not your project's `vendor/lib/`
directory. Environment variables (`DYLD_LIBRARY_PATH`, `LD_LIBRARY_PATH`) are
unreliable (macOS SIP strips them, deployment complexity).

## Install

```
requires "nim_vendor_lib >= 0.2.0"
```

## Usage

### Basic: Vendor library binding

```nim
import nim_vendor_lib

# Compile-time path resolution for vendored libraries
const ttsLib = vendorDynlib("qwen3tts")
# macOS:   ./vendor/lib/libqwen3tts.dylib
# Linux:   ./vendor/lib/libqwen3tts.so
# Windows: vendor/lib/qwen3tts.dll

proc tts_init(): cint {.cdecl, importc, dynlib: ttsLib.}
proc tts_free() {.cdecl, importc, dynlib: ttsLib.}
```

### Custom vendor directory

```nim
const ttsLib = vendorDynlib("qwen3tts", vendorDir = "vendor/lib/tts")
# macOS: ./vendor/lib/tts/libqwen3tts.dylib
```

### Subdirectory within vendor

```nim
const svLib = vendorDynlib("sensevoice", subdir = "sensevoice")
# macOS: ./vendor/lib/sensevoice/libsensevoice.dylib
```

### Absolute vendor directory (installed binaries)

```nim
const sudachiLibDir {.strdefine.} = "vendor/lib"
const sudachiLib = vendorDynlib("sudachi_c", vendorDir = sudachiLibDir)
# nim c -d:sudachiLibDir=/Users/me/.local/lib ...
# macOS: /Users/me/.local/lib/libsudachi_c.dylib  (no "./" prefix, CWD-independent)
```

See ADR-VENDORLIB-0003.

### System libraries (non-vendored)

```nim
const cudaLib = systemDynlib("cuda")
# macOS:   libcuda.dylib
# Linux:   libcuda.so
# Windows: cuda.dll

# Per-platform overrides
const wasmLib = systemDynlib("wasmtime",
  macosPath = "/opt/homebrew/lib/libwasmtime.dylib",
  linuxName = "libwasmtime.so.25",
  windowsName = "wasmtime.dll")
```

### Rpath injection (for `@rpath` references in vendor dylibs)

```nim
import nim_vendor_lib

# Adds @executable_path + @loader_path (macOS) or $ORIGIN (Linux)
addVendorRpath("vendor/lib/tts")

# Absolute path for non-standard system library locations
addVendorRpathAbsolute("/opt/homebrew/lib")
```

### Package managers' search paths (`DYLD_LIBRARY_PATH` / `LD_LIBRARY_PATH`)

A package manager may put its library directory in the loader's search variable
(mise's Nim plugin sets `DYLD_LIBRARY_PATH=/opt/homebrew/lib`). macOS dyld looks
there for a library's *file name* before the vendored path, absolute or relative,
and before `LC_RPATH`, so a library of the same name there replaces the vendored one.

```nim
import nim_vendor_lib

# First thing in main: start again without the directories that shadow a vendored
# library; the other directories stay. Returns when nothing shadows. On macOS a dropped
# directory is looked in last, so what only it holds is still found by its name.
let relaunch = relaunchWithoutShadowing(["vendor/lib", "vendor/lib/tts"])
if relaunch.error.len > 0: quit relaunch.error

# A lazyImport library that is shadowed is not loaded: openFoo().shadowedBy names the file.

# Libraries linked with -l are loaded before main: list the ones taken from elsewhere.
let found = foreignVendorImages(["vendor/lib"])
```

A library that lacks a function the program needs stops it before `main`, so before the
relaunch: `{.dynlib.}` ("could not import") and `-l` ("Symbol not found") both bind first.

- Declare it with `lazyImport` instead of `{.dynlib.}` and open it after the relaunch:

```nim
import nim_vendor_lib
const fooLib = vendorDynlib("foo")
proc which(): cint {.lazyImport: foo.}
lazyDynlibOpen(foo, fooLib)      # after the last lazyImport; defines openFoo()

proc main() =
  let relaunch = relaunchWithoutShadowing(["vendor/lib"])
  if relaunch.error.len > 0: quit relaunch.error
  let lib = openFoo()
  if not lib.ok: quit "not opened: " & lib.missing
  echo which()
main()
```

- Or give the vendored files names nobody else uses. dyld looks in `DYLD_LIBRARY_PATH` for the
  file name, so nothing shadows them and no relaunch is needed:

```nim
import nim_vendor_lib
# instead of {.passL: "-Lvendor/lib -lfoo".} and addVendorRpath("vendor/lib")
linkVendored("vendor/lib", "myapp", ["foo"])
```

  While compiling for macOS this copies the libraries to `vendor/lib-myapp` as
  `libfoo-myapp.dylib` and links those; it copies again when the libraries changed. Ship that
  directory, and leave it out of version control. Elsewhere it links `vendor/lib` as it is.
  `vendor/lib` is looked for from the calling file upwards.

  For `{.dynlib.}` run the step yourself and name
  `vendorDynlib("foo-myapp", vendorDir = "vendor/lib-myapp")`:

```bash
nim r nim-vendor-lib/src/nim_vendor_lib/unique_names.nim vendor/lib vendor/lib-myapp myapp
# libfoo.dylib -> libfoo-myapp.dylib
# libfoo.1.dylib -> libfoo-myapp.1.dylib
```

  The copies refer to each other by the new names, so a library's own dependencies are
  covered. What is needed but not vendored is listed. A library that opens another by a fixed name with `dlopen` still uses the old name.
  Only the vendored files are protected: a library of macOS itself (libpng, libtiff) is still
  replaced by one of its name in `DYLD_LIBRARY_PATH`. The signatures are ad hoc: sign again to distribute. A build script can call
  `uniqueVendorNames` of `nim_vendor_lib/unique_names` instead. See ADR-VENDORLIB-0009.

On Linux, `addVendorRpath` writes `DT_RPATH` (`--disable-new-dtags`), which ld.so
looks in before `LD_LIBRARY_PATH`. See ADR-VENDORLIB-0006.

A relative directory is looked up in the working directory and beside the program, so an
installed program that is linked with its libraries can be started from anywhere. A path of
`vendorDynlib` is relative to the working directory: started from elsewhere, such a library
does not open, and the dropped directories are not looked in for it. See ADR-VENDORLIB-0008.

### Exchanging a library while the program runs

`{.dynlib.}` binds once, at the start (a nimony code reload binds it again when the source
names another library). `replaceable` takes a path that is only known at run time. It
looks a function up when it is first called, and again after another build was loaded. A build
that lacks a needed function is refused and the one in use goes on. Works with Nim 2 and nimony.

```nim
import nim_vendor_lib/replaceable

type Answer = proc (): cint {.cdecl.}
var engine {.threadvar.}: ReplaceableLib
var answerAt {.threadvar.}: BoundProc        # one per C function
proc answer(): cint = engine.at(answerAt, "answer", Answer)()

let r = engine.load("./libengine.2.dylib", ["answer"])
if r.kind in {lkMissing, lkLacks, lkShadowed}: echo "still the old build: ", r.missing
```

Give every build a path of its own. What the old build holds in its own memory is not
carried over. [`examples/nimony_reload/`](examples/nimony_reload) (video 18) does this from a nimony code reload
([nimony#3651](https://github.com/nim-lang/nimony/pull/3651), not merged yet) on macOS arm64, and on
Linux x86-64 with `-d:useLibc`; `tools/check_nimony_reload.sh` checks it. See ADR-VENDORLIB-0007.

## Directory layout

```
your-project/
├── src/
│   └── ffi_bindings.nim      # import nim_vendor_lib; const lib = vendorDynlib(...)
├── vendor/
│   └── lib/
│       ├── libqwen3tts.dylib  # primary vendor library
│       └── libggml.0.dylib    # transitive dependency (same dir)
├── nim.cfg                    # optional: --path for nim_vendor_lib
└── your_project.nimble
```

## nim.cfg integration

```ini
# Add nim-vendor-lib to import path (if not managed by nimble)
--path:"../nim-vendor-lib/src"

# Rpath can also be injected via nim.cfg instead of addVendorRpath
# macOS
--passL:"-Wl,-rpath,@executable_path/vendor/lib"
--passL:"-Wl,-rpath,@loader_path/vendor/lib"

# Linux
# --passL:"-Wl,-rpath,$ORIGIN/vendor/lib"
```

## Platform behavior

| Platform | Path prefix | Library prefix | Extension | CWD resolution |
|----------|-------------|----------------|-----------|----------------|
| macOS    | `./`        | `lib`          | `.dylib`  | `./` required — bare names search system paths only |
| Linux    | `./`        | `lib`          | `.so`     | `./` required — same as macOS |
| Windows  | (none)      | (none)         | `.dll`    | `LoadLibrary` searches CWD by default |

## Transitive dependencies

When your vendor library depends on other shared libraries (e.g., `libqwen3tts` → `libggml`),
those dependencies must be resolvable at runtime. This is **outside the scope** of nim-vendor-lib.

Place all transitive dependencies in the same vendor directory, and configure the
primary library's rpath at build time:

```bash
# macOS: ensure libqwen3tts finds libggml in the same directory
install_name_tool -add_rpath @loader_path/ libqwen3tts.dylib
install_name_tool -id @rpath/libggml.0.dylib libggml.0.dylib

# Linux
patchelf --set-rpath '$ORIGIN' libqwen3tts.so
```

See [ADR-VENDORLIB-0002](docs/adr/ADR-VENDORLIB-0002-transitive-dependency-scope.md) for the full rationale.

## Support and commercial use

The MIT license allows commercial use. Bugs and questions go to the issues of this repository.

There is no paid support. We are considering commercial support and are open to funding for it; nothing is on offer yet. Grants are welcome. Joint development is possible in a few cases only, because we have little time to negotiate rights. We do not do contract work. If you would use it or help to fund it, please open an issue here and say what you want to build and what you would need. Issues are public, so leave out what is confidential. The open source work, this library included, can be supported through [GitHub Sponsors](https://github.com/sponsors/jasagiri).

## Design decisions

- [ADR-VENDORLIB-0001: Vendor Dynamic Library Path Resolution](docs/adr/ADR-VENDORLIB-0001-vendor-dynlib-path-resolution.md)
- [ADR-VENDORLIB-0002: Transitive Dependency Scope](docs/adr/ADR-VENDORLIB-0002-transitive-dependency-scope.md)
- [ADR-VENDORLIB-0003: Absolute vendorDir Is Used Verbatim](docs/adr/ADR-VENDORLIB-0003-absolute-vendor-dir.md)
- [ADR-VENDORLIB-0006: A package manager's search path does not hide a vendored library](docs/adr/ADR-VENDORLIB-0006-package-manager-search-path.md)
- [ADR-VENDORLIB-0007: Exchange a library while the program runs](docs/adr/ADR-VENDORLIB-0007-exchange-a-library-while-running.md)
- [ADR-VENDORLIB-0008: Relaunch from any directory](docs/adr/ADR-VENDORLIB-0008-relaunch-from-any-directory.md)
- [ADR-VENDORLIB-0009: File names nobody else uses](docs/adr/ADR-VENDORLIB-0009-names-nobody-else-uses.md)
