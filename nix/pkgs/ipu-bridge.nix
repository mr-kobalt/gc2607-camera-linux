{
  lib,
  stdenv,
  kernel,
  python3,
}:

let
  kdir = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";
  makeFlags = lib.escapeShellArgs kernel.commonMakeFlags;

  # Prefer the bridge that ships with the exact kernel we are building against,
  # so the out-of-tree override can never drift from the kernel's IVSC/CSI
  # handling. The in-repo copy is only a fallback for kernels whose `src` is
  # not an unpacked tree.
  kernelBridge = "${kernel.src}/drivers/media/pci/intel/ipu-bridge.c";
in
stdenv.mkDerivation {
  pname = "ipu-bridge-gc2607";
  version = kernel.version;

  dontUnpack = true;
  nativeBuildInputs = kernel.moduleBuildDependencies ++ [ python3 ];

  buildPhase = ''
    runHook preBuild
    mkdir -p kbuild

    if [ -f "${kernelBridge}" ]; then
      echo "using version-matched ipu-bridge.c from ${kernel.src}"
      cp "${kernelBridge}" kbuild/ipu-bridge.c
      chmod +w kbuild/ipu-bridge.c
      python3 ${./patch-ipu-bridge.py} kbuild/ipu-bridge.c
    else
      echo "kernel.src is not an unpacked tree; using the in-repo ipu-bridge.c"
      cp ${../../ipu-bridge-gc2607/ipu-bridge.c} kbuild/ipu-bridge.c
    fi

    printf 'obj-m := ipu-bridge.o\n' > kbuild/Makefile
    make -C ${kdir} M=$PWD/kbuild ${makeFlags} modules
    runHook postBuild
  '';

  # updates/dkms takes priority over the in-tree kernel/drivers/... copy under
  # depmod, so the patched bridge shadows the stock one.
  installPhase = ''
    runHook preInstall
    make -C ${kdir} M=$PWD/kbuild ${makeFlags} \
      INSTALL_MOD_PATH=$out INSTALL_MOD_DIR=updates/dkms modules_install
    runHook postInstall
  '';

  meta = {
    description = "Intel IPU bridge with the GalaxyCore GC2607 (GCTI2607) sensor entry";
    homepage = "https://github.com/mr-kobalt/gc2607-camera-linux";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
