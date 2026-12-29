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

# The GNOME image builds this helper before staging the platform.
tablet=${INSTALL_TABLET:-auto}
if [ "$tablet" = yes ] || { [ "$tablet" = auto ] && [ -f "$here/build/tb9707f-tablet" ]; }; then
	install -Dm755 "$here/build/tb9707f-tablet" "$DESTDIR$libexec/tb9707f-tablet"
fi

# systemd
for u in "$here"/platform/systemd/system/*.service; do
	if [ "${u##*/}" = tb9707f-tablet.service ] && [ ! -x "$DESTDIR$libexec/tb9707f-tablet" ]; then
		continue
	fi
	put 644 "platform/systemd/system/$(basename "$u")" \
		"$PREFIX/lib/systemd/system/$(basename "$u")"
done
for d in "$here"/platform/systemd/system/*.service.d; do
	[ -d "$d" ] || continue
	dname=$(basename "$d")
	for f in "$d"/*.conf; do
		[ -e "$f" ] || continue
		put 644 "platform/systemd/system/$dname/$(basename "$f")" \
			"$PREFIX/lib/systemd/system/$dname/$(basename "$f")"
	done
done

# udev and D-Bus policy
#
# 60-iio-sensor-proxy.rules is upstream's rule with the fastrpc misc nodes
# added: without those two lines the ssc-* drivers are never considered and
# the daemon starts with an empty sensor list.
for f in "$here"/platform/udev/*.rules; do
	[ -e "$f" ] || continue
	put 644 "platform/udev/$(basename "$f")" "$PREFIX/lib/udev/rules.d/$(basename "$f")"
done
for f in "$here"/platform/dbus-1/system.d/*.conf; do
	[ -e "$f" ] || continue
	put 644 "platform/dbus-1/system.d/$(basename "$f")" \
		"$PREFIX/share/dbus-1/system.d/$(basename "$f")"
done
# GNOME Shell extension: mutter 50 changes the backlight when SetBacklight() is
# called but never tells the shell, so the Quick Settings slider stays stale.
# This extension listens to DisplayConfig.Backlight and re-syncs the slider.
for d in "$here"/platform/gnome-extensions/*/; do
	[ -d "$d" ] || continue
	name=$(basename "$d")
	for f in "$d"*; do
		put 644 "platform/gnome-extensions/$name/$(basename "$f")" \
			"$PREFIX/share/gnome-shell/extensions/$name/$(basename "$f")"
	done
done
# helpers
#
# Every file in platform/libexec/ is installed, so adding a helper needs no
# second line here and cannot be forgotten. tb9707f-audio-modules loads the
# APR/Q6 audio chain after graphical.target; its unit lives in
# platform/systemd/system and is picked up by the loop above.
for h in "$here"/platform/libexec/*; do
	[ -f "$h" ] || continue
	put 755 "platform/libexec/$(basename "$h")" "$libexec/$(basename "$h")"
done

# Only GNOME images enable the Mutter display listener.
put 644 platform/systemd/user/tb9707f-orientation-listener.service \
    "$PREFIX/lib/systemd/user/tb9707f-orientation-listener.service"

# Expose the same speaker control to desktop and gamescope sessions.
install -d -m 755 "$DESTDIR$PREFIX/bin"
ln -sfn ../libexec/tb9707f/tb9707f-orientation "$DESTDIR$PREFIX/bin/tb9707f-orientation"

# tb9707f-als is C (platform/src), not a script: the interpreter must not be
# part of the platform. Build it with scripts/build-als.sh first; the binary
# has to match the target architecture, so it is not checked in.
if [ -x "$here/build/tb9707f-als" ]; then
	put 755 "$here/build/tb9707f-als" "$libexec/tb9707f-als"
else
	echo "install.sh: build/tb9707f-als missing -- run scripts/build-als.sh" >&2
fi

# dconf: turn GNOME's own ambient handler off, or it and tb9707f-als both drive
# the backlight. The system default only takes effect where the user has not
# set the key themselves.
for f in "$here"/platform/dconf/profile/* "$here"/platform/dconf/db/local.d/*; do
	[ -f "$f" ] || continue
	rel=${f#"$here"/platform/dconf/}
	put 644 "platform/dconf/$rel" "/etc/dconf/$rel"
done
command -v dconf >/dev/null 2>&1 && dconf update || true

# modprobe.d / modules-load.d
#
# modprobe.d holds y700-touch.conf; modules-load.d/y700.conf holds providers
# only -- leaf devices are left to udev, because a leaf probe inside
# systemd-modules-load serialises the boot and breaks the display.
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

# iio-sensor-proxy 3.9 with the SSC backend. Comes from build/iio-sensor-proxy,
# which scripts/build-iio-sensor-proxy.sh produces.
#
# The daemon needs the claim-before-driver patch: without it a client that
# claims a sensor before the driver is open leaves a stale entry, the next
# claim takes the "already active" branch and the sensor never starts
# sensors never start. noble's 3.5 has no SSC backend at all.
IIO_BUILD=${IIO_BUILD:-$here/build/iio-sensor-proxy}
if [ -f "$IIO_BUILD/usr/libexec/iio-sensor-proxy" ]; then
	put 755 "$IIO_BUILD/usr/libexec/iio-sensor-proxy" "$PREFIX/libexec/iio-sensor-proxy"
	if [ -f "$IIO_BUILD/usr/bin/iio-sensor-proxy" ]; then
		put 755 "$IIO_BUILD/usr/bin/iio-sensor-proxy" "$PREFIX/bin/iio-sensor-proxy"
	fi
else
	echo "install.sh: warning: $IIO_BUILD not built, iio-sensor-proxy missing" >&2
	echo "install.sh:          sensors stay invisible to GNOME/gsd-power" >&2
	echo "install.sh:          run scripts/build-iio-sensor-proxy.sh" >&2
fi

# ALSA use case configuration for the on-board microphones.
#
# ucm2 looks up conf.d/<CardDriver>/<CardLongName>.conf first and falls back to
# conf.d/<CardDriver>/<CardDriver>.conf. This ships only the driver-name form
# on purpose: the long name is the DTS model string, so keying on it would make
# a device rename silently disable the whole configuration.
#
# tb9707f-audio-ucm is what applies the verb; the files below are the
# description. See platform/alsa-ucm2/Lenovo/tb9707f/HiFi.conf. It runs as
# ExecStartPost of tb9707f-audio.service -- a separate unit forms an ordering
# cycle here, see the comment in that unit.
# ALSA default device.  Without this file "default" is undefined and every
# application that asks for it fails with "Host is down" -- VLC reports it as
# an ALSA error, so it looks like a driver fault.  It points at PipeWire on
# purpose; hw: tests must name the device explicitly.  See the file itself.
put 644 platform/asound.conf "$SYSCONFDIR/asound.conf"

# Log size caps.  The journal is persistent on an 8.4 GB rootfs, and a
# driver log storm once filled the disk (kern.log reached 952 MB).
put 644 platform/journald/99-tb9707f-size.conf \
	"$PREFIX/lib/systemd/journald.conf.d/99-tb9707f-size.conf"
# Ubuntu's stock rsyslog rotation has no size cap; a driver log storm
# filled the disk once (kern.log reached 952 MB).  This is the distro
# file with "maxsize 50M" added, and it must not be duplicated by a
# second file listing the same paths (logrotate then refuses to run).
put 644 platform/logrotate/rsyslog "$SYSCONFDIR/logrotate.d/rsyslog"

# PipeWire & WirePlumber 0.5 (SPA-JSON) audio rules:
# - Allow 44.1 / 48 / 88.2 / 96 kHz sample rates in PipeWire.
# - Pin playback to S24LE (ADSP rejects 32 valid-bit streams) and capture to
#   S16LE (matching WCD9385 TX PDM capture).
for f in "$here"/platform/etc/pipewire/pipewire.conf.d/*.conf; do
	[ -e "$f" ] || continue
	put 644 "platform/etc/pipewire/pipewire.conf.d/$(basename "$f")" \
		"$SYSCONFDIR/pipewire/pipewire.conf.d/$(basename "$f")"
done
for f in "$here"/platform/etc/wireplumber/wireplumber.conf.d/*.conf; do
	[ -e "$f" ] || continue
	put 644 "platform/etc/wireplumber/wireplumber.conf.d/$(basename "$f")" \
		"$SYSCONFDIR/wireplumber/wireplumber.conf.d/$(basename "$f")"
done

# Chromium Wayland + SM8250 qcom-iris V4L2 hardware video decode flags.
# Chromium itself is installed during/after OOBE; dropping this file under
# /etc/chromium.d/ makes it take effect automatically once Chromium is present.
put 644 platform/etc/chromium.d/tb9707f-video \
	"$SYSCONFDIR/chromium.d/tb9707f-video"

# Only a link travels in the image. Device-specific data lives in /run.
caldir=$DESTDIR$PREFIX/lib/firmware/cirrus
calfile=$caldir/tb9707f-speakers.bin
install -d -m 755 "$caldir"
if [ ! -L "$calfile" ] && [ ! -e "$calfile" ]; then
	ln -s /run/tb9707f-factory/tb9707f-speakers.bin "$calfile"
elif [ "$(readlink "$calfile" || :)" != /run/tb9707f-factory/tb9707f-speakers.bin ]; then
	echo "Existing calibration file left untouched: $calfile" >&2
fi

UCM2=$DESTDIR$PREFIX/share/alsa/ucm2
install -d -m 755 "$UCM2/Lenovo/tb9707f" "$UCM2/conf.d/sm8250"
put 644 platform/alsa-ucm2/Lenovo/tb9707f/HiFi.conf \
	"$PREFIX/share/alsa/ucm2/Lenovo/tb9707f/HiFi.conf"
put 644 platform/alsa-ucm2/conf.d/sm8250/sm8250.conf \
	"$PREFIX/share/alsa/ucm2/conf.d/sm8250/sm8250.conf"

# Skip alsactl restore on the TB-9707F card (UCM2 owns its mixer state) while
# preserving restore for external USB/HDMI cards.
for base_rule in "$DESTDIR$PREFIX/lib/udev/rules.d/90-alsa-restore.rules" "$DESTDIR/lib/udev/rules.d/90-alsa-restore.rules"; do
	if [ -f "$base_rule" ]; then
		install -d -m 755 "$DESTDIR$SYSCONFDIR/udev/rules.d"
		sh "$here/platform/libexec/render-restore-rule" "$base_rule" > "$DESTDIR$SYSCONFDIR/udev/rules.d/90-alsa-restore.rules"
		chmod 644 "$DESTDIR$SYSCONFDIR/udev/rules.d/90-alsa-restore.rules"
		break
	fi
done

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
# The Debian hexagonrpcd package ships a unit that exits 4/NOPERMISSION on
# this board; hexagonrpcd-sdsp.service is the one that works.  Mask it so
# boot stays clean.
install -d -m 755 "$DESTDIR/etc/systemd/system"
ln -sf /dev/null "$DESTDIR/etc/systemd/system/hexagonrpcd.service"


cat <<EOF
Installed the TB-9707F platform files under ${DESTDIR:-/}.

Enable the services (in the target system):
  systemctl enable tb9707f-ids.service
  systemctl enable tb9707f-boot-successful.service
  systemctl enable tb9707f-fastrpc.service hexagonrpcd-sdsp.service
  # Ambient light for the desktop; ordered after hexagonrpcd-sdsp because it
  # reaches the sensors through it. Needs the fastrpc node, not a scan.
  systemctl enable iio-sensor-proxy.service
  # Ambient brightness with the perceptual curve. Turn GNOME's own handler off
  # first, or the two fight: gsettings set
  # org.gnome.settings-daemon.plugins.power ambient-enabled false
  systemctl enable tb9707f-als.service
  systemctl enable tb9707f-audio.service

hexagonrpcd-sdsp is ordered after graphical.target on purpose: a DSP round trip inside the early synchronous boot costs the panel its first modeset.
EOF
