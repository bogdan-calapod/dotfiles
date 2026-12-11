#!/bin/bash
# Pull the work (Outlook) events JSON that the homelab outlook-sync container
# uploads to Nextcloud (see homelab/outlook-sync), into the cache read by
# outlook_events.py. The previous cache is kept if the download fails or isn't
# valid JSON, so the bar keeps working offline.

URL="https://nextcloud.noahbox.org/remote.php/dav/files/ryder/outlook-sync/outlook_events.json"
CACHE_DIR="$HOME/.cache/sketchybar"
CACHE="$CACHE_DIR/outlook_events.json"

mkdir -p "$CACHE_DIR"
pw="$(security find-generic-password -a ryder -s nextcloud-outlook-sync -w 2>/dev/null)" || exit 1
tmp="$(mktemp "$CACHE_DIR/outlook_events.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

curl -fsS --max-time 15 -u "ryder:$pw" -o "$tmp" "$URL" || exit 1
/usr/bin/python3 -c 'import json,sys; json.load(open(sys.argv[1]))["events"]' "$tmp" 2>/dev/null || exit 1
mv "$tmp" "$CACHE"
