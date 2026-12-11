#!/usr/bin/env python3
"""Print cached Outlook events that haven't ended yet, for the calendar item.

Reads the cache written by outlook_pull.sh (no network). Output: an optional
"!STATE EPOCH" line with the last manual refresh's status (from
outlook_refresh.sh), a "#FETCHED_AT" line (epoch of the last successful homelab
sync), then one event per line, sorted by start; the title is last because it
may contain '|':

    START_EPOCH|END_EPOCH|JOIN_URL|TITLE

JOIN_URL is a zoommtg:// link (opens the Zoom app directly) or empty.
All-day events are skipped. Prints nothing if the cache is missing.
"""

import json
import os
import re
import time
import unicodedata
from urllib.parse import parse_qs, urlparse

CACHE_FILE = os.path.expanduser("~/.cache/sketchybar/outlook_events.json")
STATUS_FILE = os.path.expanduser("~/.cache/sketchybar/outlook_refresh.status")
HORIZON = 36 * 3600


def zoom_app_url(url):
    if not url:
        return ""
    u = urlparse(url)
    m = re.match(r"^/j/(\d+)", u.path)
    if not m:
        return url
    link = f"zoommtg://{u.netloc}/join?action=join&confno={m.group(1)}"
    pwd = parse_qs(u.query).get("pwd")
    if pwd:
        link += f"&pwd={pwd[0]}"
    return link


def clean_title(title):
    """Collapse whitespace and drop a leading emoji/symbol prefix ("🤝 121 ...")."""
    title = " ".join(title.split())
    i = 0
    while i < len(title) and (
        title[i].isspace()
        or unicodedata.category(title[i]).startswith("S")
        or title[i] in "\ufe0f\u200d"
    ):
        i += 1
    return title[i:] or title


def main():
    try:
        with open(STATUS_FILE) as f:
            state, stamp = f.read().split()
        print(f"!{state} {int(stamp)}")
    except (OSError, ValueError):
        pass
    try:
        with open(CACHE_FILE) as f:
            data = json.load(f)
    except (OSError, ValueError):
        return
    events = data.get("events", [])
    print(f"#{int(data.get('fetched_at') or 0)}")
    now = time.time()
    for e in events:
        if e.get("all_day") or e["end"] <= now or e["start"] > now + HORIZON:
            continue
        title = clean_title(e.get("title") or "")
        print(f"{e['start']}|{e['end']}|{zoom_app_url(e.get('url'))}|{title}")


if __name__ == "__main__":
    main()
