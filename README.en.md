# TB-9707F Ubuntu

[中文](README.md) | [English](README.en.md)

Userspace platform files for Ubuntu 26.04 LTS (resolute) on the Lenovo Legion Y700 (TB-9707F).
Kernel: [TB-9707F_Mainline](https://github.com/ShioUmiusi/TB-9707F_Mainline).

## Contents

| Path | Installed to | Purpose |
|---|---|---|
| `install.sh` | — | installer, honours `DESTDIR` / `PREFIX` / `SYSCONFDIR` |
| `platform/libexec/tb9707f-*` | `/usr/libexec/tb9707f/` | service helpers |
| `platform/systemd/system/` | `/usr/lib/systemd/system/` | units |
| `platform/alsa-ucm2/` | `/usr/share/alsa/ucm2/` | UCM for WCD9385 + 2x CS35L45 |
| `platform/wireplumber/` | `/etc/wireplumber/` | PipeWire rules |
| `platform/udev/` | `/usr/lib/udev/rules.d/` | iio-sensor-proxy and fastrpc nodes |
| `platform/dbus-1/` | `/usr/share/dbus-1/system.d/` | SensorProxy policy |
| `platform/dconf/`, `platform/gnome-extensions/` | `/etc/dconf/`, `/usr/share/gnome-shell/extensions/` | ambient brightness, slider sync |
| `platform/modprobe.d/`, `platform/modules-load.d/` | `/etc/` | provider modules only |
| `platform/journald/`, `platform/logrotate/` | `/etc/` | log size limits |
| `platform/src/tb9707f-als.c` | built by `scripts/build-als.sh` | ambient brightness daemon |
| `platform/sources/` | — | hexagonrpc, iio-sensor-proxy, libssc sources and patches |
| `lists/`, `profiles/` | — | 26.04 base/desktop/gamescope package seeds |
| `scripts/build-image.sh` | — | assemble the 26.04 image with mmdebstrap |
| `scripts/mkdeb.sh` | — | wrap a build tree into a `-tb9707f` .deb |

## Install

```sh
sh install.sh                      # into /
DESTDIR=/mnt/root sh install.sh    # into a mounted rootfs
```

Enable after install:

```sh
systemctl enable tb9707f-ids.service tb9707f-boot-successful.service
systemctl enable hexagonrpcd-sdsp.service iio-sensor-proxy.service
systemctl enable tb9707f-als.service tb9707f-audio.service tb9707f-jack.service
systemctl enable tb9707f-usb3-retrain.service
```

`install.sh` does not call a package manager.

## Building the 26.04 LTS image

Base is Ubuntu 26.04 LTS (resolute, arm64); package sets are layered for mmdebstrap:

```
lists/base.seed          # shared base (DE-agnostic; apt + systemd-timesyncd)
profiles/gnome.seed      # GNOME overlay
profiles/gamescope.seed  # gamescope overlay (needs multiverse)
```

```sh
sudo sh scripts/build-image.sh base        # base only
sudo sh scripts/build-image.sh gnome       # base + GNOME
sudo sh scripts/build-image.sh gamescope   # base + gamescope
```

The script runs `install.sh` in the image, enables the units and installs `build/deb/*.deb`. Measured closure is roughly 332 / 621 / 156 packages for base / gnome / gamescope. resolute gotchas: minbase has no `apt`; `chrony` Conflicts `systemd-timesyncd` (base uses the latter); gamescope is in multiverse.

## Packaging our debs

`hexagonrpcd`, `qbootctl`, `iio-sensor-proxy`, `tb9707f-als` are built by `scripts/build-*.sh` and wrapped by `scripts/mkdeb.sh` under a **model-suffixed** name (`<name>-tb9707f`) with `Conflicts/Replaces/Provides` against the distro package, so a distro upgrade never overwrites our binary. Output: `build/deb/`. Afterwards `apt-mark hold <name>-tb9707f`.

## Runtime packages

```
alsa-ucm-conf >= 1.2.10      pipewire 1.0.5      wireplumber 0.4.17
libspa-0.2-bluetooth         iio-sensor-proxy (built here)   gnome-shell (extension host)
```

## Audio

```
q6asm -> ADSP ASM -> MultiMedia1 -> +-- RX_CODEC_DMA_RX_0 -> SoundWire -> WCD9385 -> 3.5 mm
                                    +-- PRIMARY_MI2S_RX   -> 2x CS35L45  -> speakers
```

- One backend at a time; `tb9707f-jack.service` owns both FE routes, UCM leaves them alone.
- Jack state has no sysfs node; read `EV_SW` from evdev.
- UCM order: no jack `verb -> Mic -> Speaker`; jack `verb -> Mic -> Speaker -> disdev Speaker -> Headphone`.

## Sensors

`fastrpc -> /dev/fastrpc-sdsp -> hexagonrpcd -> QRTR 400 -> libssc -> iio-sensor-proxy`.

Firmware data (`kona_*.json`, `sns_reg_config`, `acdbdata`) is read from a `vendor.img` supplied by the builder (`VENDOR_IMG`); not redistributed here.
`vendor` sits inside the `super` partition; back it up from recovery first.

## Services

| Unit | Order | Note |
|---|---|---|
| `tb9707f-ids.service` | early | stable machine IDs from `machine-id` + `persist` |
| `hexagonrpcd-sdsp.service` | after `graphical.target` | DSP round trip must not block the first modeset |
| `iio-sensor-proxy.service` | after `hexagonrpcd-sdsp` | SSC backend |
| `tb9707f-audio.service` | after `graphical.target` | module load + UCM setup |
| `tb9707f-jack.service` | after audio | jack routing |
| `tb9707f-usb3-retrain.service` | boot | USB3 retrain workaround |
| `tb9707f-logrotate.timer` | boot | log rotation |

Leaf devices are not listed in `modules-load.d`; udev binds them by modalias.

## Upstream sources

| Component | Source | Pin |
|---|---|---|
| layout (`install.sh`, `platform/`) | `tb323fu-linux` | — |
| hexagonrpcd | [linux-msm/hexagonrpc](https://github.com/linux-msm/hexagonrpc) | 0.5.0 |
| hexagonrpc patches | `MaSieS4Fun/SteamOS-ARM-SM8550` | `3548c401e6d2193a8a9ba7ef08add7074ea53f9e` |
| qbootctl | [linux-msm/qbootctl](https://github.com/linux-msm/qbootctl) | `39a6e6daaf029fb0a083777679a15ea2c18f72de` |
| iio-sensor-proxy / libssc | upstream tarballs + local patches | see `platform/sources/` |

## Disclaimer

- Unofficial project. Not affiliated with or endorsed by Lenovo or Qualcomm.
- Modifying system partitions voids the warranty and can leave the device unbootable or lose data.
- Provided as is, without warranty of any kind. Use at your own risk.
- This repository contains no device firmware; back up and extract `vendor.img` from your own device.
- Prerequisite: an unlocked bootloader (unlocking wipes the device, may void the warranty, and needs an unlock file requested from the vendor's service). Do not flash a locked device.

## Acknowledgements

- Cirrus Logic CS35L45 driver maintainers
- `linux-msm` (qbootctl, hexagonrpc)
- The iio-sensor-proxy and libssc authors
- [tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux): layout and installer structure

## License

Project code GPL-2.0-or-later; bundled upstream components keep their own licences. See `LICENSE.md`.
