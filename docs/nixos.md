# NixOS (flake module + devenv)

The repo is a Nix flake that exposes a NixOS module (`hardware.ipu6.gc2607`) and
a `devenv` development shell. Everything is built against the kernel selected by
`boot.kernelPackages`, so there is no DKMS and nothing to lose on the next
kernel upgrade.

## What the module builds and installs

- **`gc2607.ko`** — the sensor driver from `gc2607-kernel/`, built against
  `boot.kernelPackages.kernel` and added via `boot.extraModulePackages`.
- **`ipu-bridge.ko`** — the *kernel's own* `drivers/media/pci/intel/ipu-bridge.c`
  for the exact running kernel, with the `GCTI2607` sensor-table entry and the
  HUAWEI `VGHH-XX` upside-down-mount DMI quirk added. It is installed to
  `updates/dkms/` so `depmod` prefers it over the in-tree copy.
  Deriving from the kernel source keeps the override in lockstep with that
  kernel's IVSC/CSI handling (a stale copy was a real failure mode); the
  in-repo `ipu-bridge-gc2607/ipu-bridge.c` is only a fallback for kernels whose
  `src` is not an unpacked tree.
- **`ipu6-camera-hal`** (Meteor Lake) with `patches/hal/0001` + `0002` and the
  `assets/hal/` AIQB + graph XML installed, and **`icamerasrc`** rebuilt
  against it.
- A single on-demand relayd instance, `v4l2-relayd-ipu6.service`, that exposes
  the processed camera through a `v4l2loopback` node (`/dev/video50` by
  default). It starts the real `icamerasrc` pipeline only while an app holds the
  node open.

The generic `hardware.ipu6` support (PSYS, firmware, udev rules, WirePlumber
rules that hide the raw IPU6 nodes) is turned on automatically.

> The module overrides the stock relayd output pipeline. The nixpkgs pipeline's
> `... ! video/x-raw,format=YUY2 ! queue ! v4l2sink` makes `v4l2sink` fail
> buffer allocation on `v4l2loopback` the moment a consumer opens the node
> (`buffer ... was not queued`), which tears down relayd. The module uses the
> repo's proven `... ! videoconvert ! v4l2sink ... sync=false` instead, with a
> bounded output `appsrc` (`max-buffers=4`, `max-bytes=0`,
> `leaky-type=downstream`) so a stalled consumer cannot grow relayd's queue.

## Usage

```nix
# flake.nix
inputs.gc2607-camera-linux = {
  url = "github:mr-kobalt/gc2607-camera-linux";
  inputs.nixpkgs.follows = "nixpkgs";
};

# nixosConfigurations.<host>.modules = [ ... ]
inputs.gc2607-camera-linux.nixosModules.default
```

For local development against a checkout, use `url = "path:/abs/path/to/gc2607-camera-linux"`
(live working tree) or `url = "git+file:///abs/path/to/gc2607-camera-linux"` (committed state
only). With `path:` you must run `nix flake update gc2607-camera-linux` after each change,
otherwise the lock keeps serving the old copy.

```nix
# hardware.nix
hardware.ipu6.gc2607.enable = true;
```

After the first `nixos-rebuild switch`, reboot so the patched `ipu-bridge`
replaces the in-tree one. On later kernel bumps the modules are rebuilt
automatically as part of the system closure; reload or reboot to activate.

## Options (`hardware.ipu6.gc2607.*`)

| Option | Default | Notes |
|--------|---------|-------|
| `enable` | `false` | Turns on `hardware.ipu6` and the whole GC2607 stack. |
| `deviceName` | `gc2607-uf` | HAL sensor name passed to `icamerasrc`. |
| `flip` | `rotate-180` | `videoflip` method; the MateBook mounts the sensor upside-down. |
| `aeMode` | `auto` | `auto` (adaptive) or `manual`. |
| `exposureTime` | `22000` | µs, manual AE only. |
| `gain` | `10` | dB, manual AE only. |
| `cardLabel` | `GC2607 Virtual Camera` | v4l2loopback label / visible camera name. |
| `sourceWidth` / `sourceHeight` | `1920` / `1080` | HAL output size. |
| `width` / `height` | `1280` / `720` | Virtual-camera output size (downscaled). |
| `framerate` | `30` | The sensor is fixed at 30 fps (see below). |
| `format` | `YUY2` | Loopback pixel format. `YUY2` is required by OBS; `NV12` is what the GNOME camera portal wants (see below). |

Related upstream options: `hardware.ipu6.enable`, `hardware.ipu6.platform`
(`ipu6epmtl`), and `hardware.ipu6.videoDeviceNumber` (default `50`).

## Caveats and troubleshooting

### The image is pure white
Check the **physical camera shutter / kill switch** first. Some MateBook models
have a hardware toggle; with it closed the sensor streams a constant saturated
frame (every pixel `0x3FF`), which the ISP renders white in every app while the
driver and HAL are completely healthy. The kernel log shows nothing and the
relayd service stays up.

### FullHD and frame rate
The sensor reads out 1920x1080; set `width`/`height` to `1920`/`1080` for a
FullHD virtual camera. The driver has a single 1920x1080@30 mode and the
ipu-bridge/ISYS D-PHY is locked to 336 MHz, so **30 fps is the supported
ceiling**. Higher rates need a different PLL that moves the MIPI rate off that
link frequency and causes CSI-2 CRC errors.

### OBS crashes when selecting the camera
OBS 32's PipeWire camera segfaults (`copy_frame_data`) on **NV12**. Keep
`format = "YUY2"` (the default) for OBS, browsers and Telegram.

### GNOME Snapshot / Cheese get no video
The GNOME camera **portal** negotiates **NV12** and does not convert, so it
cannot use the YUY2 node (`--link ... negotiating -> error no more input
formats`). Snapshot/Cheese are the only known consumers affected. Setting
`format = "NV12"` makes them work but breaks OBS. A combined dual-format setup
was prototyped and reverted; if you need both, use a different camera app for
the quick checks and keep YUY2.

### Inspecting the service
```sh
systemctl status v4l2-relayd-ipu6.service
journalctl -u v4l2-relayd-ipu6.service -b --no-pager | grep -viE 'aiqb file name'
v4l2-ctl --list-devices
v4l2-ctl -d /dev/video50 --list-formats-ext
```

### Relayd keeps a core busy or grows after closing the camera
Symptom: after a camera app closes, `v4l2-relayd-ipu6` stays at ~100% of one
core and its RSS can grow to several GB; the journal repeats
`gst_mini_object_unlock: assertion 'state >= SHARE_ONE' failed`.

Cause: relayd 0.1.5 pushes every frame into an unbounded output `appsrc`. If
`v4l2sink` stalls (for example, a consumer opens the loopback node but does not
drain frames), the queue grows without limit; after the last consumer
disconnects the output task can be left spinning.

The module handles this in two layers: the output `appsrc` is capped at four
buffers and drops stale frames (`leaky-type=downstream`), and the relayd package
is patched to exit after the last consumer closes (or on an output-pipeline
error) so systemd starts a clean instance. The virtual-camera node persists
across the restart because `postStop` only removes `/run/v4l2-relayd-ipu6`; the
unit's `RestartSec=1s` is the only gap. A `1G` `MemoryMax` is a backstop.

Recovery without rebuilding:

```sh
sudo systemctl restart v4l2-relayd-ipu6
```

The AUR/feeder live-splash path is a separate upstream issue; the NixOS module
uses relayd's built-in one-shot splash (`imagefreeze num-buffers=2`) and does
not depend on it.

### Useful scripts in this repo
`scripts/debug/debug-nixos.sh`, `debug-relayd.sh`, `debug-exposure.sh`,
`debug-raw.sh` and `hotswap-gc2607.sh` are diagnostic helpers used during
bring-up. They stop the service while running and restart it on exit. They are
not part of the installed stack.

## devenv development shell

`devenv shell` provides the clang/LLVM toolchain and `kernel.dev` matching the
CachyOS kernel, plus `v4l-utils`, GStreamer and `v4l2-relayd`. Scripts:

- `gc2607-build-driver` — build `gc2607.ko` against the running kernel.
- `gc2607-reload` — rebuild + `rmmod`/`insmod` the sensor module.
- `gc2607-build-hal` — build the patched HAL into `$GC2607_PREFIX`.
- `gc2607-verify` / `gc2607-capture` — run `verify-hal.sh` / `capture-gst-frame.sh`.

> `devenv` resolves its own `nix-cachyos-kernel` input, which can be newer than
> `boot.kernelPackages`. A module built in the shell then won't load
> (`vermagic` mismatch) until you pin the input to the booted kernel. The
> installed NixOS stack is unaffected — it always builds against
> `boot.kernelPackages`.
