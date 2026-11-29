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
# registered for aarch64; run as root. See docs/planning/research/05 and 06
# for the exact chroot/binfmt setup and the measured package counts.
set -eu
profile=${1:-base}
here=$(cd "$(dirname "$0")/.." && pwd)
mirror=${MIRROR:-http://mirrors.cernet.edu.cn/ubuntu-ports}
suite=${SUITE:-resolute}
out=${OUT:-$here/build/rootfs-$profile}
components=main,universe,restricted
seed=$(grep -vh '^#' "$here/lists/base.seed" | tr '\n' ' ')
case $profile in
  base) ;;
  gnome) seed="$seed $(grep -vh '^#' "$here/profiles/gnome.seed" | tr '\n' ' ')" ;;
  gamescope)
    components=$components,multiverse
    seed="$seed $(grep -vh '^#' "$here/profiles/gamescope.seed" | tr '\n' ' ')" ;;
  *) echo "unknown profile: $profile (base|gnome|gamescope)" >&2; exit 1 ;;
esac
rm -rf "$out"
mmdebstrap --arch=arm64 --variant=apt --components="$components" \
  --include="$seed" "$suite" "$out" "$mirror"
# Lay the curated platform files (units, UCM, udev, ...) over the skeleton.
DESTDIR="$out" sh "$here/install.sh"
# Enable the units install.sh just placed (systemctl of the target; on a cross
# host this runs under qemu binfmt).
chroot "$out" /bin/bash -lc 'systemctl enable \
  tb9707f-ids.service tb9707f-boot-successful.service \
  hexagonrpcd-sdsp.service iio-sensor-proxy.service tb9707f-als.service \
  tb9707f-audio.service tb9707f-jack.service tb9707f-usb3-retrain.service' || \
  echo "warning: enable units after first boot"
# Drop our model-suffixed debs in and install them if the build scripts ran.
if ls "$here/build/deb"/*.deb >/dev/null 2>&1; then
  mkdir -p "$out/tmp"
  cp "$here/build/deb"/*.deb "$out/tmp/"
  chroot "$out" /bin/bash -lc 'dpkg -i /tmp/*.deb || true' || true
fi
echo "rootfs at $out"
