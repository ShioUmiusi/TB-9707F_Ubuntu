# TB-9707F Ubuntu Platform

[中文](README.md) | [English](README.en.md)

Userspace platform files and Ubuntu 26.04 LTS (`resolute`, `arm64`) root filesystem build scripts for the **Lenovo Legion Y700 (2022, model `TB-9707F`, Qualcomm SM8250-AC)**.

> [!WARNING]
> **Back up the entire original `persist` partition before flashing.** This project relies on the calibration data unique to your device. Keep the backup off the device. Never erase this partition or overwrite it with a backup from another device.

> [!WARNING]
> **Status: work in progress.** Companion mainline kernel: [TB-9707F_Mainline](https://github.com/ShioUmiusi/TB-9707F_Mainline). This repository contains userspace integration files and rootfs build scripts only — no kernel images or proprietary vendor firmware are redistributed.

## Repository Layout

| Path | Installed To | Purpose |
|---|---|---|
| `install.sh` | — | Platform file installer (`DESTDIR` / `PREFIX` / `SYSCONFDIR`, does not invoke a package manager) |
| `platform/libexec/tb9707f-*` | `/usr/libexec/tb9707f/` | Audio, headphone jack switching, persistent ID, and sensor helper scripts |
| `platform/systemd/system/` | `/usr/lib/systemd/system/` | systemd service units |
| `platform/alsa-ucm2/` | `/usr/share/alsa/ucm2/` | ALSA UCM2 profiles for WCD9385 (3.5 mm / dual-mic) and 2× CS35L45 speakers |
| `platform/etc/pipewire/pipewire.conf.d/` | `/etc/pipewire/pipewire.conf.d/` | PipeWire allowed sample rates (`44.1 / 48 / 88.2 / 96 kHz`) |
| `platform/etc/wireplumber/wireplumber.conf.d/` | `/etc/wireplumber/wireplumber.conf.d/` | WirePlumber 0.5 SPA-JSON format rules (`S24LE` playback, `S16LE` capture) |
| `platform/etc/chromium.d/tb9707f-video` | `/etc/chromium.d/tb9707f-video` | Chromium Wayland and `qcom-iris` V4L2 hardware decode flags |
| `platform/udev/`, `platform/dbus-1/` | `/usr/lib/udev/rules.d/`, `/usr/share/dbus-1/system.d/` | `fastrpc` / `iio-sensor-proxy` device node rules and D-Bus policy |
| `platform/dconf/`, `platform/gnome-extensions/` | `/etc/dconf/`, `/usr/share/gnome-shell/extensions/` | Ambient backlight policy and GNOME brightness slider sync extension |
| `platform/modprobe.d/`, `platform/modules-load.d/` | `/etc/` | Base provider module configuration |
| `platform/journald/`, `platform/logrotate/` | `/etc/` | Persistent log size caps |
| `platform/src/tb9707f-als.c` | built via `scripts/build-als.sh` | Ambient light automatic brightness daemon |
| `platform/sources/` | — | Upstream sources and local patches for `hexagonrpc`, `iio-sensor-proxy`, `libssc` |
| `lists/`, `profiles/` | — | Ubuntu 26.04 package seeds (`base` / `gnome` / `gamescope`) |
| `scripts/build-image.sh`, `scripts/mkdeb.sh` | — | `mmdebstrap` rootfs builder and `-tb9707f` `.deb` packaging script |

## Platform Files vs. Locally Built Components

`install.sh` installs the static configuration files, helpers, and systemd units directly. The following four components require local compilation or extraction from your own stock `vendor.img` into `build/` beforehand (no prebuilt binaries or proprietary files are committed to this repository):

| Component | Build Script | Source / Purpose |
|---|---|---|
| `qbootctl` | `scripts/build-qbootctl.sh` | Marks the active A/B slot boot-successful so ABL does not exhaust retry slots and fall back to fastboot |
| `hexagonrpcd` + sensor config tree | `VENDOR_IMG=<vendor.img> scripts/build-hexagonrpc.sh` | Builds `hexagonrpcd` and extracts sensor and ACDB files from your stock `vendor.img` |
| `iio-sensor-proxy` (SSC backend) | `scripts/build-iio-sensor-proxy.sh` | Built with the `claim-before-driver` patch to expose SLPI sensors via `libssc` |
| `tb9707f-als` | `scripts/build-als.sh` | C daemon for ambient light automatic brightness |

To prevent distro upgrades from overwriting locally built binaries, package them as `<name>-tb9707f` `.deb` archives under `build/deb/` via `scripts/mkdeb.sh NAME VERSION SRCDIR [STOCK] [DEPENDS]`.

## Install & Enable

```sh
sh install.sh                      # install into /
DESTDIR=/mnt/root sh install.sh    # install into a mounted target rootfs
```

Enable the service units in the target system:

```sh
systemctl enable tb9707f-ids.service tb9707f-boot-successful.service
systemctl enable tb9707f-fastrpc.service hexagonrpcd-sdsp.service iio-sensor-proxy.service
systemctl enable tb9707f-als.service tb9707f-audio.service
```

## Building the Ubuntu 26.04 Root Filesystem

```sh
sudo sh scripts/build-image.sh base       # minimal base (lists/base.seed)
sudo sh scripts/build-image.sh gnome      # GNOME desktop (+ profiles/gnome.seed)
sudo sh scripts/build-image.sh gamescope  # gamescope overlay (+ profiles/gamescope.seed, needs multiverse)
```

The script invokes `mmdebstrap` for `resolute (arm64)`, runs `install.sh`, enables the units above, and installs any `.deb` packages present in `build/deb/`.

**Camera preview orientation** was verified in all four positions with both built-in cameras on the TB-9707F. Follow the [build and rollback guide](platform/sources/snapshot/README.md) to prepare the package with `bash scripts/build-snapshot.sh`. Only the `gnome` profile uses the optional package in `build/snapshot/` and checks the installed version. Camera drivers and the libcamera stack are separate prerequisites.

## Systemd Units & Constraints

| Unit | Ordering | Purpose |
|---|---|---|
| `tb9707f-ids.service` | After local filesystems | Generate speaker calibration from this tablet’s `persist` and prepare Bluetooth and Wi-Fi addresses |
| `tb9707f-boot-successful.service` | `multi-user.target` | Marks the active A/B slot boot-successful via `qbootctl` |
| `tb9707f-fastrpc.service` | After `graphical.target` | Loads `fastrpc` and prepares `/dev/fastrpc-sdsp` |
| `hexagonrpcd-sdsp.service` | After `graphical.target` | SLPI FastRPC daemon |
| `iio-sensor-proxy.service` | After `hexagonrpcd-sdsp` | Exposes SSC sensors over D-Bus |
| `tb9707f-als.service` | After `iio-sensor-proxy` | Ambient light automatic brightness |
| `tb9707f-audio.service` | After `graphical.target` | Check calibration readiness before loading audio modules and applying ALSA UCM2 routing |

### Device calibration and network addresses

On upgrade, rerun `sh install.sh`, then run `systemctl daemon-reload` and `systemctl reenable tb9707f-ids.service` on the target.

- **Speakers**: At each boot, `tb9707f-ids` mounts `persist` read-only and builds the Y7C1 file from both speakers’ `cal_r` and `ambient` values. The installer links the firmware name to `/run/tb9707f-factory/tb9707f-speakers.bin` and preserves existing files. Missing or invalid calibration stops the audio service before module loading. Check for `/run/tb9707f-factory/speakers-ready` before applying UCM manually.
- **Network addresses**: User overrides take precedence over factory addresses, with `machine-id` as the fallback. Only the Bluetooth service calls `tb9707f-ids --bluetooth` with the controller present. Speaker calibration depends on neither Bluetooth nor `machine-id`.

### Speaker orientation and sample rates

The two CS35L45 speakers default to the 0° profile after UCM initialization. The command requires Python 3, `alsa-utils`, and access to the onboard ALSA controls. Run `tb9707f-orientation status` to inspect both CH_BAL values. For landscape with the USB port on the left, run `tb9707f-orientation 270`. Angles follow Android display rotation, with 0° in portrait and the front camera at the top. The two profiles cover 0°/90° and 180°/270°. GNOME images enable the user service `tb9707f-orientation-listener.service` to follow internal display rotation. Other desktops and gaming sessions can call the command when orientation changes.

Use 24-bit / 48 kHz for protected speaker playback. The stock tuning targets 48 kHz. Native 96 kHz speaker playback can time out on DSP PAUSE. The 96 kHz direct-path test bypassed speaker protection. The default configuration keeps protection enabled.

For full userspace architecture, audio/sensor/camera ownership, and bring-up notes, see [docs/bringup.md](docs/bringup.md).

### Known Conflicts & Notes

- **Distro `hexagonrpcd.service`**: The stock Debian/Ubuntu unit lacks device-specific arguments and exits with an error on this board; `install.sh` masks it to `/dev/null` in favor of `hexagonrpcd-sdsp.service`.
- **Ordered after `graphical.target`**: `fastrpc` / `hexagonrpcd-sdsp` and audio setup are deliberately deferred until display bring-up finishes so early synchronous probes do not stall the first modeset.
- **Audio routing & format constraints**: 3.5 mm headphone and dual-speaker switching is handled natively by dual-PCM UCM2 (`HiFi.conf`) and WirePlumber via the `Headphone Jack` control; `alsa-restore.service.d/10-ucm.conf` and `90-alsa-restore.rules` skip the on-board `TB9707F` card so `alsactl` does not clobber UCM state while preserving external cards. SM8250 ADSP rejects 32 valid-bit streams; `51-y700-format.conf` pins playback to `S24LE` and dual-mic capture to `S16LE`, while `99-y700-rates.conf` enables `44.1 / 48 / 88.2 / 96 kHz` switching (verified on Ubuntu 26.04 with `pipewire 1.6.2`, `wireplumber 0.5.13`, `alsa-ucm-conf 1.2.15`).
- **GNOME ambient brightness conflict**: `platform/dconf/` disables GNOME's built-in ambient brightness control by default so it does not fight `tb9707f-als`.

## Upstream Components

| Component | Source | Pinned Revision |
|---|---|---|
| Layout & installer pattern | [tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) | — |
| `hexagonrpcd` | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | `0.5.0` |
| `hexagonrpc` patch | `MaSieS4Fun/SteamOS-ARM-SM8550` | `3548c401e6d2193a8a9ba7ef08add7074ea53f9e` |
| `qbootctl` | [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) | `39a6e6daaf029fb0a083777679a15ea2c18f72de` |
| `iio-sensor-proxy` / `libssc` | Upstream + local patches (`!418` `6f2b37f621`, early-claim fix, 180° mount matrix) | `3.9` (see `platform/sources/`) |
| `libcamera` | [libcamera](https://git.libcamera.org/libcamera/libcamera.git) + S5K4H7 patch & SoftISP tuning (`platform/sources/libcamera/`) | `v0.8.0` (`df8e348`) |
| `libspa-0.2-libcamera` | PipeWire `spa/plugins/libcamera` (`libcamera 0.8` ABI rebuild + 6 streaming/color/buffer patches, see `platform/sources/pipewire-libcamera-spa/`) | `1.6.2` |
| `snapshot` (GNOME Snapshot) | Upstream + local preview orientation patch (`scripts/build-snapshot.sh`) | `50.0` (`79cc14698813`) |

## Disclaimer

- Unofficial community port; not affiliated with or endorsed by Lenovo or Qualcomm.
- Modifying or flashing system partitions may void the warranty and can cause boot failure or data loss; provided as is at your own risk.
- Follow [TB-9707F_Firmware](https://github.com/ShioUmiusi/TB-9707F_Firmware) to package all 18 common firmware files in a single gzip initramfs for the boot image. Keep per-device calibration out of shared images.

## License

Project scripts and code are licensed under GPL-2.0-or-later; bundled upstream sources remain under their original licenses. See [LICENSE.md](LICENSE.md).
