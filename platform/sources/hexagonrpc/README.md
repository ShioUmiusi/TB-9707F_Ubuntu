# hexagonrpc, as built for TB-9707F

Upstream:  linux-msm/hexagonrpc
Version:   0.5.0
Source:    https://ftp.debian.org/debian/pool/main/h/hexagonrpc/hexagonrpc_0.5.0.orig.tar.gz

## Why a local build

Ubuntu 24.04 ships 0.4.0. That version answers the DSP's sensor-registry
requests with `Could not find local interface sns_registry`, and the SLPI's
`sensor_process` then dies in `sns_registry_sensor.c:94`:

    PDM: service 'sensor_process' crash: 'EF:sensor_process:0x1:SNS_REG_INIT:0x62:sns_registry_s'
    qcom_q6v5_pas 5c00000.remoteproc: fatal error received:
      err_qdi.c:1038:...:SNS_RC_SUCCESS == rc

0.5.0 upstream still has no `sns_registry` interface -- `grep -rn sns_registry`
over the source finds nothing. The interface and the writable-registry support
live in a patch series carried by armada-os and others.

## Patches

From `MaSieS4Fun/SteamOS-ARM-SM8550`, pinned at commit
`3548c401e6d2193a8a9ba7ef08add7074ea53f9e`, path
`external-and-mods/kernel/vendor/qcom-gyro/src/hexagonrpc/`.
armada records them in `packages/hexagonrpc/PATCHES.md`; 0002 is credited there
to suckbluefrog's Batocera ARM builds.

| patch | what it buys |
|---|---|
| 0002 add-sns-registry-reverse-interface | the `sns_registry` local interface -- without it the DSP cannot read its registry and `sensor_process` crashes |
| 0003 keep-listener-registration-open | the listener stays registered across DSP restarts instead of dying with the first one |
| 0004 add-static-pd-option | `-S NAME`: attach to a named static protection domain |
| 0005 add-writable-hexagonfs | lets the DSP write files (registry updates) through the tunnel |
| 0006 support-writable-sensor-registry | the `sensors/registry` subtree accepts writes |
| 0007 support-large-and-extended-callbacks | transfers larger than one buffer |
| 0008 enumerate-virtual-directories | `readdir` on the virtual tree; without it the DSP cannot list `sensors/config` |

Verified: all seven apply clean on 0.5.0 with `patch -p1 --forward`.

## Building

`scripts/build-hexagonrpc.sh` in the repo root. It builds inside an arm64
chroot, so the host needs `qemu-user-static`, `binfmt-support`, `mmdebstrap`
and `apt-get install --no-install-recommends meson ninja-build pkg-config
libglib2.0-dev libprotobuf-c-dev libqmi-glib-dev libqrtr-glib-dev` on the host
side for the chroot's own toolchain.

Do not build on the device. The device only verifies.
