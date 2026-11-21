#!/bin/sh
# build-kernel.sh -- deploy the TB-9707F kernel modules into a rootfs tree.
#
#   scripts/build-kernel.sh <kernel-tree> [DESTDIR]
#
# Runs `make modules_install` from <kernel-tree> into $DESTDIR/lib/modules and
# drops the build/source symlinks that must not ship. DESTDIR defaults to
# build/kernel-modules, a staging tree handed to install.sh.
#
# The kernel tree must be the one built with kernel/patches applied: the module
# set is the release boundary, so a module fixed in the tree (e.g.
# nb7vpq904m.ko from patches 0021-0025) only reaches a device through this run.
#
# WHY LOCALVERSION IS FORCED EMPTY
#
# The device refuses modules whose vermagic carries a suffix: a tree built with
# LOCALVERSION auto-detected from git produces `7.3.0+`, and every module then
# fails to load with "version magic ... should be 7.3.0". Passing LOCALVERSION=
# keeps the name plain 7.3.0. See dev/the development notes (audio 24-bit close-out).
#
# Required env when cross-compiling:
#   ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
set -eu

KTREE=${1:?usage: build-kernel.sh <kernel-tree> [DESTDIR]}
here=$(cd "$(dirname "$0")" && pwd)
DESTDIR=${2:-$here/../build/kernel-modules}
ARCH=${ARCH:-arm64}
CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}

[ -f "$KTREE/Makefile" ] || { echo "not a kernel tree: $KTREE" >&2; exit 1; }
[ -f "$KTREE/.config" ] || { echo "no .config in $KTREE (configure and build first)" >&2; exit 1; }

release=$(make -s -C "$KTREE" ARCH="$ARCH" LOCALVERSION= kernelrelease)
echo "kernel release: $release"
echo "staging:        $DESTDIR"

make -C "$KTREE" ARCH="$ARCH" CROSS_COMPILE="$CROSS_COMPILE" LOCALVERSION= \
	INSTALL_MOD_PATH="$DESTDIR" INSTALL_MOD_STRIP=1 modules_install

moddir=$DESTDIR/lib/modules/$release
rm -f "$moddir/build" "$moddir/source"
rm -rf "$moddir/kernel"/*/../.tmp_versions 2>/dev/null || true

n=$(find "$moddir" -name '*.ko' | wc -l)
echo "modules installed: $n"

# The one module this project patches by hand; its absence means the tree did
# not carry kernel/patches 0021-0025.
nb7=$moddir/kernel/drivers/usb/typec/mux/nb7vpq904m.ko
if [ -f "$nb7" ]; then
	echo "nb7vpq904m.ko: $(md5sum "$nb7" | cut -d' ' -f1)"
else
	echo "WARNING: $nb7 missing" >&2
fi

find "$moddir" -name '*.ko' -exec md5sum {} + | sed "s|$moddir/||" > "$DESTDIR/modules.md5"
echo "manifest: $DESTDIR/modules.md5"
