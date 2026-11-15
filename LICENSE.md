# Licenses

This repository is a Ubuntu rootfs and device-side component set for the
Lenovo Legion Y700 Gen1 (TB-9707F). It is made up of several open-source
components; each keeps its own license.

## Software written for this project

Copyright the TB-9707F contributors.

Original scripts, systemd units, and configuration written for this project
are licensed under the **GNU General Public License, version 2 or (at your
option) any later version** (`GPL-2.0-or-later`).
License text: [GPL-2.0](https://www.gnu.org/licenses/old-licenses/gpl-2.0.txt).

The kernel itself lives in a separate repository (`Y700-Mainline`) and follows
the Linux kernel license.

## Upstream and bundled works

Components taken from other projects keep their upstream licenses:
- **hexagonrpc** — GPL-3.0-only (its `COPYING` is GPLv3), from the
  [linux-msm](https://github.com/linux-msm/hexagonrpc) project. The local patch
  series under `platform/sources/hexagonrpc/patches/` is licensed under the
  same terms as the code it modifies.
- **libssc** — the Ubuntu noble package, license as shipped by Ubuntu.
- Everything else installed into the image comes from the Ubuntu 24.04 (noble)
  archive and keeps its Debian/Ubuntu packaging license.

## Firmware is not distributed here

This repository contains **no device firmware and no vendor blobs**. The
sensor configuration (`kona_*.json`, `sns_reg_config`, `acdbdata`) is read out
of a `vendor.img` supplied by whoever builds the image, at build time. The
`build/` directory and `platform/sources/*/vendor-export/` are gitignored for
that reason.
