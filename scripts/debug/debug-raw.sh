#!/usr/bin/env bash
#
# debug-raw.sh - capture from the IPU6 ISYS raw node (no HAL/ISP) at two
# exposure values, to tell whether the SENSOR itself responds to exposure.
#
# Run:  sudo ./scripts/debug/debug-raw.sh
#
set -uo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Run as root:  sudo $0" >&2
    exit 1
fi

UNIT=v4l2-relayd-ipu6.service
OUTDIR="${GC2607_RAW_OUT:-/tmp/gc2607-raw}"
mkdir -p "$OUTDIR"

SENSOR_NAME=$(cat /sys/class/video4linux/v4l-subdev*/name 2>/dev/null | grep -oE 'gc2607 [0-9]+-[0-9a-fA-F]+' | head -1)
SUBDEV=$(grep -l "gc2607" /sys/class/video4linux/v4l-subdev*/name 2>/dev/null | head -1 | xargs dirname | xargs basename)

MEDIA=""
for m in /dev/media*; do
    if media-ctl -d "$m" -p 2>/dev/null | grep -q gc2607; then MEDIA=$m; break; fi
done

NODE=""
for v in /dev/video*; do
    if [[ "$(cat /sys/class/video4linux/$(basename "$v")/name 2>/dev/null)" == "Intel IPU6 ISYS Capture 0" ]]; then
        NODE=$v; break
    fi
done

echo "sensor=$SENSOR_NAME subdev=/dev/$SUBDEV media=$MEDIA capture=$NODE"
[[ -n "$SENSOR_NAME" && -n "$MEDIA" && -n "$NODE" ]] || { echo "could not locate entities" >&2; exit 1; }

systemctl stop "$UNIT" 2>/dev/null || true
sleep 1
trap 'systemctl start "$UNIT" 2>/dev/null || true' EXIT

echo '=== media topology (gc2607/csi/isys) ==='
media-ctl -d "$MEDIA" -p 2>/dev/null | grep -iE 'gc2607|CSI2 0|ISYS Capture 0|device node' | head -20

echo '=== configure graph ==='
media-ctl -d "$MEDIA" -l "\"$SENSOR_NAME\":0 -> \"Intel IPU6 CSI2 0\":0 [1]" 2>&1 || true
media-ctl -d "$MEDIA" -l "\"Intel IPU6 CSI2 0\":1 -> \"Intel IPU6 ISYS Capture 0\":0 [1]" 2>&1 || true
media-ctl -d "$MEDIA" -V "\"$SENSOR_NAME\":0 [fmt:SGRBG10_1X10/1920x1080]" 2>&1 || true
media-ctl -d "$MEDIA" -V "\"Intel IPU6 CSI2 0\":0 [fmt:SGRBG10_1X10/1920x1080]" 2>&1 || true
media-ctl -d "$MEDIA" -V "\"Intel IPU6 CSI2 0\":1 [fmt:SGRBG10_1X10/1920x1080]" 2>&1 || true

capture () {
    local name="$1" exp="$2"
    [[ -n "$exp" ]] && v4l2-ctl -d "/dev/$SUBDEV" --set-ctrl "exposure=$exp" 2>&1
    echo "--- $name: exposure=$exp ---"
    v4l2-ctl -d "$NODE" --set-fmt-video=width=1920,height=1080,pixelformat=BA10 2>&1
    timeout 10 v4l2-ctl -d "$NODE" --stream-mmap --stream-count=4 --stream-to="$OUTDIR/$name.raw" 2>&1 | tail -3
    ls -l "$OUTDIR/$name.raw" 2>/dev/null
    if [[ -f "$OUTDIR/$name.raw" ]]; then
        python3 - "$OUTDIR/$name.raw" <<'PY'
import sys, struct
d = open(sys.argv[1], 'rb').read()
# BA10 is 16-bit little-endian, 10 valid bits per pixel
n = len(d) // 2
vals = struct.unpack('<%dH' % n, d[:n*2])
print("pixels=%d mean=%.1f min=%d max=%d (0..1023)" % (n, sum(vals)/n, min(vals), max(vals)))
PY
    fi
    echo
}

capture "low"  66
capture "high" 1000
