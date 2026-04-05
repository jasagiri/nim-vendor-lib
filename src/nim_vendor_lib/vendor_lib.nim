## Compile-time vendor library path resolution.
##
## Turns bare library names into platform-appropriate paths for Nim's
## `{.dynlib.}` pragma. Uses CWD-relative paths with "./" prefix so
## that dlopen resolves from the process working directory.
##
## The "./" prefix is critical on macOS/Linux: without it, dlopen treats
## bare names specially and only searches system paths. With "./",
## dlopen treats it as an explicit path relative to CWD.
## Windows does not need "./" — LoadLibrary searches CWD by default,
## and DLL names follow the convention of no "lib" prefix.
##
## For transitive dependencies (e.g., libqwen3tts -> libggml),
## the vendor dylibs should have `@loader_path` in their LC_RPATH
## so they find siblings in the same directory.

proc vendorDynlib*(baseName: string,
                   vendorDir: string = "vendor/lib",
                   subdir: string = ""): string
    {.compileTime, raises: [].} =
  ## Resolves a vendor library base name to a dynlib-compatible path.
  ##
  ## `baseName` is the library name without "lib" prefix or extension
  ## (e.g., "qwen3tts" for libqwen3tts.dylib).
  ##
  ## `vendorDir` is the vendor directory relative to CWD (default: "vendor/lib").
  ##
  ## `subdir` is an optional subdirectory within vendorDir.
  let dir =
    if subdir.len > 0: vendorDir & "/" & subdir
    else: vendorDir
  when defined(windows):
    # Windows: no "./" prefix (LoadLibrary searches CWD by default),
    # no "lib" prefix (Windows convention).
    result = dir & "/" & baseName & ".dll"
  elif defined(macosx):
    result = "./" & dir & "/lib" & baseName & ".dylib"
  else: # Linux
    result = "./" & dir & "/lib" & baseName & ".so"

proc systemDynlib*(baseName: string,
                   macosPath: string = "",
                   linuxName: string = "",
                   windowsName: string = ""): string
    {.compileTime, raises: [].} =
  ## Resolves a system-installed library with per-platform overrides.
  ##
  ## For libraries in standard search paths (CUDA, Vulkan, etc.)
  ## where no vendor directory is used.
  when defined(windows):
    result = if windowsName.len > 0: windowsName
             else: baseName & ".dll"
  elif defined(macosx):
    result = if macosPath.len > 0: macosPath
             else: "lib" & baseName & ".dylib"
  else:
    result = if linuxName.len > 0: linuxName
             else: "lib" & baseName & ".so"
