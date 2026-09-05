#!/bin/bash

# Emit battery info for connected Bluetooth accessories.
#
# macOS exposes the required data across two commands:
#   - system_profiler SPBluetoothDataType : device name + minor type, but NO battery
#   - pmset -g accps                      : battery % + charge state, and often the
#                                           device NAME (some devices report blank)
#
# We correlate them by NAME when pmset provides one (reliable, order-independent),
# and fall back to positional pairing only for entries pmset leaves unnamed.
# Positional pairing was previously used for everything, which mismatched
# devices (e.g. mouse/headset swapped) whenever the two lists were ordered
# differently.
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


def norm(s: str) -> str:
    # Normalize a device name for matching: drop non-alphanumerics, lowercase.
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


def connected_devices():
    """Ordered list of {name, type} for connected accessories (system_profiler)."""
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
        for name, info in entry.items():
            minor = info.get("device_minorType", "") if isinstance(info, dict) else ""
            out.append({"name": name, "type": minor_to_type(minor)})
    return out


def accessory_batteries():
    """Ordered list of {name, level, charging} for non-internal accessories (pmset)."""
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
        # pmset accps lines look like: " -DeviceName (id=NNN)\t50%; ..."
        # Extract the name between the leading "-" and " (id=".
        name = ""
        nm = re.search(r"-(.*?)\s*\(id=", line)
        if nm:
            name = nm.group(1).strip()
        out.append({"name": name, "level": level, "charging": charging})
    return out


devices = connected_devices()
batts = accessory_batteries()

# 1) Match by normalized name where pmset provided one.
used_batt = [False] * len(batts)
results = [None] * len(devices)  # aligned to `devices`

for di, dev in enumerate(devices):
    dn = norm(dev["name"])
    if not dn:
        continue
    for bi, b in enumerate(batts):
        if used_batt[bi]:
            continue
        bn = norm(b["name"])
        if bn and (bn == dn or bn in dn or dn in bn):
            results[di] = b
            used_batt[bi] = True
            break

# 2) Positional fallback for any device still unmatched, using leftover
#    (unnamed / unmatched) battery entries in order.
leftover = [b for bi, b in enumerate(batts) if not used_batt[bi]]
li = 0
for di, dev in enumerate(devices):
    if results[di] is None and li < len(leftover):
        results[di] = leftover[li]
        li += 1

lines = []
for di, dev in enumerate(devices):
    b = results[di]
    if b is None:
        continue
    lines.append(f"{dev['type']}:{b['level']}:{1 if b['charging'] else 0}")

print(";".join(lines))
PY
