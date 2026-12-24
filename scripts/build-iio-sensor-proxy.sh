# iio-sensor-proxy, with the SSC backend enabled.
#
# Ubuntu noble ships 3.5, which has no SSC backend: on this board the sensors
# live on the SLPI and are reached through libssc, so 3.5 sees nothing.
# 3.9 is the first release with `-Dssc-support=enabled`.
#
# Two things here are ours, not upstream's:
#
#   platform/sources/iio-sensor-proxy/patches/0001-claim-before-driver.patch
#       A client (gsd-power) that claims a sensor before this daemon has
#       opened the driver leaves a stale hash entry; the next claim then takes
#       the "sensor already active" branch and never starts polling, so the
#       sensor never comes up and the deferred D-Bus reply never returns.
#       Observed on this board as LightLevel stuck at 0.
#
#   platform/udev, platform/dbus-1, platform/systemd
#       The upstream udev rule only matches plain IIO devices; ours adds the
#       fastrpc misc nodes so the ssc-* drivers are considered at all. The
#       unit is ordered after hexagonrpcd-sdsp.service (which is itself after
#       graphical.target) so nothing here touches a DSP before the display has
#       had its first modeset.
#
# Build environment: the same arm64 chroot as build-hexagonrpc.sh, because the
# device only verifies. Host prerequisites are the same
# (qemu-user-static binfmt-support mmdebstrap).
#
#   scripts/build-iio-sensor-proxy.sh
#   sh install.sh                       # picks up build/iio-sensor-proxy
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
src=$here/platform/sources/iio-sensor-proxy
out=${OUT:-$here/build/iio-sensor-proxy}
suite=${SUITE:-noble}
mirror=${MIRROR:-http://mirrors.ustc.edu.cn/ubuntu-ports}
chroot_dir=${CHROOT:-$HOME/.cache/tb9707f/arm64root}
jobs=${JOBS:-$(nproc 2>/dev/null || echo 2)}
libssc_ref=${LIB_SSC_REF:-0.4.4}

say() { echo "build-iio-sensor-proxy: $*"; }
die() { say "$*"; exit 1; }

[ -x "$chroot_dir/usr/bin/meson" ] || die "no arm64 chroot at $chroot_dir -- run scripts/build-hexagonrpc.sh once first"
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "aarch64 binfmt handler missing -- run scripts/build-hexagonrpc.sh once first"

for m in /proc /dev /sys; do
	mountpoint -q "$chroot_dir$m" 2>/dev/null || mount --bind "$m" "$chroot_dir$m"
done
trap 'for m in /proc /dev /sys; do umount "$chroot_dir$m" 2>/dev/null || true; done' EXIT

# --- build dependencies ----------------------------------------------------
#
# libgudev/libpolkit/libmbim are what iio-sensor-proxy's meson file asks for;
# libssc itself needs glib, libqmi-glib, libqrtr-glib and protobuf-c.
say "checking build dependencies inside the chroot"
if ! chroot "$chroot_dir" pkg-config --exists gudev-1.0 polkit-gobject-1 mbim-glib qmi-glib qrtr-glib libprotobuf-c 2>/dev/null; then
	say "installing them (network, a minute)"
	cp /etc/resolv.conf "$chroot_dir/etc/resolv.conf" 2>/dev/null || true
	chroot "$chroot_dir" /bin/sh -ec '
		export DEBIAN_FRONTEND=noninteractive
		apt-get update -qq
		apt-get install -y -qq --no-install-recommends \
			gcc g++ meson ninja-build pkg-config patch ca-certificates \
			libglib2.0-dev libgudev-1.0-dev libpolkit-gobject-1-dev \
			libmbim-glib-dev libqmi-glib-dev libqrtr-glib-dev libprotobuf-c-dev
	'
fi

# --- sources ---------------------------------------------------------------

rm -rf "$chroot_dir/build/iio" "$chroot_dir/build/libssc" "$chroot_dir/build/iiosrc"
mkdir -p "$chroot_dir/build/iio" "$chroot_dir/build/libssc"
cp -a "$src/." "$chroot_dir/build/iio/"

if [ -f "$src/iio-sensor-proxy-3.9.tar.gz" ]; then
	tar xzf "$src/iio-sensor-proxy-3.9.tar.gz" -C "$chroot_dir/build/iio" --strip-components=1
else
	say "fetching iio-sensor-proxy 3.9"
	git clone --quiet --depth 1 --branch 3.9 https://github.com/hadess/iio-sensor-proxy \
		"$chroot_dir/build/iiosrc" || die "cannot fetch iio-sensor-proxy 3.9"
fi

# libssc: the SSC client library. Version pins matter -- the DSP's sensor
# process speaks the libssc 0.4.x protocol.
if [ -f "$src/libssc-$libssc_ref.tar.gz" ]; then
	tar xzf "$src/libssc-$libssc_ref.tar.gz" -C "$chroot_dir/build/libssc" --strip-components=1
else
	say "fetching libssc $libssc_ref"
	git clone --quiet --depth 1 --branch "$libssc_ref" https://github.com/linux-msm/libssc \
		"$chroot_dir/build/libssc" || die "cannot fetch libssc $libssc_ref"
fi

# --- build -----------------------------------------------------------------

chroot "$chroot_dir" /bin/sh -ec "
	set -e
	cd /build/libssc
	meson setup build --prefix=/usr --libdir=lib/aarch64-linux-gnu \
		--buildtype=release >/dev/null
	ninja -C build -j $jobs >/dev/null
	ninja -C build install >/dev/null
	ldconfig
	root=/build/iio
	[ -d /build/iiosrc ] && root=/build/iiosrc
	cd \"\$root\"
	for p in /build/iio/patches/*.patch; do
		echo \"  applying \$(basename \$p)\"
		patch -p1 --forward --batch -i \"\$p\" >/dev/null
	done
	grep -q 'if (DEVICE_FOR_TYPE(driver_type) != NULL) {' src/iio-sensor-proxy.c || { echo 'claim-before-driver patch did not apply' >&2; exit 1; }
	grep -q 'parse_mount_matrix ("-1,0,0;0,-1,0;0,0,1", &fixed)' src/drv-ssc-accel.c || { echo 'ssc-accel 180 mount matrix patch did not apply' >&2; exit 1; }
	meson setup build --prefix=/usr --libexecdir=libexec \
		-Dssc-support=enabled --buildtype=release >/dev/null
	ninja -C build -j $jobs >/dev/null
	rm -rf /tmp/iio-stage
	DESTDIR=/tmp/iio-stage ninja -C build install >/dev/null
"

# --- collect ---------------------------------------------------------------
#
# Only the daemon and the helper binary are taken from the build. The unit,
# the D-Bus policy and the udev rule are curated files under platform/ and
# install.sh puts them in place -- taking upstream's copies here would shadow
# them with ones that are not ordered after hexagonrpcd-sdsp.
rm -rf "$out"
mkdir -p "$out/usr/libexec" "$out/usr/bin"
stage=$chroot_dir/tmp/iio-stage
install -m 0755 "$stage/usr/libexec/iio-sensor-proxy" "$out/usr/libexec/iio-sensor-proxy"
[ -f "$stage/usr/bin/iio-sensor-proxy" ] && \
	install -m 0755 "$stage/usr/bin/iio-sensor-proxy" "$out/usr/bin/iio-sensor-proxy" || true
chroot "$chroot_dir" rm -rf /tmp/iio-stage

say "built into $out"
say "  $(du -h "$out/usr/libexec/iio-sensor-proxy" | cut -f1) iio-sensor-proxy"
say "install with: sh install.sh   (or DESTDIR=... sh install.sh)"

# --- deb packaging -----------------------------------------------------------
MODEL_TAG=${MODEL_TAG:-tb9707f}
sh "$here/scripts/mkdeb.sh" "iio-sensor-proxy-$MODEL_TAG" "${DEB_VERSION:-3.9-1${MODEL_TAG}2}" "$out" iio-sensor-proxy "libc6, libssc2 | libssc"
