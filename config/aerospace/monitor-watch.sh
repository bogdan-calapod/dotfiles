#!/usr/bin/env sh
# Detect monitor topology changes and react to them.
#
# Two independent checks run on each invocation, each with its own state file:
#   * monitor set changed      -> re-orient all workspaces
#   * display geometry changed -> tell sketchybar to re-evaluate which monitors
#                                 show the spaces widget
#
# They are kept separate on purpose: the geometry check is deliberately more
# sensitive (it also fires on rotation and resolution changes), and we don't
# want that to start triggering workspace relayouts.
#
# Invoked by a LaunchAgent on a short interval; each invocation is cheap
# (one `aerospace list-monitors`, one `sketchybar --query`, two state diffs).

set -eu

MONITOR_STATE_FILE="${TMPDIR:-/tmp}/aerospace-monitors.state"
GEOMETRY_STATE_FILE="${TMPDIR:-/tmp}/aerospace-monitor-geometry.state"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Bail out silently if aerospace isn't running yet (e.g. early after login).
aerospace list-monitors --count >/dev/null 2>&1 || exit 0

# --- Monitor set: re-orient workspaces ---------------------------------------

current=$(aerospace list-monitors --format '%{monitor-name}' | sort | tr '\n' '|')
prev=$(cat "$MONITOR_STATE_FILE" 2>/dev/null || true)

if [ "$current" != "$prev" ]; then
  printf '%s' "$current" > "$MONITOR_STATE_FILE"

  # Skip the first run (no prior state) to avoid clobbering layouts on boot.
  if [ -n "$prev" ]; then
    "$SCRIPT_DIR/relayout-for-monitor.sh" --all
  fi
fi

# --- Display geometry: refresh the sketchybar spaces widget ------------------

# Ask sketchybar for its own display list rather than deriving geometry from
# displayplacer or system_profiler. It reports the arrangement ids that the
# `display=` property actually indexes, plus each frame, so this diff fires on
# connect, disconnect, rotation and resolution changes alike.
#
# An empty result means sketchybar isn't reachable; skip rather than storing an
# empty state, so we don't fire a spurious trigger once it comes back.
geometry=$(sketchybar --query displays 2>/dev/null | tr -d ' \t\n' || true)

if [ -n "$geometry" ]; then
  prev_geometry=$(cat "$GEOMETRY_STATE_FILE" 2>/dev/null || true)

  if [ "$geometry" != "$prev_geometry" ]; then
    printf '%s' "$geometry" > "$GEOMETRY_STATE_FILE"

    # Same first-run skip: sketchybar reads geometry itself during config load.
    if [ -n "$prev_geometry" ]; then
      sketchybar --trigger monitor_change >/dev/null 2>&1 || true
    fi
  fi
fi
