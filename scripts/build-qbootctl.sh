#!/bin/sh
# build-qbootctl.sh -- cross-build qbootctl for the TB-9707F rootfs.
#
# Produces under $OUT (default build/qbootctl):
#
#   usr/bin/qbootctl
#
# and hands it to install.sh, which copies it into the image.
#
# WHY THIS EXISTS
#
# Qualcomm's ABL keeps the A/B slot state ("active", "boot successful",
# "unbootable", plus the remaining retry count) in the vendor-reserved half of
# each GPT partition entry's attribute field. It charges one attempt against the
# active slot per boot and marks the slot unbootable at zero, after which the
# tablet stops in fastboot instead of booting Linux.
#
# Android's bootctrl HAL pays that back by setting the success bit. This rootfs
# had nothing doing that, so every reboot burned one of seven attempts and the
# device kept landing in the bootloader.
#
# The bit is NOT in the misc partition. Writing misc, which is what the AOSP
# layout would suggest, does nothing here -- Lenovo's ABL does not use
# bootloader_control there. Comparing partition contents across a reboot shows
# no change for the same reason: the attribute lives in the GPT itself.
#
# WHY NOT ROLL OUR OWN
#
# qbootctl is linux-msm's port of the AOSP HAL: gpt_disk_commit() rewrites the
# primary header, the primary entry array, the backup header and the backup
# entry array, with both CRCs recomputed. Both copies matter -- which one ABL
# trusts is not documented, so both have to agree. Do not replace this with a
# hand-rolled GPT patcher.
#
# UPSTREAM
#
#   https://github.com/linux-msm/qbootctl
#
# Pinned here so a rebuild produces the same binary. Bump deliberately.
#
# BUILD ENVIRONMENT
#
# A plain cross compiler, no chroot: qbootctl needs only libc and zlib, and the
# arm64 cross toolchain builds it directly. Host prerequisites:
#
#   apt-get install --no-install-recommends \
#       gcc-aarch64-linux-gnu meson ninja-build zlib1g-dev
#
# Do not build this on the device. The device only verifies.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
out=${OUT:-$here/build/qbootctl}
ref=${QBOOTCTL_REF:-39a6e6daaf029fb0a083777679a15ea2c18f72de}
repo=${QBOOTCTL_REPO:-https://github.com/linux-msm/qbootctl}
work=${WORK:-$here/build/qbootctl-src}
jobs=${JOBS:-$(nproc 2>/dev/null || echo 2)}

say() { echo "build-qbootctl: $*"; }
die() { say "$*"; exit 1; }

# --- sanity ----------------------------------------------------------------

command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 \
	|| die "aarch64-linux-gnu-gcc not found (apt-get install gcc-aarch64-linux-gnu)"
command -v meson >/dev/null 2>&1 || die "meson not found"
command -v ninja >/dev/null 2>&1 || die "ninja not found"

# --- 1. source -------------------------------------------------------------

if [ ! -d "$work/.git" ]; then
	say "fetching qbootctl $ref"
	rm -rf "$work"
	mkdir -p "$(dirname "$work")"
	git clone "$repo" "$work"
	git -C "$work" checkout --detach "$ref"
else
	cur=$(git -C "$work" rev-parse HEAD)
	if [ "$cur" != "$ref" ]; then
		say "work tree is at $cur, checking out $ref"
		git -C "$work" fetch origin
		git -C "$work" checkout --detach "$ref"
	fi
fi

# --- 2. cross file ---------------------------------------------------------

cat > "$work/arm64.ini" <<'EOF'
[binaries]
c = 'aarch64-linux-gnu-gcc'
ar = 'aarch64-linux-gnu-ar'
strip = 'aarch64-linux-gnu-strip'
pkg-config = 'pkg-config'

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF

# --- 3. build --------------------------------------------------------------

rm -rf "$work/build-arm64"
meson setup "$work/build-arm64" "$work" --cross-file "$work/arm64.ini" >/dev/null
ninja -C "$work/build-arm64" -j "$jobs"

# --- 4. stage --------------------------------------------------------------

rm -rf "$out"
mkdir -p "$out/usr/bin"
install -m 755 "$work/build-arm64/qbootctl" "$out/usr/bin/qbootctl"

# Prove the staged binary is what we think it is, so a wrong toolchain or a
# silent host build cannot slip through.
case $(file -b "$out/usr/bin/qbootctl") in
*"ARM aarch64"*) ;;
*) die "$out/usr/bin/qbootctl is not an aarch64 binary" ;;
esac

say "staged $out/usr/bin/qbootctl ($(stat -c %s "$out/usr/bin/qbootctl") bytes)"
say "install.sh picks it up from \$out/usr"

# --- deb packaging -----------------------------------------------------------
# Package the staged tree as a model-suffixed .deb so a distro upgrade of the
# stock package can never overwrite it (see scripts/mkdeb.sh).
MODEL_TAG=${MODEL_TAG:-tb9707f}
sh "$here/scripts/mkdeb.sh" "qbootctl-$MODEL_TAG" "${DEB_VERSION:-0.1.0-1${MODEL_TAG}1}" "$out" qbootctl "libc6"
