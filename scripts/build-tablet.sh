#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
case $(uname -m) in
  arm64|aarch64) cc=cc ;;
  *) cc=aarch64-linux-gnu-gcc ;;
esac
cc=${CC:-$cc}
case $("$cc" -dumpmachine) in
  aarch64*-linux-gnu*) ;;
  *) echo 'Expected an arm64 Linux compiler' >&2; exit 1 ;;
esac
mkdir -p "$here/build"
"$cc" -O2 -Wall -Wextra -o "$here/build/tb9707f-tablet" "$here/platform/src/tb9707f-tablet.c"
