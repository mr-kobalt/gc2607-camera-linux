{
  lib,
  ipu6epmtl-camera-hal,
}:

# nixpkgs' ipu6epmtl-camera-hal plus the GC2607 bring-up changes:
#   0001 - add gc2607-uf to the HAL profile and pad the 1920x1080 SGRBG10 input
#          to 1928x1088 for PSYS (src/core/PSysProcessor.{cpp,h})
#   0002 - add the gc2607-uf sensor XML (config/linux/ipu6epmtl/sensors/)
# and the tuning assets (AIQB + graph XML) copied into the HAL config tree.
#
# 0003-relax-werror is intentionally omitted: nixpkgs already builds the HAL
# with NIX_CFLAGS_COMPILE = [ "-Wno-error" ].
ipu6epmtl-camera-hal.overrideAttrs (old: {
  pname = "ipu6epmtl-camera-hal-gc2607";

  patches = (old.patches or [ ]) ++ [
    ../../patches/hal/0001-gc2607-profile-and-psys-padding.patch
    ../../patches/hal/0002-add-gc2607-sensor-xml.patch
  ];

  postPatch = (old.postPatch or "") + ''
    install -Dm644 \
      ${../../assets/hal/gc2607_gc2607_MTL.aiqb} \
      config/linux/ipu6epmtl/gc2607_gc2607_MTL.aiqb
    install -Dm644 \
      ${../../assets/hal/graph_settings_gc2607_gc2607_MTL.xml} \
      config/linux/ipu6epmtl/gcss/graph_settings_gc2607_gc2607_MTL.xml
    install -Dm644 \
      ${../../assets/hal/graph_descriptor.xml} \
      config/linux/ipu6epmtl/gcss/graph_descriptor.xml
  '';

  meta = (old.meta or { }) // {
    description = "Intel IPU6 camera HAL patched for the GalaxyCore GC2607 (Meteor Lake)";
  };
})
