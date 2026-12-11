#!/bin/bash
# Ask the homelab outlook-sync container to sync now, then wait for the fresh
# JSON to reach Nextcloud and pull it.
#
# The SSH key is authorized on the Proxmox host with a forced command that can
# only start the sync (see homelab/outlook-sync/deploy.sh --trigger-key).
#
# Progress goes to a status file ("running|ok|failed EPOCH") that
# outlook_events.py passes on to the calendar item, so the bar never depends on
# a callback from this long-running script. calendar.lua starts it detached.
#
# Exit codes: 0 fresh data pulled, 1 timed out waiting, 2 trigger failed.

HELPERS="$(cd "$(dirname "$0")" && pwd)"
CACHE_DIR="$HOME/.cache/sketchybar"
CACHE="$CACHE_DIR/outlook_events.json"
STATUS="$CACHE_DIR/outlook_refresh.status"
HOST="root@192.168.1.189"
KEY="$HOME/.ssh/outlook_sync_trigger"

mkdir -p "$CACHE_DIR"
status() { printf '%s %s\n' "$1" "$(date +%s)" >"$STATUS"; }

fetched_at() {
	/usr/bin/python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["fetched_at"]))' \
		"$CACHE" 2>/dev/null || echo 0
}

status running

# Catch up with whatever Nextcloud already has first, so only data from the
# sync triggered below counts as fresh.
"$HELPERS/outlook_pull.sh" >/dev/null 2>&1
before="$(fetched_at)"
if ! ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
	-o StrictHostKeyChecking=accept-new "$HOST" </dev/null >/dev/null 2>&1; then
	status failed
	exit 2
fi

# A sync takes ~15-30s; poll for up to 2 minutes.
for _ in $(seq 24); do
	sleep 5
	"$HELPERS/outlook_pull.sh" >/dev/null 2>&1
	if [ "$(fetched_at)" -gt "$before" ]; then
		status ok
		exit 0
	fi
done
status failed
exit 1
