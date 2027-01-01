#!/bin/sh
# build-image.sh -- assemble a TB-9707F root filesystem on Ubuntu 26.04 LTS
# (resolute, arm64) from the shared base seed plus an optional desktop profile.
# The kernel/boot image is NOT built here -- flash it from TB-9707F_Mainline.
#
#   sudo sh scripts/build-image.sh base
#   sudo sh scripts/build-image.sh gnome
#   sudo sh scripts/build-image.sh gamescope
#
# On a non-arm64 host you need mmdebstrap, qemu-user-static and binfmt_misc
# registered for aarch64 (e.g. update-binfmts --enable qemu-aarch64); run as root.
set -eu
profile=${1:-base}
here=$(cd "$(dirname "$0")/.." && pwd)
mirror=${MIRROR:-http://mirrors.cernet.edu.cn/ubuntu-ports}
suite=${SUITE:-resolute}
out=${OUT:-$here/build/rootfs-$profile}
components=main,universe,restricted
seed="$(grep -vh '^#' "$here/lists/base.seed" | tr '\n' ' ') ${EXTRA_SEED:-}"
case $profile in
  base) ;;
  gnome) seed="$seed $(grep -vh '^#' "$here/profiles/gnome.seed" | tr '\n' ' ')" ;;
  gamescope)
    components=$components,multiverse
    seed="$seed $(grep -vh '^#' "$here/profiles/gamescope.seed" | tr '\n' ' ')" ;;
  *) echo "unknown profile: $profile (base|gnome|gamescope)" >&2; exit 1 ;;
esac
if [ "$profile" = gnome ]; then
  sh "$here/scripts/build-tablet.sh"
  tablet=yes
else
  tablet=no
fi
# Keep the optional camera application out of the base and gamescope images.
set -- --include="$seed"
snapshot=$here/build/snapshot/gnome-snapshot_50.0-0ubuntu1+tb9707f1_arm64.deb
snapshot_enabled=no
if [ "$profile" = gnome ] && [ -f "$snapshot" ]; then
  snapshot_enabled=yes
  hook=/usr/share/mmdebstrap/hooks/file-mirror-automount
  [ -d "$hook" ] || { echo "missing mmdebstrap hook: $hook" >&2; exit 1; }
  [ "$(dpkg-deb -f "$snapshot" Package)" = gnome-snapshot ] &&
    [ "$(dpkg-deb -f "$snapshot" Architecture)" = arm64 ] &&
    [ "$(dpkg-deb -f "$snapshot" Version)" = 50.0-0ubuntu1+tb9707f1 ] ||
    { echo "unexpected package: $snapshot" >&2; exit 1; }
  set -- "$@" --hook-dir="$hook" --include="$snapshot"
fi
rm -rf "$out"
mmdebstrap --arch=arm64 --variant=apt --components="$components" \
  "$@" "$suite" "$out" "$mirror"
# Lay the curated platform files (units, UCM, udev, ...) over the skeleton.
INSTALL_TABLET="$tablet" DESTDIR="$out" sh "$here/install.sh"
# Enable the units install.sh just placed (systemctl of the target; on a cross
# host this runs under qemu binfmt).
chroot "$out" /bin/bash -lc 'systemctl enable \
  tb9707f-ids.service tb9707f-boot-successful.service \
  hexagonrpcd-sdsp.service iio-sensor-proxy.service tb9707f-als.service \
  tb9707f-audio.service' || \
  echo "warning: enable units after first boot"
if [ "$profile" = gnome ]; then
  chroot "$out" systemctl enable tb9707f-tablet.service
  chroot "$out" systemctl --global enable tb9707f-orientation-listener.service
fi
# Drop our model-suffixed debs in and install them if the build scripts ran.
if ls "$here/build/deb"/*.deb >/dev/null 2>&1; then
  mkdir -p "$out/tmp"
  cp "$here/build/deb"/*.deb "$out/tmp/"
  chroot "$out" /bin/bash -lc 'dpkg -i /tmp/*.deb || true' || true
fi
if [ "$snapshot_enabled" = yes ]; then
  installed=$(dpkg-query --admindir="$out/var/lib/dpkg" -W -f='${Status} ${Version}' gnome-snapshot)
  [ "$installed" = "install ok installed 50.0-0ubuntu1+tb9707f1" ] ||
    { echo "unexpected Snapshot installation: $installed" >&2; exit 1; }
fi
echo "rootfs at $out"
