#!/bin/sh
# build-hexagonrpc.sh -- cross-build hexagonrpcd and its SSC data for TB-9707F.
#
# Produces, under $OUT (default build/hexagonrpc):
#
#   usr/bin/hexagonrpcd
#   usr/lib/aarch64-linux-gnu/libhexagonrpc.so.0.5
#   usr/lib/systemd/system/hexagonrpcd-sdsp.service
#   usr/share/qcom/sm8250/Lenovo/tb9707f/{acdb,dsp,sensors,socinfo}
#
# and hands all of it to install.sh, which copies it into the image.
#
# WHY A LOCAL BUILD
#
# Ubuntu 24.04 ships hexagonrpc 0.4.0 and Debian's 0.5.0 still has no
# `sns_registry` reverse interface. Without it the SLPI's sensor_process dies
# in sns_registry_sensor.c:94 and takes the whole DSP down with it:
#
#   PDM: service 'sensor_process' crash: '...:SNS_REG_INIT:0x62:sns_registry_s'
#
# The seven patches under platform/sources/hexagonrpc/patches/ add it, plus
# writable-registry support the DSP needs to store its calibration.
#
# WHERE THE FIRMWARE COMES FROM
#
# Nothing from the device is committed to this repo. The SSC data files
# (sensors/config/*.json, sensors/sns_reg_config, acdbdata/*.acdb) are read out
# of YOUR OWN vendor.img at build time. Set VENDOR_IMG to point at it.
#
#   *** vendor.img MUST BE BACKED UP FROM RECOVERY BEFORE YOU START. ***
#
#   vendor.img lives inside the `super` dynamic partition on this device, so it
#   cannot be mounted or copied from a running system. Boot to recovery and pull
#   it out there:
#
#     adb shell ls -l /dev/block/by-name/super
#     adb pull /dev/block/by-name/super super.img      # 8 GiB, whole dynamic partition
#     lpunpack super.img .                              # yields vendor.img, product.img, ...
#
#   Or, if you already have a full vendor.img dump, pass it in:
#
#     VENDOR_IMG=/path/to/vendor.img scripts/build-hexagonrpc.sh
#
#   Wrong or mismatched vendor.img does not fail loudly: the DSP loads the
#   config, does not find the sensor it expects, and the registry comes up
#   empty. Check that sensors/config holds about 49 files for this board.
#
# BUILD ENVIRONMENT
#
# The build runs in an arm64 chroot so no toolchain is installed on the target.
# Host prerequisites:
#
#   apt-get install --no-install-recommends \
#       qemu-user-static binfmt-support mmdebstrap
#
# Do not build this on the device. The device only verifies.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
src=$here/platform/sources/hexagonrpc
out=${OUT:-$here/build/hexagonrpc}
vendor_img=${VENDOR_IMG:-}
suite=${SUITE:-noble}
mirror=${MIRROR:-http://mirrors.ustc.edu.cn/ubuntu-ports}
chroot_dir=${CHROOT:-$HOME/.cache/tb9707f/arm64root}
jobs=${JOBS:-$(nproc 2>/dev/null || echo 2)}

say() { echo "build-hexagonrpc: $*"; }
die() { say "$*"; exit 1; }

# --- sanity ----------------------------------------------------------------

[ -d "$src" ] || die "missing $src"
[ -f "$src/hexagonrpc_0.5.0.orig.tar.gz" ] || [ -f "$src/hexagonrpc.tar.gz" ] \
	|| say "note: source tarball not vendored, will download it"

if [ -z "$vendor_img" ]; then
	die "VENDOR_IMG is not set.
  vendor.img must be backed up from recovery first -- it lives inside the
  `super` partition and cannot be read from a running system. See the header
  of this script for the lpunpack recipe."
fi
[ -f "$vendor_img" ] || die "VENDOR_IMG=$vendor_img does not exist"

# --- 1. arm64 chroot -------------------------------------------------------

if [ ! -x "$chroot_dir/usr/bin/meson" ]; then
	say "building the arm64 chroot once under $chroot_dir (a few minutes)"
	mkdir -p "$(dirname "$chroot_dir")"
	mmdebstrap \
		--arch=arm64 \
		--variant=buildd \
		--components=main,universe \
		--include=gcc,g++,meson,ninja-build,pkg-config,patch,ca-certificates,\
libglib2.0-dev,libprotobuf-c-dev,libqmi-glib-dev,libqrtr-glib-dev,\
libglib2.0-0t64,libprotobuf-c1,libqmi-glib5,libqrtr-glib0,libmbim-glib4 \
		"$suite" "$chroot_dir" "$mirror"
fi

# qemu-user-static's binfmt entry does not survive a WSL restart; re-register.
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
	say "registering the aarch64 binfmt handler"
	printf '%s\n' \
' :qemu-aarch64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/bin/qemu-aarch64-static:F' \
		| tr -d ' ' > /proc/sys/fs/binfmt_misc/register
fi
chroot "$chroot_dir" /usr/bin/true || die "chroot cannot execute arm64 binaries"

# --- 2. build --------------------------------------------------------------

rm -rf "$chroot_dir/build/hexagonrpc"
mkdir -p "$chroot_dir/build"
cp -a "$src" "$chroot_dir/build/hexagonrpc"

for m in /proc /dev /sys; do
	mountpoint -q "$chroot_dir$m" 2>/dev/null || mount --bind "$m" "$chroot_dir$m"
done
trap 'for m in /proc /dev /sys; do umount "$chroot_dir$m" 2>/dev/null || true; done' EXIT

chroot "$chroot_dir" /bin/sh -ec "
	set -e
	cd /build/hexagonrpc
	# Get the source. Debian's orig tarball if it was vendored, upstream git
	# otherwise -- the patch series applies to the 0.5.0 release either way.
	if [ -f hexagonrpc_0.5.0.orig.tar.gz ]; then
		rm -rf src && mkdir src
		tar xzf hexagonrpc_0.5.0.orig.tar.gz -C src --strip-components=1
	elif [ -f hexagonrpc.tar.gz ]; then
		rm -rf src && mkdir src
		tar xzf hexagonrpc.tar.gz -C src --strip-components=1
	else
		rm -rf src
		git clone --depth 1 --branch 0.5.0 https://github.com/linux-msm/hexagonrpc src
	fi
	cd src
	for p in ../patches/*.patch; do
		echo \"  applying \$(basename \$p)\"
		patch -p1 --forward --batch -i \"\$p\" >/dev/null
	done
	grep -q sns_registry hexagonrpcd/sns_registry.c \
		|| { echo 'sns_registry interface missing after patching' >&2; exit 1; }
	meson setup build --prefix=/usr --libdir=lib/aarch64-linux-gnu \
		--buildtype=release >/dev/null
	ninja -C build -j $jobs
"

# --- 3. SSC data, straight out of vendor.img -------------------------------
#
# hexagonrpcd's hexagonfs maps these into the DSP's view:
#
#   {prefix}/sensors/config/   ->  /vendor/etc/sensors/config
#   {prefix}/sensors/registry/ ->  /mnt/vendor/persist/sensors/registry/registry
#   {prefix}/sensors/sns_reg_conf -> /vendor/etc/sensors/sns_reg_config
#   {prefix}/socinfo/          ->  /sys/devices/soc0
#   {prefix}/acdb/             ->  /vendor/etc/acdbdata
#   {prefix}/dsp/{dsp}/        ->  /vendor/dsp
#
# The registry is per-device calibration and is NOT shipped: it comes from the
# persist partition at runtime (see tb9707f-sensors below).

prefix=$out/usr/share/qcom/sm8250/Lenovo/tb9707f
rm -rf "$out" "$prefix"
mkdir -p "$out/usr/bin" "$out/usr/lib/aarch64-linux-gnu" \
	"$out/usr/lib/systemd/system" "$prefix"

install -m 0755 "$chroot_dir/build/hexagonrpc/src/build/hexagonrpcd/hexagonrpcd" \
	"$out/usr/bin/hexagonrpcd"
install -m 0644 "$chroot_dir/build/hexagonrpc/src/build/libhexagonrpc/libhexagonrpc.so.0.5" \
	"$out/usr/lib/aarch64-linux-gnu/libhexagonrpc.so.0.5"
ln -s libhexagonrpc.so.0.5 "$out/usr/lib/aarch64-linux-gnu/libhexagonrpc.so.0"

# The unit is NOT generated here on purpose. platform/systemd/system/
# hexagonrpcd-sdsp.service is the curated one: it orders the daemon after
# graphical.target, which the upstream template does not. Generating a second
# copy here would silently overwrite it.
rmdir "$out/usr/lib/systemd/system" 2>/dev/null || true

vimg=$vendor_img
vmp=$out/.vendor
mkdir -p "$vmp"
mountpoint -q "$vmp" && umount "$vmp"
mount -o loop,ro "$vimg" "$vmp" || die "cannot mount $vimg"
trap 'umount "$vmp" 2>/dev/null || true; rmdir "$vmp" 2>/dev/null || true' EXIT

[ -d "$vmp/etc/sensors/config" ] || {
	umount "$vmp"
	die "$vimg has no etc/sensors/config -- wrong image?"
}

mkdir -p "$prefix/sensors" "$prefix/acdb" "$prefix/dsp/sdsp" "$prefix/socinfo"
cp -a "$vmp/etc/sensors/config" "$prefix/sensors/config"
cp -a "$vmp/etc/sensors/sns_reg_config" "$prefix/sensors/sns_reg.conf"
[ -d "$vmp/etc/acdbdata" ] && cp -a "$vmp/etc/acdbdata/." "$prefix/acdb/"
[ -d "$vmp/dsp" ] && cp -a "$vmp/dsp/." "$prefix/dsp/sdsp/" 2>/dev/null || true

# socinfo: the DSP reads these through hexagonfs. Mainline's socinfo exposes
# hw_platform and friends under debugfs only, so write the values this board
# reports. soc_id 356 = SM8250, and the sensor JSON filters on exactly that.
printf 'MTP'  > "$prefix/socinfo/hw_platform"
printf '0'    > "$prefix/socinfo/platform_subtype"
printf '0'    > "$prefix/socinfo/platform_subtype_id"
printf '0'    > "$prefix/socinfo/platform_version"
printf '356'  > "$prefix/socinfo/soc_id"
printf '2.1'  > "$prefix/socinfo/revision"

umount "$vmp"
rmdir "$vmp" 2>/dev/null || true
trap - EXIT
for m in /proc /dev /sys; do umount "$chroot_dir$m" 2>/dev/null || true; done

n_cfg=$(find "$prefix/sensors/config" -type f | wc -l)
[ "$n_cfg" -gt 20 ] || say "warning: only $n_cfg sensor config files -- is VENDOR_IMG the right one?"

# --- 4. deb ---------------------------------------------------------------
#
# Same tree, packaged, so the daemon is owned by dpkg instead of being a
# hand-copied binary into /usr/bin (which dpkg reports as "file modified"
# and apt will happily overwrite). The unit under platform/systemd/ stays
# the curated one and is deliberately NOT shipped here.
deb_version=${DEB_VERSION:-0.5.0-1tb9707f1}
pkg=$(dirname "$out")/pkg-hexagonrpcd
rm -rf "$pkg"
mkdir -p "$pkg/DEBIAN"
cp -a "$out/usr" "$pkg/"
rm -rf "$pkg/usr/lib/systemd"
cat > "$pkg/DEBIAN/control" <<EOF
Package: hexagonrpcd
Version: $deb_version
Architecture: arm64
Maintainer: TB-9707F local build <dev@tb9707f.local>
Depends: libc6
Conflicts: hexagonrpcd (<< 0.5.0)
Replaces: hexagonrpcd (<< 0.5.0)
Provides: hexagonrpcd
Section: misc
Priority: optional
Description: FastRPC daemon for Qualcomm DSPs (TB-9707F local build)
 Upstream 0.5.0 with the TB-9707F patch series from
 platform/sources/hexagonrpc/patches, built in an arm64 chroot.
EOF
(cd "$pkg" && find usr -type f | xargs md5sum > DEBIAN/md5sums)
deb_out=$(dirname "$out")/hexagonrpcd_${deb_version}_arm64.deb
rm -f "$deb_out"
dpkg-deb --build "$pkg" "$deb_out" >/dev/null
rm -rf "$pkg"
say "packaged $(basename "$deb_out")"

say "built into $out"
say "  hexagonrpcd $(du -h "$out/usr/bin/hexagonrpcd" | cut -f1), $n_cfg sensor config files"
say "install with: sh install.sh   (or DESTDIR=... sh install.sh)"
