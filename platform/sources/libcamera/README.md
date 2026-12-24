# libcamera (`v0.8.0`) for Lenovo TB-9707F

Ubuntu's stock `libcamera` package predates the SoftISP / Simple pipeline updates required by the TB-9707F SM8250 CAMSS + OV13B10/S5K4H7 camera stack. This directory tracks the local patches and tuning file applied on top of upstream `libcamera v0.8.0` (`df8e348`).

## Contents

- `patches/0001-libcamera-add-s5k4h7-sensor-helper-and-properties.patch`: Adds `CameraSensorHelperS5k4h7` (10-bit black level 64, linear gain `1/32`) and `s5k4h7` sensor properties (`unitCellSize = { 1120, 1120 }`, adapted from J606F `46296ddad575`).
- `tuning/ov13b10.yaml`: SoftISP tuning file installed to `/usr/share/libcamera/ipa/softisp/ov13b10.yaml` enabling `BlackLevel`, `Awb`, `Adjust`, `Agc`, and `Af`.

## Build & Packaging Notes

1. Check out upstream `libcamera v0.8.0` (`df8e348`) and apply `patches/*.patch`.
2. Configure with Meson for `aarch64` (`-Dpipelines=simple -Dipas=simple -Dgstreamer=enabled -Dcam=enabled -Dv4l2=true -Dlc-compliance=enabled`).
3. Install `tuning/ov13b10.yaml` into `/usr/share/libcamera/ipa/softisp/ov13b10.yaml`.
4. Package the core runtime (`libcamera.so.0.8`, `libcamera-base.so.0.8`, `ipa_softisp.so` + `.sign`, `cam`) as `libcamera-tb9707f` and the GStreamer element (`libgstlibcamera.so`, built against the same `0.8` ABI) as `gstreamer1.0-libcamera-tb9707f`.
5. Pair with `platform/udev/99-y700-camera-dma.rules` so unprivileged desktop users in the `render` group can allocate SoftISP DMA-BUF heaps (`/dev/dma_heap/system`, `/dev/dma_heap/linux,cma`), and with `platform/sources/pipewire-libcamera-spa/` for PipeWire/WirePlumber.
