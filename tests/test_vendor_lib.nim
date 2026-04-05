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
