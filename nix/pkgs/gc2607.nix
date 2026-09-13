{
  lib,
  stdenv,
  kernel,
}:

let
  kdir = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";
  makeFlags = lib.escapeShellArgs kernel.commonMakeFlags;
in
stdenv.mkDerivation {
  pname = "gc2607";
  version = "0.3.1";

  src = ../../gc2607-kernel/gc2607.c;
  dontUnpack = true;

  nativeBuildInputs = kernel.moduleBuildDependencies;

  # Build the single source file with a minimal kbuild Makefile instead of the
  # in-repo Makefile. The in-repo one auto-adds LLVM=1 on clang kernels, which
  # would clobber the exact toolchain paths in kernel.commonMakeFlags.
  buildPhase = ''
    runHook preBuild
    mkdir -p kbuild
    cp "$src" kbuild/gc2607.c
    printf 'obj-m := gc2607.o\n' > kbuild/Makefile
    make -C ${kdir} M=$PWD/kbuild ${makeFlags} modules
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    make -C ${kdir} M=$PWD/kbuild ${makeFlags} \
      INSTALL_MOD_PATH=$out INSTALL_MOD_DIR=extra modules_install
    runHook postInstall
  '';

  meta = {
    description = "GalaxyCore GC2607 V4L2 sensor kernel module";
    homepage = "https://github.com/mr-kobalt/gc2607-camera-linux";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
