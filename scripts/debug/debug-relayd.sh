#!/usr/bin/env bash
#
# debug-relayd.sh - find a v4l2sink output pipeline that survives a consumer on
# v4l2loopback, using the GC2607 input pipeline that is already known to work.
#
# Run:  sudo ./scripts/debug/debug-relayd.sh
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

echo "relayd:      $RELAYD"
echo "gst-launch:  $GST_LAUNCH"
echo

systemctl stop "$UNIT" 2>/dev/null || true
sleep 1
trap 'systemctl start "$UNIT" 2>/dev/null || true' EXIT

INPUT='icamerasrc device-name=gc2607-uf ! video/x-raw,format=NV12,width=1920,height=1080,framerate=30/1 ! videoflip method=rotate-180 ! videoconvert ! videoscale ! videorate ! capsfilter caps=video/x-raw,format=NV12,width=1280,height=720,framerate=30/1'
APPSRC='appsrc name=appsrc caps=video/x-raw,format=NV12,width=1280,height=720,framerate=30/1'

test_variant () {
    local name="$1" output="$2"

    echo "=================================================================="
    echo "### $name"
    echo "    -o \"$output\""
    echo "=================================================================="

    # Fresh loopback device every run.
    v4l2loopback-ctl delete "$VIDEO_NR" 2>/dev/null || true
    sleep 0.5
    v4l2loopback-ctl add --name "GC2607 Debug" --exclusive-caps=1 "$VIDEO_NR" 2>/dev/null || true
    sleep 0.5

    # Consumer: a proper GStreamer capture, opened 3s in.
    (
        sleep 3
        echo "--- consumer starting ---"
        timeout 15 "$GST_LAUNCH" -q v4l2src device="$DEVICE" num-buffers=30 \
            ! fakesink sync=false 2>&1 | tail -5
        echo "--- consumer exit: ${PIPESTATUS[0]} ---"
    ) &
    local consumer=$!

    GST_DEBUG=2 timeout 20 "$RELAYD" -d -i "$INPUT" -o "$output" 2>&1 \
        | grep -iE 'error|warn|eos|running|relayd' | tail -25
    echo "### relayd exit: ${PIPESTATUS[0]}"
    wait "$consumer" 2>/dev/null
    echo
}

test_variant "1. nixpkgs default (mmap)" \
    "$APPSRC ! videoconvert ! video/x-raw,format=YUY2 ! queue ! v4l2sink name=v4l2sink device=$DEVICE"

test_variant "2. default + sync=false" \
    "$APPSRC ! videoconvert ! video/x-raw,format=YUY2 ! queue ! v4l2sink name=v4l2sink device=$DEVICE sync=false"

test_variant "3. io-mode=rw + sync=false" \
    "$APPSRC ! videoconvert ! video/x-raw,format=YUY2 ! queue ! v4l2sink name=v4l2sink device=$DEVICE io-mode=rw sync=false"

test_variant "4. repo style: no queue, sync=false" \
    "$APPSRC ! videoconvert ! v4l2sink name=v4l2sink device=$DEVICE sync=false"

echo "=== done. Restarting $UNIT ==="
