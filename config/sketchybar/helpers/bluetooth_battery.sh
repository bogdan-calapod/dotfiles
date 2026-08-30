#!/bin/bash

# Emit battery info for connected Bluetooth accessories.
#
# macOS exposes the required data across two commands that share no direct key:
#   - system_profiler SPBluetoothDataType : device name + minor type, but NO battery
#   - pmset -g accps                      : battery % + charge state, but only a numeric id
#
# Both list the SAME set of connected accessories, so we correlate them by
# position (order). This is exact for a single accessory and best-effort for
# multiple (macOS provides no shared key to disambiguate further).
#
# Output: one device per line, fields ':'-separated, lines ';'-joined:
#   TYPE:LEVEL:CHARGING
# where TYPE in {headset,mouse,keyboard,speaker,trackpad,phone,generic},
#       LEVEL is 0-100, CHARGING is 1 (charging) or 0 (discharging).
# Empty output means no connected accessory reports battery.

python3 - <<'PY'
import json
import re
import subprocess


def minor_to_type(minor: str) -> str:
    m = (minor or "").lower()
    if "headset" in m or "headphone" in m or "earbud" in m:
        return "headset"
    if "trackpad" in m:
        return "trackpad"
    if "mouse" in m:
        return "mouse"
    if "keyboard" in m:
        return "keyboard"
    if "speaker" in m:
        return "speaker"
    if "phone" in m:
        return "phone"
    return "generic"


def connected_devices():
    """Ordered list of (type,) for connected accessories from system_profiler."""
    try:
        raw = subprocess.run(
            ["system_profiler", "-json", "SPBluetoothDataType"],
            capture_output=True, text=True, timeout=10,
        ).stdout
        data = json.loads(raw)
    except Exception:
        return []

    def find_connected(obj):
        if isinstance(obj, dict):
            for k, v in obj.items():
                if k == "device_connected" and isinstance(v, list):
                    return v
                r = find_connected(v)
                if r is not None:
                    return r
        elif isinstance(obj, list):
            for x in obj:
                r = find_connected(x)
                if r is not None:
                    return r
        return None

    devices = find_connected(data) or []
    out = []
    for entry in devices:
        if not isinstance(entry, dict):
            continue
        for _name, info in entry.items():
            minor = info.get("device_minorType", "") if isinstance(info, dict) else ""
            out.append(minor_to_type(minor))
    return out


def accessory_batteries():
    """Ordered list of (level:int, charging:bool) for non-internal accessories."""
    try:
        raw = subprocess.run(
            ["pmset", "-g", "accps"], capture_output=True, text=True, timeout=10,
        ).stdout
    except Exception:
        return []

    out = []
    for line in raw.splitlines():
        if "InternalBattery" in line:
            continue
        m = re.search(r"(\d{1,3})%", line)
        if not m:
            continue
        level = min(int(m.group(1)), 100)
        charging = "discharging" not in line.lower()
        out.append((level, charging))
    return out


types = connected_devices()
batts = accessory_batteries()

# Pair by index; only emit as many as both lists agree on.
lines = []
for i in range(min(len(types), len(batts))):
    dtype = types[i]
    level, charging = batts[i]
    lines.append(f"{dtype}:{level}:{1 if charging else 0}")

print(";".join(lines))
PY
