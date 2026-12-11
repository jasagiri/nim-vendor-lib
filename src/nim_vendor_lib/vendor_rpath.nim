## Compile-time rpath injection for vendor libraries.
##
## Adds LC_RPATH (macOS) or RUNPATH (Linux) entries so that the
## dynamic linker can find `@rpath/libfoo.dylib` references
## produced by `vendorDynlib`.

template addVendorRpath*(vendorDir: string = "vendor/lib") =
  ## Injects linker flags to add rpath entries for `vendorDir`.
  ##
  ## On macOS, emits both `@executable_path` (for the main binary)
  ## and `@loader_path` (for transitive dylib->dylib loading).
  ##
  ## On Linux, emits `$ORIGIN`-relative entries, written as `DT_RPATH`
  ## (`--disable-new-dtags`): ld.so looks in `DT_RPATH` before
  ## `LD_LIBRARY_PATH` and in `DT_RUNPATH` after it, so a package manager's
  ## directory there would shadow the vendored library (ADR-VENDORLIB-0006).
  ## The flag applies to every rpath entry of the program.
  ##
  ## Call once per unique vendor directory in any FFI module.
  ## Duplicate rpath entries are harmless (deduplicated by the linker).
  when defined(macosx):
    {.passL: "-Wl,-rpath,@executable_path/" & vendorDir.}
    {.passL: "-Wl,-rpath,@loader_path/" & vendorDir.}
  elif not defined(windows):
    # Single-quoted: Nim runs the link command through /bin/sh, which would
    # otherwise expand $ORIGIN to nothing and leave "/vendor/lib".
    {.passL: "'-Wl,-rpath,$ORIGIN/" & vendorDir & "'".}
    {.passL: "'-Wl,-rpath,$ORIGIN/../" & vendorDir & "'".}
    {.passL: "-Wl,--disable-new-dtags".}

template addVendorRpathAbsolute*(absDir: string) =
  ## Adds an absolute rpath entry. Use sparingly -- only for
  ## system-installed libraries in non-standard locations
  ## (e.g., /opt/homebrew/lib).
  when not defined(windows):
    {.passL: "-Wl,-rpath," & absDir.}
