#!/usr/bin/env bash
#
# debug-nixos.sh - capture the GC2607 pipeline failure on NixOS.
#
# The relayd system service runs as root, so its GStreamer error is easiest to
# reproduce as root. This script stops the service, then runs:
#   1. gst-inspect for the icamerasrc plugin
#   2. the HAL input pipeline standalone (no v4l2loopback)
#   3. relayd in the foreground with a real consumer on the loopback device
#
# Usage:
#   sudo ./scripts/debug/debug-nixos.sh
#
set -uo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Run as root:  sudo $0" >&2
    exit 1
fi

UNIT=v4l2-relayd-ipu6.service
VIDEO_NR="${GC2607_VCAM_VIDEO_NR:-50}"
DEVICE="/dev/video${VIDEO_NR}"

GST_INSPECT="$(command -v gst-inspect-1.0 || find /nix/store -maxdepth 4 -name gst-inspect-1.0 2>/dev/null | head -1)"
GST_LAUNCH="$(dirname "$GST_INSPECT")/gst-launch-1.0"
GST_PLUGIN_PATH="$(systemctl show "$UNIT" -p Environment --value | tr ' ' '\n' | sed -n 's/^GST_PLUGIN_PATH=//p')"
RELAYD="$(ls /nix/store/*-v4l2-relayd-*/bin/v4l2-relayd 2>/dev/null | head -1)"
export GST_PLUGIN_PATH

echo "gst-launch:     $GST_LAUNCH"
echo "gst-inspect:    $GST_INSPECT"
echo "relayd:         $RELAYD"
echo "GST_PLUGIN_PATH=$GST_PLUGIN_PATH"
echo

echo "=== stopping $UNIT ==="
systemctl stop "$UNIT" 2>/dev/null || true
sleep 1
trap 'systemctl start "$UNIT" 2>/dev/null || true' EXIT

echo
echo "=== [1] gst-inspect icamerasrc ==="
"$GST_INSPECT" icamerasrc 2>&1 | head -25

echo
echo "=== [2] HAL input pipeline, 20 frames, auto AE ==="
GST_DEBUG=3 cameraDebug=0x2 timeout 40 "$GST_LAUNCH" -v \
    icamerasrc device-name=gc2607-uf num-buffers=20 \
    ! "video/x-raw,format=NV12,width=1920,height=1080,framerate=30/1" \
    ! videoconvert ! fakesink sync=false 2>&1 | tail -60
echo "[2] exit: ${PIPESTATUS[0]}"

echo
echo "=== [3] relayd foreground with a loopback consumer ==="
if ! v4l2loopback-ctl add --name "GC2607 Debug" --exclusive-caps=1 "$VIDEO_NR" 2>/dev/null; then
    echo "(loopback device $DEVICE already exists)"
fi
sleep 1

# Consumer opens the loopback, which triggers relayd to start the real camera.
(
    sleep 4
    echo "--- consumer: streaming 30 frames from $DEVICE ---"
    timeout 20 v4l2-ctl -d "$DEVICE" --stream-mmap --stream-count=30 --stream-to=/dev/null
    echo "--- consumer exit: $? ---"
) &
CONSUMER=$!

RELAYD_IN="icamerasrc device-name=gc2607-uf ! video/x-raw,format=NV12,width=1920,height=1080,framerate=30/1 ! videoflip method=rotate-180 ! videoconvert ! videoscale ! videorate ! capsfilter caps=video/x-raw,format=NV12,width=1280,height=720,framerate=30/1"
RELAYD_OUT="appsrc name=appsrc caps=video/x-raw,format=NV12,width=1280,height=720,framerate=30/1 ! videoconvert ! video/x-raw,format=YUY2 ! queue ! v4l2sink name=v4l2sink device=$DEVICE sync=false"

GST_DEBUG=2 timeout 30 "$RELAYD" -d -i "$RELAYD_IN" -o "$RELAYD_OUT" 2>&1 | tail -80
echo "[3] relayd exit: ${PIPESTATUS[0]}"
wait "$CONSUMER" 2>/dev/null

echo
echo "=== done. Restarting $UNIT ==="
