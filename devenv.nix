{ pkgs, lib, config, inputs, ... }:

let
  # Bring in the CachyOS kernel so out-of-tree modules built in this shell match
  # the host's running kernel. Keep the package name in sync with the NixOS
  # `boot.kernelPackages` (currently linuxPackages-cachyos-bore-lto-x86_64-v3).
  pinned = pkgs.extend inputs.nix-cachyos-kernel.overlays.pinned;
  kernel = pinned.cachyosKernels.linuxPackages-cachyos-bore-lto-x86_64-v3.kernel;
  root = toString ./.;
in
{
  packages = with pkgs; [
    # Build toolchain
    git
    gnumake
    cmake
    ninja
    pkg-config
    bc
    flex
    bison
    elfutils
    openssl
    zstd

    # CachyOS kernel is clang-built (needs LLVM=1 for out-of-tree modules)
    clang
    lld
    llvm

    # Media / camera userspace
    v4l-utils
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-ugly
    gst_all_1.gst-libav
    v4l2-relayd
    ffmpeg
    jq
  ]
  ++ kernel.moduleBuildDependencies
  ++ [ kernel.dev ];

  env = {
    BRINGUP = root;
    HAL = "${root}/third_party/ipu6-camera-hal";
    IPU6_DRIVERS = "${root}/third_party/ipu6-drivers";
    DRIVER = "${root}/gc2607-kernel";
  };

  enterShell = ''
    export KDIR="${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    export GC2607_PREFIX="''${GC2607_PREFIX:-$HOME/opt/gc2607-ipu6}"
    export LD_LIBRARY_PATH="$GC2607_PREFIX/lib:$GC2607_PREFIX/lib/libcamhal/plugins:''${LD_LIBRARY_PATH:-}"
    export GST_PLUGIN_PATH="$GC2607_PREFIX/lib/gstreamer-1.0''${GST_PLUGIN_PATH:+:$GST_PLUGIN_PATH}"
    export GST_REGISTRY="''${GST_REGISTRY:-$GC2607_PREFIX/gstreamer-registry.bin}"

    echo "gc2607 dev shell (kernel ${kernel.modDirVersion})"
    echo "  KDIR:    $KDIR"
    echo "  BRINGUP: $BRINGUP"
  '';

  # Build the sensor module against the running CachyOS kernel.
  scripts.gc2607-build-driver.exec = ''
    make -C "$KDIR" M="$DRIVER" modules "$@"
  '';

  # Rebuild and hot-swap the sensor module (unsigned modules load fine here).
  scripts.gc2607-reload.exec = ''
    set -euo pipefail
    gc2607-build-driver
    sudo rmmod gc2607 2>/dev/null || true
    sudo insmod "$DRIVER/gc2607.ko"
    echo "gc2607 reloaded"
  '';

  # Build the patched IPU6 HAL from third_party/ipu6-camera-hal into the prefix.
  scripts.gc2607-build-hal.exec = ''
    set -euo pipefail
    cd "$HAL"
    cmake -S . -B build-gc2607 -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DIPU_VER=ipu6epmtl \
      -DUSE_PG_LITE_PIPE=ON \
      -DBUILD_CAMHAL_PLUGIN=ON \
      -DBUILD_CAMHAL_ADAPTOR=ON \
      -DCMAKE_INSTALL_PREFIX="$GC2607_PREFIX"
    cmake --build build-gc2607
    cmake --install build-gc2607
  '';

  scripts.gc2607-verify.exec = ''
    "$BRINGUP/scripts/verify-hal.sh"
  '';

  scripts.gc2607-capture.exec = ''
    "$BRINGUP/scripts/capture-gst-frame.sh" "''${1:-/tmp/gc2607-frame}"
  '';
}
