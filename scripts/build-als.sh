#!/bin/sh
# build-als.sh -- build platform/src/tb9707f-als.c into build/tb9707f-als.
#
# The daemon is C with libsystemd only: no interpreter, no glib, no GObject
# introspection. That is deliberate -- a Python daemon breaks with every
# distro release (3.12 -> 3.14 took the interpreter with it), while libsystemd
# ships with the init system on every image and keeps its ABI.
#
# The output is architecture-specific, so it is built here and not checked in.
# Run this in an arm64 environment: the target device itself, or the arm64
# chroot used for the other components (scripts/build-hexagonrpc.sh).
#
#   sh scripts/build-als.sh                     # native
#   CC=aarch64-linux-gnu-gcc sh scripts/build-als.sh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
CC=${CC:-cc}
out=$here/build

command -v "$CC" >/dev/null 2>&1 || {
	echo "build-als.sh: $CC not found (install gcc / binutils-aarch64-linux-gnu)" >&2
	exit 1
}
pkg-config --exists libsystemd || {
	echo "build-als.sh: libsystemd dev files not found (install libsystemd-dev)" >&2
	exit 1
}

mkdir -p "$out"
# shellcheck disable=SC2086
"$CC" -O2 -Wall -Wextra -o "$out/tb9707f-als" "$here/platform/src/tb9707f-als.c" \
	$(pkg-config --cflags --libs libsystemd) -lm

# The self-test is cheap and catches a broken curve table or a bad build.
"$out/tb9707f-als" --self-test
echo "built: $out/tb9707f-als"

# --- deb packaging (single binary -> staged usr/bin) -------------------------
MODEL_TAG=${MODEL_TAG:-tb9707f}
stage=$(mktemp -d)
mkdir -p "$stage/usr/bin"
install -m 0755 "$out/tb9707f-als" "$stage/usr/bin/tb9707f-als"
sh "$here/scripts/mkdeb.sh" "tb9707f-als" "${DEB_VERSION:-0.1.0-1${MODEL_TAG}1}" "$stage" "" "libc6, libsystemd0"
rm -rf "$stage"
