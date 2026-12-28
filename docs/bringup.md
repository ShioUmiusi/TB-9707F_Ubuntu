# Lenovo TB-9707F Userspace Bring-Up & Architecture Notes

Architectural ownership, runtime constraints, and root causes behind the userspace components in `rootfs-ubuntu/` (Ubuntu 26.04 LTS, GNOME 50 / Mutter 50.1, PipeWire 1.6.2, WirePlumber 0.5.13, ALSA UCM2 1.2.15).

## 1. Audio Stack Ownership (UCM2 / WirePlumber / `alsa-restore`)

- **Before UCM**: The installer links the calibration firmware name to `/run/tb9707f-factory/tb9707f-speakers.bin`. The default `tb9707f-ids` phase reads both speakers from persist even when both network addresses are pinned. Only the Bluetooth drop-in waits for hci0. The audio unit checks `/run/tb9707f-factory/speakers-ready` before module loading. If absent, inspect the ids journal and the firmware link. A successful ids unit alone does not establish calibration readiness.
- **After switching root**: Verify that the boot environment keeps the two Protection firmware pairs accessible under `/lib/firmware/cirrus/` when the audio service starts. The per-device calibration link supplies only the Y7C1 file.
- **Dual-PCM UCM2 (`platform/alsa-ucm2/Lenovo/tb9707f/HiFi.conf`)**:
  - `Headphone` uses `MultiMedia1` (`hw:TB9707F,0` → `RX_CODEC_DMA_RX_0` → WCD9385) with `JackControl "Headphone Jack"` and explicit `HPHL/HPHR Switch` + `HPHL/HPHR_RDAC Switch` sequencing.
  - `Speaker` uses `MultiMedia3` (`hw:TB9707F,2` → `PRI_MI2S_RX` → dual CS35L45 Halo DSP) with `SPK1/2 DSP1 Enable Switch` and `SPK1/2 AMP Enable Switch`.
  - `SectionVerb.EnableSequence` must keep `PRI_MI2S_RX Audio Mixer MultiMedia3` enabled (`1`), otherwise PipeWire's ACP probe of `hw:TB9707F,2` fails with `-EINVAL` and rejects the entire `HiFi` profile.
  - `Mic` uses `MultiMedia2` (`hw:TB9707F,1` → `TX_CODEC_DMA_TX_3`).
- **No Legacy Jack Daemon**: The old `tb9707f-jack.service` script assumed single-PCM shared routing and conflicted with dual-PCM UCM2; it has been removed so WirePlumber natively switches default sinks on physical 3.5 mm jack hotplug.
- **Preventing `alsactl restore` Clobbering**:
  - `platform/systemd/system/alsa-restore.service.d/10-ucm.conf` + `platform/libexec/alsa-other-cards` and `render-restore-rule` (generating `/etc/udev/rules.d/90-alsa-restore.rules`) skip `alsactl restore` for the on-board `TB9707F` card so UCM2 owns its mixer state, while keeping restore intact for external USB/HDMI audio devices.
- **ADSP Format & Rate Constraints**:
  - `51-y700-format.conf` pins playback to `S24LE` (SM8250 ADSP rejects 32 valid-bit streams) and dual-mic capture to `S16LE` at 48 kHz.
  - `99-y700-rates.conf` enables `44.1 / 48 / 88.2 / 96 kHz` switching across the audio graph. Use 48 kHz for protected speakers. Native 96 kHz speaker playback can time out on PAUSE with the shipped DSP tuning. A temporary direct route worked at 96 kHz with speaker protection bypassed. The default route keeps protection enabled.
  - GNOME images enable the user service `tb9707f-orientation-listener.service`. It reads the DSI-1 transform from Mutter and applies the corresponding channel balance to both amplifiers. On existing GNOME installs, install `python3-gi`, run `systemctl --user daemon-reload`, then `systemctl --user enable --now tb9707f-orientation-listener.service` from the desktop session.

## 2. Sensors & Auto-Rotation (SLPI / FastRPC / `iio-sensor-proxy`)

- **Three-DSP Boundary (`platform/udev/60-iio-sensor-proxy.rules`)**:
  - All inertial, ambient light, proximity, and magnetometer/compass sensors live behind **SLPI** (`fastrpc-sdsp*`, QRTR SSC service 400), not ADSP.
  - Binding `fastrpc-adsp*` in `60-iio-sensor-proxy.rules` caused ADSP SSR events to unnecessarily tear down and restart `iio-sensor-proxy`. Only `fastrpc-sdsp*` is tagged.
- **Early-Claim Split-Brain Fix (`platform/sources/iio-sensor-proxy/patches/0001-claim-before-driver.patch`)**:
  - At cold boot, `gnome-shell` / Mutter starts ~6–8 s before `libssc` finishes probing SLPI sensors and immediately calls `ClaimAccelerometer()` without waiting for `HasAccelerometer`.
  - Dropping early claims while returning success caused Mutter to set `is_claimed = TRUE` while `iio-sensor-proxy` kept an empty client table and never started polling.
  - The fix guards polling calls on `DEVICE_FOR_TYPE(driver_type) != NULL` (retaining early clients in `data->clients[]`) and starts polling in `name_acquired_handler()` as soon as `driver_open()` completes.
- **Mount Matrix & Availability Broadcast (`0002`, `0003`)**:
  - `0002` applies a 180° Z-rotation mount matrix when firmware reports an all-zero matrix.
  - `0003` backports upstream `!418` (`6f2b37f621`) so late-arriving SSC sensors broadcast `HasAccelerometer` / `HasAmbientLight` / `HasProximity` over D-Bus.

## 3. Camera Userspace Stack (SoftISP / `libcamera` / PipeWire SPA / GNOME Snapshot)

- **DMA-BUF Heap Permissions (`platform/udev/99-y700-camera-dma.rules`)**:
  - libcamera's SoftISP allocates buffers from `/dev/dma_heap/system` and `/dev/dma_heap/linux,cma`. Granting `GROUP="render", MODE="0660"` allows unprivileged PipeWire/Snapshot sessions to capture without `DmaBufAllocator` failures.
- **Version-Matched ABI Chain (`platform/sources/libcamera/`, `pipewire-libcamera-spa/`, `snapshot/`)**:
  - `libcamera v0.8.0` (`0001` S5K4H7 helper/properties + `ov13b10.yaml` SoftISP tuning) provides both the front S5K4H7 and rear OV13B10 SoftISP pipelines.
  - `libspa-0.2-libcamera` and `gstreamer1.0-libcamera` must match libcamera `0.8` ABI; the 6 SPA patches fix array-control enumeration crashes, PipeWire 1.6 variable-rate timestamps, RGB/BGR channel mapping, coalesced `eventfd` ring draining, and buffer pool/pause-resume handling.
  - `snapshot` (`50.0`, `79cc14698813`, `scripts/build-snapshot.sh`) patches GNOME Snapshot viewfinder orientation so front/rear previews rotate cleanly across all 4 tablet orientations.

## 4. Boot Ordering, Display, & Platform Services

- **Display-First Module Policy (`platform/modules-load.d/y700.conf`)**: Only core providers are listed; leaf drivers (audio, touch, haptics, sensors) bind via udev/systemd after `graphical.target` so nothing serializes behind slow probes before the first DRM frame.
- **Ambient Light (`tb9707f-als.service`)**: Standalone C daemon (`platform/src/tb9707f-als.c`) with GNOME's built-in `ambient-enabled=false` dconf override so two daemons do not fight over backlight.
- **Sensor Registry Seeding (`tb9707f-sensors` / `hexagonrpcd-sdsp.service`)**: Seeds `/var/lib/hexagonrpcd` from persist calibration data on first boot before starting the SLPI FastRPC reverse-RPC daemon.
