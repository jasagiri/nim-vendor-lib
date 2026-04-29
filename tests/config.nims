# Make `import nim_vendor_lib/vendor_lib` resolve when tests are launched
# via `nimble test` (which only adds `--path:.` and the package's nimble
# path, neither of which exposes `src/`). Audit #4.
switch("path", "../src")
