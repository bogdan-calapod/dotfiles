#!/bin/bash

# Cap sketchybar's launchd log files so they can't grow unbounded.
#
# The Homebrew launchd plist (homebrew.mxcl.sketchybar.plist) redirects
# stdout/stderr to these files with no rotation, so a chatty error loop can
# balloon them to hundreds of MB (observed: 528MB out / 101MB err), which
# itself costs CPU + disk I/O on every redraw tick. This runs once at
# sketchybar startup (invoked from sketchybarrc) and trims each log to its
# last MAX_BYTES, preserving recent lines for debugging.

set -u

LOG_DIR="/opt/homebrew/var/log/sketchybar"
MAX_BYTES=$((2 * 1024 * 1024)) # keep last 2 MiB per log

cap_log() {
  local f="$1"
  [[ -f "$f" ]] || return 0

  local size
  size=$(stat -f %z "$f" 2>/dev/null || echo 0)
  [[ "$size" -le "$MAX_BYTES" ]] && return 0

  # Keep only the tail. Write to a temp file and move it back so the file
  # inode is replaced atomically; launchd's open fd keeps appending fine.
  local tmp="${f}.tmp.$$"
  if tail -c "$MAX_BYTES" "$f" > "$tmp" 2>/dev/null; then
    mv "$tmp" "$f" 2>/dev/null || { rm -f "$tmp"; : > "$f"; }
  else
    rm -f "$tmp"
    : > "$f" # fall back to a full truncate if tail fails
  fi
}

cap_log "$LOG_DIR/sketchybar.out.log"
cap_log "$LOG_DIR/sketchybar.err.log"

exit 0
