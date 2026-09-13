#!/usr/bin/env bash
# Hot-swap the out-of-tree gc2607 module for a quick test (no rebuild/reboot).
# Usage: sudo ./scripts/debug/hotswap-gc2607.sh [path/to/gc2607.ko]
set -uo pipefail

[[ "$(id -u)" -eq 0 ]] || { echo "run as root: sudo $0" >&2; exit 1; }
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
KO="${1:-$REPO/gc2607-kernel/gc2607.ko}"
[[ -f "$KO" ]] || { echo "missing module: $KO" >&2; exit 1; }

systemctl stop v4l2-relayd-ipu6.service 2>/dev/null || true
sleep 1

# Keep ipu_bridge/intel_ipu6 loaded: they own the software-node fwnode that
# gc2607_probe parses. Unloading ipu_bridge leaves stale pointers behind and
# crashes the probe on reload. Only the streaming layer + sensor are swapped.
modprobe -r intel_ipu6_isys 2>/dev/null || true
modprobe -r intel_ipu6_psys 2>/dev/null || true
modprobe -r gc2607 2>/dev/null || true

if grep -qw 'gc2607' <<<"$(lsmod)"; then
    echo "ERROR: gc2607 is still loaded; holders:" >&2
    ls /sys/module/gc2607/holders 2>/dev/null >&2
    exit 1
fi

for m in videodev v4l2-fwnode v4l2-async v4l2-cci mc mei; do
    echo "+ modprobe $m"
    modprobe "$m" || echo "  -> modprobe $m failed (rc=$?)"
done

echo "--- loaded media deps ---"
lsmod | grep -E 'v4l2|videodev|^mc ' || true

if ! grep -qw 'v4l2_cci' <<<"$(lsmod)"; then
    echo "ERROR: v4l2_cci is still not loaded" >&2
    exit 1
fi

insmod "$KO" || exit 1
modprobe intel_ipu6_isys || true
modprobe intel_ipu6_psys || true

echo "gc2607 hot-swapped; running raw capture"
bash "$REPO/scripts/debug/debug-raw.sh"
