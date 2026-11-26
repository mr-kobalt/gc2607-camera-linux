{ config, lib, pkgs, ... }:

let
  cfg = config.hardware.ipu6.gc2607;

  hal = pkgs.callPackage ./pkgs/ipu6-camera-hal-gc2607.nix { };

  # icamerasrc is rebuilt against the GC2607-patched HAL.
  icamerasrc = pkgs.gst_all_1.icamerasrc-ipu6epmtl.override {
    ipu6-camera-hal = hal;
  };

  gc2607Module = pkgs.callPackage ./pkgs/gc2607.nix {
    inherit (config.boot.kernelPackages) kernel;
  };

  ipuBridgeModule = pkgs.callPackage ./pkgs/ipu-bridge.nix {
    inherit (config.boot.kernelPackages) kernel;
  };

  # relayd 0.1.5 can leave its output appsrc task spinning after the last
  # consumer closes and retain the whole unbounded queue; this package exits
  # on the zero-usage event so systemd can start a clean instance.
  v4l2-relayd = pkgs.callPackage ./pkgs/v4l2-relayd.nix {
    relayd = pkgs.v4l2-relayd;
  };

  aeProps =
    lib.optionalString (cfg.aeMode == "manual")
      " exposure-time=${toString cfg.exposureTime} gain=${toString cfg.gain}";

  # relayd drives this with `-i "<pipeline>"`; it must end in an explicit
  # capsfilter (GStreamer >= 1.28.5 rejects trailing shorthand caps).
  inputPipeline =
    "icamerasrc device-name=${cfg.deviceName} ae-mode=${cfg.aeMode}${aeProps}"
    + " ! video/x-raw,format=NV12,width=${toString cfg.sourceWidth},height=${toString cfg.sourceHeight},framerate=${toString cfg.framerate}/1"
    + " ! videoflip method=${cfg.flip}"
    + " ! videoconvert ! videoscale ! videorate"
    + " ! capsfilter caps=video/x-raw,format=${cfg.format},width=${toString cfg.width},height=${toString cfg.height},framerate=${toString cfg.framerate}/1";

  outputCaps =
    "video/x-raw,format=${cfg.format},width=${toString cfg.width},height=${toString cfg.height},framerate=${toString cfg.framerate}/1";
in
{
  options.hardware.ipu6.gc2607 = {
    enable = lib.mkEnableOption "GalaxyCore GC2607 camera support on Intel IPU6";

    deviceName = lib.mkOption {
      type = lib.types.str;
      default = "gc2607-uf";
      description = "HAL sensor name passed to icamerasrc.";
    };

    flip = lib.mkOption {
      type = lib.types.str;
      default = "rotate-180";
      example = "identity";
      description = ''
        GStreamer videoflip method applied to the HAL output. The validated
        MateBook X Pro mounts the sensor upside-down, hence rotate-180.
      '';
    };

    aeMode = lib.mkOption {
      type = lib.types.enum [ "auto" "manual" ];
      default = "auto";
      description = ''
        icamerasrc auto-exposure mode. `auto` adapts to the scene; `manual`
        uses exposureTime/gain (the repo defaults for the validated laptop).
      '';
    };

    exposureTime = lib.mkOption {
      type = lib.types.int;
      default = 22000;
      description = "Manual exposure time in microseconds (manual AE only).";
    };

    gain = lib.mkOption {
      type = lib.types.int;
      default = 10;
      description = "Manual gain in dB (manual AE only).";
    };

    cardLabel = lib.mkOption {
      type = lib.types.str;
      default = "GC2607 Virtual Camera";
      description = "Name the virtual v4l2loopback camera advertises.";
    };

    sourceWidth = lib.mkOption {
      type = lib.types.int;
      default = 1920;
    };

    sourceHeight = lib.mkOption {
      type = lib.types.int;
      default = 1080;
    };

    width = lib.mkOption {
      type = lib.types.int;
      default = 1280;
    };

    height = lib.mkOption {
      type = lib.types.int;
      default = 720;
    };

    framerate = lib.mkOption {
      type = lib.types.int;
      default = 30;
    };

    format = lib.mkOption {
      type = lib.types.str;
      default = "YUY2";
      description = ''
        Pixel format the virtual camera advertises. YUY2 is the
        best-supported by OBS/PipeWire/WebRTC consumers; NV12 also works with
        some but crashes OBS 32's PipeWire camera.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # The GC2607 rides on the generic IPU6 stack (PSYS, firmware, udev,
    # WirePlumber rules). Enable it by default so only this option is needed.
    hardware.ipu6.enable = lib.mkDefault true;
    hardware.ipu6.platform = lib.mkDefault "ipu6epmtl";

    boot.extraModulePackages = [
      gc2607Module
      ipuBridgeModule
    ];

    services.v4l2-relayd.instances.ipu6 = {
      cardLabel = lib.mkForce cfg.cardLabel;
      extraPackages = lib.mkForce [ icamerasrc ];
      input = {
        pipeline = lib.mkForce inputPipeline;
        format = lib.mkForce cfg.format;
        width = lib.mkForce cfg.width;
        height = lib.mkForce cfg.height;
        framerate = lib.mkForce cfg.framerate;
      };
    };

    systemd.services.v4l2-relayd-ipu6 = {
      # The stock relayd output pipeline adds an explicit YUY2 capsfilter and a
      # queue before v4l2sink. On v4l2loopback that makes v4l2sink fail buffer
      # allocation ("buffer was not queued") the moment a consumer opens the
      # node, which tears down relayd. Use the repo's proven pipeline instead:
      # no queue/capsfilter, and sync=false.
      #
      # Bound the output appsrc: with block=FALSE its queue is otherwise
      # unbounded when v4l2sink stalls (e.g. v4l2loopback has no capture
      # reader recycling buffers). These are appsrc properties, not a queue
      # element, so they do not reintroduce the allocation failure above.
      script = lib.mkForce ''
        exec ${v4l2-relayd}/bin/v4l2-relayd \
          -i "${inputPipeline}" \
          -o "appsrc name=appsrc caps=${outputCaps} max-buffers=4 max-bytes=0 leaky-type=downstream ! videoconvert ! v4l2sink name=v4l2sink device=$(cat $V4L2_DEVICE_FILE) sync=false"
      '';

      # nixpkgs' hardware.ipu6 hardcodes the "Intel MIPI Camera" label in its
      # own preStart. Both definitions use mkForce (priority 50) and would be
      # concatenated, leaving the stock device in place; 49 replaces it.
      preStart = lib.mkOverride 49 ''
        mkdir -p "$(dirname "$V4L2_DEVICE_FILE")"
        ${config.boot.kernelPackages.v4l2loopback.bin}/bin/v4l2loopback-ctl \
          add --name "${cfg.cardLabel}" --exclusive-caps=1 ${toString config.hardware.ipu6.videoDeviceNumber} || [ $? -eq 17 ]
        echo /dev/video${toString config.hardware.ipu6.videoDeviceNumber} > "$V4L2_DEVICE_FILE"
      '';

      serviceConfig = {
        # The patched relayd exits after the last consumer closes; the
        # existing Restart=always/RestartSec=1s starts a clean instance.
        # postStop only removes the runtime directory, so the v4l2loopback
        # node itself is not recreated.
        TimeoutStopSec = "5s";

        # Backstop for any future unbounded allocation. Normal streaming
        # stays far below this.
        MemoryMax = "1G";
      };
    };
  };
}
