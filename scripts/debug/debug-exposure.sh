#!/usr/bin/env bash
#
# debug-exposure.sh - capture GC2607 frames under different AE settings and
# report their mean brightness, to tell overexposure (white) apart from a
# broken pipeline.
#
# Run:  sudo ./scripts/debug/debug-exposure.sh
#
set -uo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Run as root:  sudo $0" >&2
    exit 1
fi

UNIT=v4l2-relayd-ipu6.service
OUTDIR="${GC2607_EXPOSURE_OUT:-/tmp/gc2607-exposure}"

GST_INSPECT="$(command -v gst-inspect-1.0 || find /nix/store -maxdepth 4 -name gst-inspect-1.0 2>/dev/null | head -1)"
GST_LAUNCH="$(dirname "$GST_INSPECT")/gst-launch-1.0"
GST_PLUGIN_PATH="$(systemctl show "$UNIT" -p Environment --value | tr ' ' '\n' | sed -n 's/^GST_PLUGIN_PATH=//p')"
export GST_PLUGIN_PATH

# Find the sensor i2c bus/addr from the subdev name, e.g. "gc2607 19-0037".
SUBDEV_NAME=$(cat /sys/class/video4linux/v4l-subdev*/name 2>/dev/null | grep -oE 'gc2607 [0-9]+-[0-9a-fA-F]+' | head -1)
if [[ -n "$SUBDEV_NAME" ]]; then
    I2C_DEV=${SUBDEV_NAME#gc2607 }   # e.g. 19-0037
    I2C_BUS=${I2C_DEV%%-*}
    I2C_ADDR=${I2C_DEV##*-}
fi
echo "sensor i2c: bus=${I2C_BUS:-?} addr=0x${I2C_ADDR:-?} (dev ${I2C_DEV:-?})"

mkdir -p "$OUTDIR"
rm -f "$OUTDIR"/*.jpg

systemctl stop "$UNIT" 2>/dev/null || true
sleep 1
trap 'systemctl start "$UNIT" 2>/dev/null || true' EXIT
capture () {
    local name="$1" props="$2"
    local last="$OUTDIR/$name-59.jpg"

    echo "=================================================================="
    echo "### $name   (icamerasrc $props)"
    echo "=================================================================="

    # Read back the driver controls and sensor registers mid-stream.
    (
        sleep 1.5
        echo "--- $name controls (mid-capture) ---"
        v4l2-ctl -d /dev/v4l-subdev6 --list-ctrls 2>&1 | grep -iE 'exposure|gain|blank|pixel|link'
        if [[ -n "${I2C_BUS:-}" && -n "${I2C_ADDR:-}" ]] && command -v i2ctransfer >/dev/null 2>&1; then
            echo "--- $name sensor regs: exp 0x0202 | again 0x02b3 | dgain 0x020c (hi lo) ---"
            i2ctransfer -y "$I2C_BUS" "w2@0x${I2C_ADDR}" 0x02 0x02 r2 2>&1
            i2ctransfer -y "$I2C_BUS" "w2@0x${I2C_ADDR}" 0x02 0xb3 r2 2>&1
            i2ctransfer -y "$I2C_BUS" "w2@0x${I2C_ADDR}" 0x02 0x0c r2 2>&1
        fi
    ) &

    # shellcheck disable=SC2086
    timeout 25 env cameraDebug=0x2 "$GST_LAUNCH" -q -e \
        icamerasrc device-name=gc2607-uf $props num-buffers=60 \
        ! 'video/x-raw,format=NV12,width=1920,height=1080,framerate=30/1' \
        ! videoconvert ! videoscale ! 'video/x-raw,width=640,height=360' \
        ! jpegenc ! multifilesink location="$OUTDIR/$name-%02d.jpg" \
        > "$OUTDIR/$name.log" 2>&1
    echo "gst exit: $?"
    wait 2>/dev/null

    echo "--- $name: HAL set/errors ---"
    grep -iE 'setExposure|setAnalogGains|setDigitalGains|failed|error|llp|fll' \
        "$OUTDIR/$name.log" | grep -viE 'onFrame|qbuf|dqbuf|processPending|returnBuffer|waitFree|aiqb file name' | tail -12
    echo "--- (full log: $OUTDIR/$name.log) ---"

    if [[ -f "$last" ]] && command -v identify >/dev/null 2>&1; then
        identify -format "$name: %wx%h mean=%[mean] (0..65535)\n" "$last"
    else
        ls -l "$OUTDIR/$name-"*.jpg 2>/dev/null | tail -3 || echo "no frames captured"
    fi
    echo
}

# Auto exposure first: no manual props.
capture "auto" "ae-mode=auto"

# Manual modes: repo defaults and progressively darker.
capture "manual-22000-g10" "ae-mode=manual exposure-time=22000 gain=10"
capture "manual-8000-g2"   "ae-mode=manual exposure-time=8000 gain=2"
capture "manual-2000-g0"   "ae-mode=manual exposure-time=2000 gain=0"

echo "JPEGs in $OUTDIR - inspect the last frame of each set."
echo "Auto should be a normal image (~10k-30k mean); a white frame is near 65535."
