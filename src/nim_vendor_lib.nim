## nim_vendor_lib -- Vendor dynamic library path management for Nim FFI.
##
## Solves the dlopen path resolution problem across platforms:
## - macOS: @rpath + LC_RPATH injection
## - Linux: @rpath + RUNPATH injection
## - Windows: bare DLL name (PATH-based)
##
## `lazyImport` opens a library when the program asks for it instead of at
## program start (ADR-VENDORLIB-0004).

import nim_vendor_lib/vendor_lib
import nim_vendor_lib/vendor_rpath
import nim_vendor_lib/lazy_dynlib

export vendor_lib
export vendor_rpath
export lazy_dynlib
