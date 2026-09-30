import std/unittest
import nim_vendor_lib/vendor_lib

suite "vendorDynlib":
  test "Given bare name Then produces platform-appropriate path":
    const p = vendorDynlib("qwen3tts")
    when defined(windows):
      check p == "vendor/lib/qwen3tts.dll"
    elif defined(macosx):
      check p == "./vendor/lib/libqwen3tts.dylib"
    else:
      check p == "./vendor/lib/libqwen3tts.so"

  test "Given custom vendorDir Then uses that dir":
    const p = vendorDynlib("qwen3tts", vendorDir = "vendor/lib/tts")
    when defined(windows):
      check p == "vendor/lib/tts/qwen3tts.dll"
    elif defined(macosx):
      check p == "./vendor/lib/tts/libqwen3tts.dylib"
    else:
      check p == "./vendor/lib/tts/libqwen3tts.so"

  test "Given subdir Then includes subdir in path":
    const p = vendorDynlib("sensevoice", subdir = "sensevoice")
    when defined(windows):
      check p == "vendor/lib/sensevoice/sensevoice.dll"
    elif defined(macosx):
      check p == "./vendor/lib/sensevoice/libsensevoice.dylib"
    else:
      check p == "./vendor/lib/sensevoice/libsensevoice.so"

  test "Given empty subdir Then behaves same as no subdir":
    const withEmpty = vendorDynlib("foo", subdir = "")
    const withoutSubdir = vendorDynlib("foo")
    check withEmpty == withoutSubdir

  test "Given single-character subdir Then includes subdir in path":
    const p = vendorDynlib("foo", subdir = "x")
    when defined(windows):
      check p == "vendor/lib/x/foo.dll"
    elif defined(macosx):
      check p == "./vendor/lib/x/libfoo.dylib"
    else:
      check p == "./vendor/lib/x/libfoo.so"

  # SPEC: ADR-VENDORLIB-0003#1 (絶対パスの vendorDir は CWD 相対にしない)
  test "Given absolute vendorDir Then path is used verbatim without ./ prefix":
    when defined(windows):
      const p = vendorDynlib("sudachi_c", vendorDir = "C:/opt/vendor/lib")
      check p == "C:/opt/vendor/lib/sudachi_c.dll"
    elif defined(macosx):
      const p = vendorDynlib("sudachi_c", vendorDir = "/opt/vendor/lib")
      check p == "/opt/vendor/lib/libsudachi_c.dylib"
    else:
      const p = vendorDynlib("sudachi_c", vendorDir = "/opt/vendor/lib")
      check p == "/opt/vendor/lib/libsudachi_c.so"

  # SPEC: ADR-VENDORLIB-0003#2 (絶対パスでも subdir は連結する)
  test "Given absolute vendorDir and subdir Then subdir is appended":
    when defined(windows):
      const p = vendorDynlib("tts", vendorDir = "C:/opt/lib", subdir = "tts")
      check p == "C:/opt/lib/tts/tts.dll"
    elif defined(macosx):
      const p = vendorDynlib("tts", vendorDir = "/opt/lib", subdir = "tts")
      check p == "/opt/lib/tts/libtts.dylib"
    else:
      const p = vendorDynlib("tts", vendorDir = "/opt/lib", subdir = "tts")
      check p == "/opt/lib/tts/libtts.so"

suite "systemDynlib":
  test "Given base name Then produces platform default":
    const p = systemDynlib("cuda")
    when defined(windows):
      check p == "cuda.dll"
    elif defined(macosx):
      check p == "libcuda.dylib"
    else:
      check p == "libcuda.so"

  test "Given platform override Then uses override":
    when defined(windows):
      const p = systemDynlib("wasmtime",
        windowsName = "wasmtime.dll")
      check p == "wasmtime.dll"
    elif defined(macosx):
      const p = systemDynlib("wasmtime",
        macosPath = "/opt/homebrew/lib/libwasmtime.dylib")
      check p == "/opt/homebrew/lib/libwasmtime.dylib"
    else:
      const p = systemDynlib("wasmtime",
        linuxName = "libwasmtime.so.25")
      check p == "libwasmtime.so.25"

  test "Given no override Then falls back to default naming":
    const p = systemDynlib("ggml")
    when defined(windows):
      check p == "ggml.dll"
    elif defined(macosx):
      check p == "libggml.dylib"
    else:
      check p == "libggml.so"
