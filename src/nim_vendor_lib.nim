## nim_vendor_lib -- Vendor dynamic library path management for Nim FFI.
##
## Solves the dlopen path resolution problem across platforms:
## - macOS: @rpath + LC_RPATH injection
## - Linux: @rpath + RUNPATH injection
## - Windows: bare DLL name (PATH-based)
##
## `lazyImport` opens a library when the program asks for it instead of at
## program start (ADR-VENDORLIB-0004).
##
## `library_shadow` finds libraries that a package manager's directory in
## `DYLD_LIBRARY_PATH` / `LD_LIBRARY_PATH` would load in place of the
## vendored ones, and can start the program again without it (ADR-VENDORLIB-0006).
##
## `linkVendored` links vendored libraries that such a directory cannot replace (ADR-VENDORLIB-0009).

import nim_vendor_lib/vendor_lib
import nim_vendor_lib/vendor_rpath
import nim_vendor_lib/lazy_dynlib
import nim_vendor_lib/library_shadow
import nim_vendor_lib/link_vendored

export vendor_lib
export vendor_rpath
export lazy_dynlib
export library_shadow
export link_vendored
