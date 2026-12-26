#!/usr/bin/env bash
# SPEC: ADR-VENDORLIB-0007#7. A nimony program runs under nifexec, and a code reload
# takes another build of its C library, then one that lacks a function. macOS arm64, and
# Linux x86-64 with glibc. On Linux the program has to use libc (-d:useLibc), as a static
# one has no loader, and nifexec has to be one that runs such programs.
#
#   NIMONY=<nimony> NIFEXEC=<nifexec> tools/check_nimony_reload.sh
set -euo pipefail
cd "$(dirname "$0")/.."
case $(uname) in
  Darwin) ext=dylib; libc= ;;
  Linux) ext=so; libc=-d:useLibc ;;
  *) echo "FAIL: this check needs macOS or Linux" >&2; exit 1 ;;
esac
nimony=${NIMONY:-nimony}; nifexec=${NIFEXEC:-nifexec}
root=$PWD
work=$(mktemp -d)
pid=
end() { [ -z "$pid" ] || kill "$pid" 2>/dev/null || true; rm -rf "$work"; }
trap end EXIT
for v in 1 2 3; do cc -shared -fPIC -DVERSION=$v -o "$work/libengine.$v.$ext" examples/nimony_reload/engine.c; done
cp examples/nimony_reload/step1.nim "$work/prog.nim"
cd "$work"
build="$nimony n $libc --opt:none --noLinking --path:$root/src prog.nim"
$build > build.txt 2>&1 || { cat build.txt; exit 1; }
main=
for f in nimcache/n/*/*.asm.nif; do
  [ "$(basename "$(dirname "$f")").asm.nif" = "$(basename "$f")" ] && main=$f
done
[ -n "$main" ] || { echo "FAIL: no main module was written" >&2; exit 1; }
"$nifexec" run --build:"$build" "$main" > out.txt 2>&1 &
pid=$!

# expect <line>: the program prints it within 10 seconds
expect() {
  for _ in $(seq 100); do grep -qxF "$1" out.txt && { echo "ok: $1"; return; }; sleep 0.1; done
  echo "FAIL: the program did not print: $1" >&2; tail -5 out.txt >&2; exit 1
}
expect "step1 1"
cp "$root/examples/nimony_reload/step2.nim" prog.nim
"$nifexec" reload "$main"
expect "sum 203"
expect "step2 2"
cp "$root/examples/nimony_reload/step3.nim" prog.nim
"$nifexec" reload "$main"
expect "lkLacks nope"
expect "step3 2"
kill -0 "$pid" || { echo "FAIL: the program ended" >&2; exit 1; }
echo "PASS"
