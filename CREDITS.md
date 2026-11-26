# Credits

This bring-up repo builds on the initial GC2607 Linux V4L2 driver work from:

```text
https://github.com/abbood/gc2607-v4l2-driver
```

That project did the important early work of bringing up the GalaxyCore GC2607 sensor as an
out-of-tree Linux V4L2 subdevice driver, including ACPI binding, INT3472 power/reset handling,
MIPI/IPU6 media-controller integration, raw Bayer capture, and sensor control plumbing.

This repo adds the IPU6 HAL/AIQ bring-up pieces:

- GC2607 AIQB and graph assets
- Intel IPU6 HAL sensor XML
- PSYS raw-padding support for the `1920x1080` Linux sensor mode and the HAL graph input
- driver timing/control fixes needed by the HAL
- DKMS and validation scripts for the kernel/HAL path

This fork (`mr-kobalt/gc2607-camera-linux`) adds the NixOS integration:

- `flake.nix` + `nix/`: a `hardware.ipu6.gc2607` NixOS module that builds the
  sensor module, a version-matched `ipu-bridge`, the patched HAL and
  `icamerasrc` into the system closure, plus an on-demand `v4l2-relayd` setup
- `devenv.nix` / `devenv.yaml`: a development shell and bring-up helpers
- NixOS documentation and hardware caveats in `docs/nixos.md`

The NixOS module also carries a small patch for Canonical's `v4l2-relayd`
(GPL-2.0) that restarts it after the last camera consumer closes, recovering
from a post-consumer output-`appsrc` spin; see
`nix/pkgs/v4l2-relayd-idle-exit.patch`.

Licensing: this repository has no top-level license (inherited from upstream).
Per-component licenses are listed in the README's "Licensing" section.

Intel IPU6 source references:

```text
https://github.com/intel/ipu6-camera-hal
https://github.com/intel/ipu6-drivers
```

The GC2607 AIQB/graph assets included in `assets/hal/` came from the Windows driver payload used
during bring-up. Verify redistribution terms before publishing this repo publicly.
