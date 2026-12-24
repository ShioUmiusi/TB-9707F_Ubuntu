#!/bin/bash
set -euo pipefail
runtime=$(mktemp -d /tmp/tmp.XXXXXXXXXX)
trap 'rm -rf -- "$runtime"' EXIT
case ${WAYLAND_DISPLAY:-wayland-0} in
    /*) ;;
    *) export WAYLAND_DISPLAY="${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY:-wayland-0}" ;;
esac
export XDG_RUNTIME_DIR="$runtime" XDG_CONFIG_HOME="$runtime/config" XDG_CACHE_HOME="$runtime/cache" XDG_DATA_HOME="$runtime/data"
export GTK_A11Y=none GSETTINGS_BACKEND=memory GIO_USE_PORTALS=0 TB9707F_PRIVATE_TEST=1
unset DBUS_SESSION_BUS_ADDRESS AT_SPI_BUS_ADDRESS
timeout -k 1 14 dbus-run-session -- python3 -u test-display.py ./rotation-tests
