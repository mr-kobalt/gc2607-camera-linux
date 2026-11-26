{
  description = "GalaxyCore GC2607 camera support on Intel IPU6 (NixOS)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" ];
      pkgsFor = system: import nixpkgs {
        inherit system;
        # ipu6-camera-bins is licensed under Intel's 'issl'.
        config.allowUnfree = true;
      };
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f (pkgsFor system));
    in
    {
      nixosModules.default = import ./nix/module.nix;
      nixosModules.gc2607 = self.nixosModules.default;

      overlays.default = final: _prev: {
        ipu6-camera-hal-gc2607 = final.callPackage ./nix/pkgs/ipu6-camera-hal-gc2607.nix { };
        icamerasrc-gc2607 = final.gst_all_1.icamerasrc-ipu6epmtl.override {
          ipu6-camera-hal = final.ipu6-camera-hal-gc2607;
        };
      };

      packages = forAllSystems (pkgs: {
        ipu6-camera-hal-gc2607 = pkgs.callPackage ./nix/pkgs/ipu6-camera-hal-gc2607.nix { };
        icamerasrc-gc2607 = pkgs.gst_all_1.icamerasrc-ipu6epmtl.override {
          ipu6-camera-hal = self.packages.${pkgs.stdenv.hostPlatform.system}.ipu6-camera-hal-gc2607;
        };
        gc2607-module = pkgs.callPackage ./nix/pkgs/gc2607.nix {
          kernel = pkgs.linuxPackages.kernel;
        };
        ipu-bridge-gc2607 = pkgs.callPackage ./nix/pkgs/ipu-bridge.nix {
          kernel = pkgs.linuxPackages.kernel;
        };
        v4l2-relayd-gc2607 = pkgs.callPackage ./nix/pkgs/v4l2-relayd.nix {
          relayd = pkgs.v4l2-relayd;
        };
      });
    };
}
