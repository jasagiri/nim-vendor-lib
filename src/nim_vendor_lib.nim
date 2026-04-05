## nim_vendor_lib -- Vendor dynamic library path management for Nim FFI.
##
## Solves the dlopen path resolution problem across platforms:
## - macOS: @rpath + LC_RPATH injection
## - Linux: @rpath + RUNPATH injection
## - Windows: bare DLL name (PATH-based)

import nim_vendor_lib/vendor_lib
import nim_vendor_lib/vendor_rpath

export vendor_lib
export vendor_rpath
