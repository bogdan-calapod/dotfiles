#!/usr/bin/env sh
# Re-orient workspace root layout(s) based on the host monitor.
#
# Usage:
#   relayout-for-monitor.sh           # focused workspace only (post-move)
#   relayout-for-monitor.sh --all     # every non-empty workspace (post hot-plug)

set -eu

VERTICAL_MONITOR_PATTERN='VG27WQ'

apply_for_workspace() {
  ws="$1"

  # Pull monitor + current root layout in one call.
  meta=$(aerospace list-workspaces --monitor all \
            --format '%{workspace}|%{monitor-name}|%{workspace-root-container-layout}' \
         | awk -F'|' -v ws="$ws" '$1 == ws { print $2 "|" $3; exit }')
  [ -z "$meta" ] && return 0

  mon=${meta%%|*}
  cur=${meta##*|}

  case "$mon" in
    *"$VERTICAL_MONITOR_PATTERN"*) want='v_tiles' ;;
    *)                              want='h_tiles' ;;
  esac

  [ "$cur" = "$want" ] && return 0

  win_id=$(aerospace list-windows --workspace "$ws" --format '%{window-id}' | head -1)
  [ -z "$win_id" ] && return 0

  aerospace flatten-workspace-tree --workspace "$ws"
  aerospace layout --window-id "$win_id" "$want"
}

if [ "${1:-}" = "--all" ]; then
  aerospace list-workspaces --monitor all --empty no --format '%{workspace}' | while read -r ws; do
    apply_for_workspace "$ws"
  done
else
  ws=$(aerospace list-workspaces --focused --format '%{workspace}')
  apply_for_workspace "$ws"
fi
