# PipeWire `libcamera` SPA Plugin Patches (`libspa-0.2-libcamera`)

PipeWire's `libspa-libcamera.so` links directly against libcamera's C++ ABI and must be rebuilt against `libcamera v0.8.0` (C++20 for `std::span`, `properties::Location*`, explicit `std::string` conversion for `Model`, and `.version =` in SPA method tables).

In addition to the `0.8` ABI rebuild, the following 6 patches fix live camera streaming, color channel mapping, buffer lifecycle, and graph pause/resume bugs observed on TB-9707F with PipeWire 1.6.x + GNOME Snapshot:

| Patch | Purpose |
|---|---|
| `0001-scalar-controls.patch` | Skip array-typed libcamera controls in `spa_libcamera_enum_controls()` so SPA `PropInfo` does not crash on non-scalar controls |
| `0002-clock-no-rate.patch` | Set `SPA_IO_CLOCK_FLAG_NO_RATE` on `impl->clock` for variable-rate capture timestamps in PipeWire 1.6 |
| `0003-buffer-pool-reuse.patch` | Fix SPA buffer pool lifecycle and reuse across stream negotiation |
| `0004-rgb-format-mapping.patch` | Fix RGB/BGR/XRGB/XBGR channel-order mapping between libcamera SoftISP formats and SPA video formats |
| `0005-ring-drain-coalesced-eventfd.patch` | Drain all completed buffers from the ring buffer when `eventfd` coalesces multiple frame notifications |
| `0006-resume-outstanding-buffers.patch` | Do not recycle or clear `BUFFER_FLAG_OUTSTANDING` buffers still held by downstream consumers across a graph pause/resume |
