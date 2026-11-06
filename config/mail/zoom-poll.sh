#!/bin/sh
# zoom-poll.sh
# ------------------------------------------------------------------
# LaunchAgent entry point. Runs the Apple Mail poll that processes Zoom
# summary emails into Nextcloud tasks (via zoomnotesreader).
#
# Time gate (cheap, before touching Mail): no-op unless it's a weekday
# (Mon-Fri) AND the local hour is in [11:00, 23:00). Outside that window we
# exit 0 immediately so the agent stays a true no-op off-hours/weekends.
# ------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APPLESCRIPT="$SCRIPT_DIR/ZoomNotesPoll.applescript"

# %u: day of week, 1=Monday .. 7=Sunday. %H: hour 00-23.
dow=$(date +%u)
hour=$(date +%H)
# Strip any leading zero so "08" isn't read as octal in arithmetic.
hour=$((10#$hour))

# Weekend?
if [ "$dow" -gt 5 ]; then
  exit 0
fi

# Outside 11:00-23:00?
if [ "$hour" -lt 11 ] || [ "$hour" -ge 23 ]; then
  exit 0
fi

exec /usr/bin/osascript "$APPLESCRIPT"
