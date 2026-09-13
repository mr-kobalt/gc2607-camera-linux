#!/usr/bin/env python3
"""Add the GalaxyCore GC2607 (GCTI2607) sensor entry and the HUAWEI VGHH-XX
upside-down-mount DMI quirk to a kernel ipu-bridge.c."""
import sys

path = sys.argv[1]
src = open(path).read()

if "GCTI2607" in src:
    print("ipu-bridge already patched")
    sys.exit(0)

anchor = '\tIPU_SENSOR_CONFIG("INT347E", 1, 319200000),\n'
if src.count(anchor) != 1:
    sys.exit(f"ERROR: sensor-table anchor not found exactly once ({src.count(anchor)})")
src = src.replace(
    anchor,
    anchor
    + "\t/* GalaxyCore GC2607 */\n"
    + '\tIPU_SENSOR_CONFIG("GCTI2607", 1, 336000000),\n',
)

terminator = "\t{} /* Terminating entry */\n};"
if src.count(terminator) != 1:
    sys.exit(f"ERROR: DMI-table terminator not found exactly once ({src.count(terminator)})")
src = src.replace(
    terminator,
    "\t{\n"
    "\t\t.matches = {\n"
    '\t\t\tDMI_EXACT_MATCH(DMI_SYS_VENDOR, "HUAWEI"),\n'
    '\t\t\tDMI_EXACT_MATCH(DMI_PRODUCT_NAME, "VGHH-XX"),\n'
    "\t\t},\n"
    '\t\t.driver_data = "GCTI2607",\n'
    "\t},\n"
    + terminator,
)

open(path, "w").write(src)
print("ipu-bridge patched")
