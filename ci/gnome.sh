#!/bin/bash
# Native ARM64 runner. Build only from the checked-out sources and Ubuntu archives.
set -euo pipefail
[[ $(uname -m) == aarch64 && $EUID == 0 && ! -e build ]]
work=$(mktemp -d /mnt/tb9707f-XXXXXXXX)
root=$work/root
export DEBIAN_FRONTEND=noninteractive DEB_OUT="$work/debs"
sh scripts/build-als.sh
sh scripts/build-qbootctl.sh
sh scripts/build-tablet.sh
build_component() {
    local name=$1 tarball=$2
    shift 2
    local src=$PWD/platform/sources/$name
    local dir=$work/${tarball%.tar.gz}
    mkdir "$dir"
    tar xf "$src/$tarball" --strip-components=1 -C "$dir"
    if [[ $tarball != libssc-* ]]; then
        for patch in "$src"/patches/*.patch; do
            patch -d "$dir" -p1 --batch --forward < "$patch"
        done
    fi
    meson setup "$dir/build" "$dir" --prefix=/usr --libdir=lib/aarch64-linux-gnu --buildtype=release "$@"
    ninja -C "$dir/build"
    if [[ $tarball == libssc-* ]]; then
        DESTDIR="$work/ssc" ninja -C "$dir/build" install
        ninja -C "$dir/build" install
        ldconfig
    elif [[ $name == hexagonrpc ]]; then
        install -Dm755 "$dir/build/hexagonrpcd/hexagonrpcd" build/hexagonrpc/usr/bin/hexagonrpcd
        install -Dm644 "$dir/build/libhexagonrpc/libhexagonrpc.so.0.5" build/hexagonrpc/usr/lib/aarch64-linux-gnu/libhexagonrpc.so.0.5
    else
        DESTDIR="$PWD/build/iio-sensor-proxy" ninja -C "$dir/build" install
    fi
}
build_component hexagonrpc hexagonrpc_0.5.0.orig.tar.gz
build_component iio-sensor-proxy libssc-0.4.4.tar.gz
build_component iio-sensor-proxy iio-sensor-proxy-3.9.tar.gz --libexecdir=libexec -Dssc-support=enabled
ssc=/usr/share/qcom/sm8250/Lenovo/tb9707f
bash ci/ssc.sh "${SSC_DIR:?missing shared sensor data}" "build/hexagonrpc$ssc"
mkdir -p "build/hexagonrpc$ssc"/{acdb,dsp/sdsp}

# Package names follow the target suite, not the runner's toolchain.
OUT="$root" MIRROR=https://ports.ubuntu.com/ubuntu-ports \
    EXTRA_SEED='systemd-sysv udev dbus sudo ca-certificates kmod e2fsprogs util-linux gnome-initial-setup linux-firmware libgl1-mesa-dri mesa-vulkan-drivers pipewire-pulse libgudev-1.0-0 libpolkit-gobject-1-0 libprotobuf-c1 libqmi-glib5 libqrtr-glib0 libmbim-glib4' \
    sh scripts/build-image.sh gnome
cp -a "$work"/ssc/usr/lib/aarch64-linux-gnu/libssc.so* "$root/usr/lib/aarch64-linux-gnu/"
(
    cd firmware
    sha256sum --strict -c sha256sums.txt
    test "$(wc -l < sha256sums.txt)" = 19
    while read -r hash path; do
        install -Dm644 "$path" "$root/usr/lib/firmware/updates/$path"
    done < sha256sums.txt
    install -Dm644 -t "$root/usr/share/doc/tb9707f-firmware" NOTICE.md MANIFEST.tsv sha256sums.txt
    (cd "$root/usr/lib/firmware/updates"; sha256sum -c "$root/usr/share/doc/tb9707f-firmware/sha256sums.txt")
)
chroot "$root" ldconfig
for bin in /usr/bin/{qbootctl,hexagonrpcd} /usr/libexec/iio-sensor-proxy /usr/libexec/tb9707f/{tb9707f-als,tb9707f-tablet}; do
    test -x "$root$bin"
    deps=$(chroot "$root" ldd "$bin")
    if grep -q 'not found' <<<"$deps"; then echo "$deps"; exit 1; fi
done
# Use the built-in sound drivers; keep the per-device calibration gate and UCM.
install -d "$root/etc/systemd/system/tb9707f-audio.service.d"
printf '[Service]\nExecStart=\nExecStart=/usr/libexec/tb9707f/tb9707f-audio-ucm\nExecStartPost=\n' > "$root/etc/systemd/system/tb9707f-audio.service.d/90-builtin.conf"
systemctl --root="$root" set-default graphical.target
for unit in tb9707f-{ids,boot-successful,audio,tablet,als} hexagonrpcd-sdsp iio-sensor-proxy; do
    systemctl --root="$root" is-enabled "$unit.service"
done
test -z "$(chroot "$root" dpkg --audit)"
chroot "$root" apt-get clean
rm -f "$root"/etc/ssh/ssh_host_* "$root/etc/machine-id" "$root/var/lib/dbus/machine-id"
touch "$root/etc/machine-id"
ln -s /etc/machine-id "$root/var/lib/dbus/machine-id"
systemctl --root="$root" disable ssh.service ssh.socket
echo '::warning::Preview image. First-run setup is unverified.'
bash ci/pack.sh "$root" TB-9707F-Ubuntu-26.04-GNOME-arm64
sed 's|  |  /usr/lib/firmware/updates/|' firmware/sha256sums.txt > dist/BOARD.sha256
sed "s|  |  $ssc/|" ci/ssc.sha256 >> dist/BOARD.sha256
