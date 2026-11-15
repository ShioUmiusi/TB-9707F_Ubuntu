#!/bin/sh
# install.sh -- install the TB-9707F platform files into a root filesystem.
# No package manager is called; a mkosi config or a distribution recipe can run
# this with DESTDIR set, or copy the same files itself.
#
#   sh install.sh                        # into / (as root)
#   DESTDIR=/mnt/root sh install.sh      # into a mounted root filesystem
#   PREFIX=/usr SYSCONFDIR=/etc CC=cc    # defaults
#
# Layout follows TB323FU's userspace/platform/install.sh.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
DESTDIR=${DESTDIR:-}
PREFIX=${PREFIX:-/usr}
SYSCONFDIR=${SYSCONFDIR:-/etc}
libexec=$PREFIX/libexec/tb9707f

# Installed files name /usr/libexec/tb9707f and /etc/tb9707f; rewrite those
# when installing somewhere else.
fix() {
	[ "$PREFIX" = /usr ] && [ "$SYSCONFDIR" = /etc ] && return 0
	sed -i -e "s|/usr/libexec/tb9707f|$libexec|g" -e "s|/etc/tb9707f|$SYSCONFDIR/tb9707f|g" "$1"
}
put() { # mode src dst
	# $2 is normally relative to $here, but build products (build/qbootctl,
	# build/hexagonrpc) are passed as absolute paths. Prefixing those with
	# $here produced a doubled path and install failed on a missing file.
	case $2 in
	/*) src=$2 ;;
	*)  src=$here/$2 ;;
	esac
	install -D -m "$1" "$src" "$DESTDIR$3"
	fix "$DESTDIR$3"
}

# systemd
for u in "$here"/platform/systemd/system/*.service; do
	put 644 "platform/systemd/system/$(basename "$u")" \
		"$PREFIX/lib/systemd/system/$(basename "$u")"
done

# helpers
#
# Every file in platform/libexec/ is installed, so adding a helper needs no
# second line here and cannot be forgotten. tb9707f-audio-modules loads the
# APR/Q6 audio chain after graphical.target; its unit lives in
# platform/systemd/system and is picked up by the loop above.
for h in "$here"/platform/libexec/*; do
	put 755 "platform/libexec/$(basename "$h")" "$libexec/$(basename "$h")"
done

# modprobe.d / modules-load.d
#
# 00-y700.conf replaced a 1625-entry bring-up blacklist that blocked hidp,
# fuse, overlay, veth and friends. modules-load.d/y700.conf holds providers
# only -- leaf devices are left to udev, because a leaf probe inside
# systemd-modules-load serialises the boot and breaks the display
# (the development notes in the kernel repo).
for f in "$here"/platform/modprobe.d/*.conf; do
	[ -e "$f" ] || continue
	put 644 "platform/modprobe.d/$(basename "$f")" \
		"$SYSCONFDIR/modprobe.d/$(basename "$f")"
done
for f in "$here"/platform/modules-load.d/*.conf; do
	[ -e "$f" ] || continue
	put 644 "platform/modules-load.d/$(basename "$f")" \
		"$SYSCONFDIR/modules-load.d/$(basename "$f")"
done

# hexagonrpcd and the SSC tree. These come from build/hexagonrpc, which
# scripts/build-hexagonrpc.sh produces -- nothing device-specific is committed
# to this repo, so a checkout alone cannot install them.
#
# The tree under /usr/share/qcom holds files copied out of the builder's own
# vendor.img: the 49 sensor JSONs, sns_reg_config, the acdbdata. They are
# per-board, not per-unit, but they are not ours to redistribute.
HEX_BUILD=${HEX_BUILD:-$here/build/hexagonrpc}
if [ -f "$HEX_BUILD/usr/bin/hexagonrpcd" ]; then
	put 755 "$HEX_BUILD/usr/bin/hexagonrpcd" "$PREFIX/bin/hexagonrpcd"
	put 644 "$HEX_BUILD/usr/lib/aarch64-linux-gnu/libhexagonrpc.so.0.5" \
		"$PREFIX/lib/aarch64-linux-gnu/libhexagonrpc.so.0.5"
	ln -sfn libhexagonrpc.so.0.5 "$DESTDIR$PREFIX/lib/aarch64-linux-gnu/libhexagonrpc.so.0"

	ssc=$HEX_BUILD/usr/share/qcom/sm8250/Lenovo/tb9707f
	if [ -d "$ssc" ]; then
		# install -D cannot copy a tree; do it by hand so the modes survive.
		mkdir -p "$DESTDIR$PREFIX/share/qcom/sm8250/Lenovo/tb9707f"
		cp -a "$ssc/." "$DESTDIR$PREFIX/share/qcom/sm8250/Lenovo/tb9707f/"
	else
		echo "install.sh: warning: $ssc missing, sensor configs not installed" >&2
	fi
else
	echo "install.sh: note: $HEX_BUILD not built, skipping hexagonrpcd" >&2
	echo "install.sh:       run VENDOR_IMG=/path/to/vendor.img scripts/build-hexagonrpc.sh" >&2
fi

# qbootctl. Comes from build/qbootctl, which scripts/build-qbootctl.sh
# produces. It marks the running A/B slot boot-successful so ABL stops charging
# one of seven boot attempts per reboot and dropping the tablet into fastboot.
#
# The success bit lives in the GPT partition entry attributes, not in misc.
# Without this the device soft-bricks itself after seven reboots.
QBOOT_BUILD=${QBOOT_BUILD:-$here/build/qbootctl}
if [ -f "$QBOOT_BUILD/usr/bin/qbootctl" ]; then
	put 755 "$QBOOT_BUILD/usr/bin/qbootctl" "$PREFIX/bin/qbootctl"
else
	echo "install.sh: warning: $QBOOT_BUILD not built, qbootctl missing" >&2
	echo "install.sh:          the device will fall into fastboot after 7 boots" >&2
	echo "install.sh:          run scripts/build-qbootctl.sh" >&2
fi


# Sensor helper.
put 755 platform/libexec/tb9707f-sensors "$libexec/tb9707f-sensors"

# State directory for the sensor registry. The DSP writes its calibration
# here; tb9707f-sensors seeds it from persist on first boot.
install -d -m 755 "$DESTDIR/var/lib/hexagonrpcd"

cat <<EOF
Installed the TB-9707F platform files under ${DESTDIR:-/}.

Enable the services (in the target system):
  systemctl enable tb9707f-ids.service
  systemctl enable tb9707f-boot-successful.service
  systemctl enable hexagonrpcd-sdsp.service
  systemctl enable tb9707f-audio.service

hexagonrpcd-sdsp is ordered after graphical.target on purpose: a DSP round trip inside the early synchronous boot costs the panel its first modeset.
See the development notes.
EOF
