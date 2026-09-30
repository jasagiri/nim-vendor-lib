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
requires "nim_vendor_lib >= 0.1.0"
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

## Design decisions

- [ADR-VENDORLIB-0001: Vendor Dynamic Library Path Resolution](docs/adr/ADR-VENDORLIB-0001-vendor-dynlib-path-resolution.md)
- [ADR-VENDORLIB-0002: Transitive Dependency Scope](docs/adr/ADR-VENDORLIB-0002-transitive-dependency-scope.md)
- [ADR-VENDORLIB-0003: Absolute vendorDir Is Used Verbatim](docs/adr/ADR-VENDORLIB-0003-absolute-vendor-dir.md)
