#!/usr/bin/env sh
# Detect monitor topology changes and re-orient all workspaces.
# Invoked by a LaunchAgent on a short interval; each invocation is cheap
# (one `aerospace list-monitors` call + a state-file diff).

set -eu

STATE_FILE="${TMPDIR:-/tmp}/aerospace-monitors.state"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Bail out silently if aerospace isn't running yet (e.g. early after login).
aerospace list-monitors --count >/dev/null 2>&1 || exit 0

current=$(aerospace list-monitors --format '%{monitor-name}' | sort | tr '\n' '|')
prev=$(cat "$STATE_FILE" 2>/dev/null || true)

if [ "$current" = "$prev" ]; then
  exit 0
fi

printf '%s' "$current" > "$STATE_FILE"

# Skip the first run (no prior state) to avoid clobbering layouts on boot.
[ -z "$prev" ] && exit 0

"$SCRIPT_DIR/relayout-for-monitor.sh" --all
