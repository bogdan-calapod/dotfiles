#!/usr/bin/env python3
"""Sync the PDQ (work Outlook) calendar into Nextcloud.

The company mailbox is only reachable through the claude.ai Microsoft 365
connector, so this drives a headless Claude Code run (logged in with the
claude.ai subscription) whose only job is to call the connector's
`outlook_calendar_search` tool. The raw tool result is read from the
stream-json output (or the file Claude Code spills large results into), so the
model never reads or reformats the events.

Each successful run:
  1. mirrors the events into a dedicated Nextcloud CalDAV calendar ("PDQ"),
     for Calendar.app / icalbuddy / the phone (DAVx5);
  2. uploads outlook_events.json to Nextcloud files, which the Mac's sketchybar
     calendar item pulls (it needs the join links and exact times).

On failure nothing remote is touched; after ALERT_AFTER consecutive failures an
ntfy alert is sent (repeated every ALERT_REPEAT failures), plus a "recovered"
message once it works again.

Configuration comes from the environment (see outlook-sync.env.example).

Usage: outlook_sync.py [--days N] [--cleanup-days N]
  --days N          fetch N days starting today (default DAYS_AHEAD, 2)
  --cleanup-days N  also delete mirrored events that ended more than N days ago

Runs are serialized with a lock, so the 2-day and 14-day timers never overlap.
"""

import fcntl
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from base64 import b64encode
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import caldav

ENV = os.environ
HOME = os.path.expanduser("~")
STATE_DIR = ENV.get("STATE_DIR", os.path.join(HOME, ".local", "state", "outlook-sync"))
WORK_DIR = os.path.join(STATE_DIR, "claude-run")
CACHE_FILE = os.path.join(STATE_DIR, "outlook_events.json")
FAIL_FILE = os.path.join(STATE_DIR, "failures")
CLAUDE_BIN = ENV.get("CLAUDE_BIN", os.path.join(HOME, ".local", "bin", "claude"))
CLAUDE_CONFIG_DIR = ENV.get("CLAUDE_CONFIG_DIR", os.path.join(HOME, ".claude-ai"))

NC_URL = ENV.get("NEXTCLOUD_URL", "").rstrip("/")
NC_USER = ENV.get("NEXTCLOUD_USER", "")
NC_PASSWORD = ENV.get("NEXTCLOUD_PASSWORD", "")
CALENDAR_NAME = ENV.get("CALENDAR_NAME", "PDQ")
CALENDAR_ID = ENV.get("CALENDAR_ID", "pdq")
JSON_REMOTE_DIR = ENV.get("JSON_REMOTE_DIR", "outlook-sync")
NTFY_URL = ENV.get("NTFY_URL", "")
LOCAL_TZ = ZoneInfo(ENV.get("LOCAL_TZ", "Europe/Bucharest"))

TOOL = "mcp__claude_ai_Microsoft_365__outlook_calendar_search"
PAGE_LIMIT = 25  # the connector rejects anything above 25
MAX_PAGES = 12  # 25 events per page; enough for the 14-day run
# Model per attempt at a page: Haiku is enough almost always; Sonnet is the
# last resort when Haiku keeps fumbling the call.
PAGE_MODELS = ["haiku", "haiku", "sonnet"]
# Days to fetch, starting today; overridden by --days. Two tiers run: a frequent
# 2-day sync (bar, near-term) and a slower 14-day one (phone calendar).
DAYS_AHEAD = int(ENV.get("DAYS_AHEAD", "2"))
# With --cleanup-days N, mirrored events that ended more than N days ago are
# removed from the calendar.
CLEANUP_DAYS = 0
ALERT_AFTER = 2
ALERT_REPEAT = 12  # ~6h at a 30 minute interval
UID_PREFIX = "outlook-mirror-"

# Outlook reports times in the mailbox's Windows time zone name.
WINDOWS_TZ = {
    "GTB Standard Time": "Europe/Bucharest",
    "E. Europe Standard Time": "Europe/Chisinau",
    "FLE Standard Time": "Europe/Kiev",
    "GMT Standard Time": "Europe/London",
    "W. Europe Standard Time": "Europe/Berlin",
    "Romance Standard Time": "Europe/Paris",
    "Central Europe Standard Time": "Europe/Budapest",
    "Eastern Standard Time": "America/New_York",
    "Central Standard Time": "America/Chicago",
    "Mountain Standard Time": "America/Denver",
    "US Mountain Standard Time": "America/Phoenix",
    "Pacific Standard Time": "America/Los_Angeles",
    "UTC": "UTC",
    "Coordinated Universal Time": "UTC",
}

ZOOM_RE = re.compile(r"https://[\w.-]*zoom\.us/(?:j|my|w)/[^\s<>\"')]+")
SPILL_RE = re.compile(r"saved to (\S+\.txt)")
AUTH_ERROR_RE = re.compile(
    r"\b401\b|authenticat|/login|not logged in|oauth|token (has )?expired|invalid api key",
    re.IGNORECASE,
)
# Microsoft refusing the connector (e.g. AADSTS53009 when the connector was
# re-signed-in from a phone and hit the Intune app protection policy), or the
# connector's Microsoft sign-in having lapsed. Retrying can't fix these.
MS_ACCESS_ERROR_RE = re.compile(
    r"AADSTS\d+|invalid_grant|connector\b.{0,80}\b(sign(ed)?[ -]in|reconnect|refused)",
    re.IGNORECASE,
)


def log(msg):
    print(f"[outlook-sync] {msg}", file=sys.stderr, flush=True)


# --- Outlook fetch (headless Claude Code) ------------------------------------


def to_epoch(dt_obj):
    if not dt_obj or not dt_obj.get("dateTime"):
        return None
    raw = re.sub(r"(\.\d{6})\d*", r"\1", dt_obj["dateTime"])
    naive = datetime.fromisoformat(raw)
    tz_name = dt_obj.get("timeZone") or "UTC"
    try:
        tz = ZoneInfo(WINDOWS_TZ.get(tz_name, tz_name))
    except Exception:
        tz = timezone.utc
    return int(naive.replace(tzinfo=tz).timestamp())


def zoom_url(event):
    for field in ("location", "summary"):
        val = event.get(field)
        if isinstance(val, dict):
            val = val.get("displayName") or json.dumps(val)
        if isinstance(val, str):
            m = ZOOM_RE.search(val)
            if m:
                return m.group(0)
    return None


def run_page(offset, model):
    today = datetime.now(LOCAL_TZ).date()
    args = {
        "query": "*",
        "afterDateTime": today.isoformat(),
        "beforeDateTime": (today + timedelta(days=DAYS_AHEAD)).isoformat(),
        "order": "oldest",
        "limit": PAGE_LIMIT,
    }
    if offset:
        args["offset"] = offset
    # Connector tools are loaded on demand, so have the model load the schema
    # first; otherwise it guesses types (e.g. limit as a string) and the call
    # fails validation.
    prompt = (
        f"First load the tool schema with ToolSearch using the query "
        f"'select:{TOOL}'. Then call {TOOL} with exactly these arguments, "
        f"keeping numbers as JSON numbers (not strings): {json.dumps(args)}. "
        "If that call fails with an input validation error, fix the argument "
        "types and call it again, at most twice. Do not call any other tool and "
        "do not read any file. After a successful call, reply with only: OK"
    )
    env = dict(ENV)
    env.pop("ANTHROPIC_API_KEY", None)
    env.pop("NEXTCLOUD_PASSWORD", None)
    env["CLAUDE_CONFIG_DIR"] = CLAUDE_CONFIG_DIR

    os.makedirs(WORK_DIR, exist_ok=True)
    try:
        return parse_page(subprocess.run(
            [
                CLAUDE_BIN, "-p",
                "--model", model,
                "--output-format", "stream-json", "--verbose",
                "--allowedTools", f"ToolSearch,{TOOL}",
                "--disallowedTools", "Bash,Read,Write,Edit,Glob,Grep,WebFetch,WebSearch,Task",
                "--", prompt,
            ],
            cwd=WORK_DIR, env=env, capture_output=True, text=True, timeout=180,
        ))
    finally:
        # Drop the session transcript and spilled tool results of this run.
        for d in glob.glob(os.path.join(CLAUDE_CONFIG_DIR, "projects", "*-claude-run")):
            shutil.rmtree(d, ignore_errors=True)


def parse_page(proc):
    if proc.returncode != 0:
        detail = (proc.stderr.strip() or proc.stdout.strip())[-300:]
        raise RuntimeError(f"claude exited {proc.returncode}: {detail}")

    # The model may retry after a failed call, so keep the last successful
    # result and only report errors when no call succeeded.
    our_ids, blocks, final, errors = set(), None, "", []
    for line in proc.stdout.splitlines():
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        if msg.get("type") == "result":
            final = str(msg.get("result") or "")
        content = (msg.get("message") or {}).get("content")
        if not isinstance(content, list):
            continue
        for c in content:
            if c.get("type") == "tool_use" and c.get("name") == TOOL:
                our_ids.add(c.get("id"))
            elif c.get("type") == "tool_result" and c.get("tool_use_id") in our_ids:
                res = c.get("content")
                if isinstance(res, list):
                    blocks = res
                elif isinstance(res, str):
                    m = SPILL_RE.search(res)
                    if not m:
                        errors.append(res)
                        continue
                    with open(m.group(1)) as f:
                        blocks = json.load(f)
    if blocks is None:
        if errors:
            raise RuntimeError(f"tool error: {errors[-1][:300]}")
        raise RuntimeError(f"no tool result in claude output (model said: {final[:200]!r})")

    events, meta = [], {}
    for b in blocks:
        text = b.get("text") if isinstance(b, dict) else None
        if not text:
            continue
        try:
            obj = json.loads(text)
        except json.JSONDecodeError:
            continue
        if "subject" in obj or "start" in obj:
            events.append(obj)
        elif "moreResults" in obj:
            meta = obj
    return events, meta


def run_page_with_retry(offset):
    """The model occasionally fumbles the call; retry before failing the run."""
    for attempt, model in enumerate(PAGE_MODELS, start=1):
        try:
            result = run_page(offset, model)
            if attempt > 1:
                log(f"page at offset {offset} succeeded on attempt {attempt} ({model})")
            return result
        except Exception as exc:
            if attempt == len(PAGE_MODELS) or is_ms_access_error(exc) or is_auth_error(exc):
                raise
            log(f"page at offset {offset} failed on attempt {attempt} ({model}), "
                f"retrying with {PAGE_MODELS[attempt]}: {str(exc)[:200]}")
            time.sleep(5)


def is_auth_error(exc):
    return bool(AUTH_ERROR_RE.search(str(exc)))


def is_ms_access_error(exc):
    return bool(MS_ACCESS_ERROR_RE.search(str(exc)))


def fetch_events():
    raw, offset = [], 0
    for _ in range(MAX_PAGES):
        events, meta = run_page_with_retry(offset)
        raw.extend(events)
        if not meta.get("moreResults") or not meta.get("nextOffset"):
            break
        offset = meta["nextOffset"]

    out, seen = [], set()
    for e in raw:
        key = e.get("id") or (e.get("subject"), json.dumps(e.get("start")))
        if key in seen or e.get("isCancelled"):
            continue
        seen.add(key)
        start, end = to_epoch(e.get("start")), to_epoch(e.get("end"))
        if start is None or end is None:
            continue
        out.append({
            "id": e.get("id") or f"{e.get('subject')}@{start}",
            "title": (e.get("subject") or "").strip(),
            "start": start,
            "end": end,
            "all_day": bool(e.get("isAllDay")),
            "show_as": e.get("showAs"),
            "url": zoom_url(e),
            "web_link": e.get("webLink"),
        })
    out.sort(key=lambda x: x["start"])

    # The span the search fully covers; the mirror only deletes inside it.
    midnight = datetime.combine(datetime.now(LOCAL_TZ).date(), datetime.min.time(), LOCAL_TZ)
    window = [int(midnight.timestamp()), int((midnight + timedelta(days=DAYS_AHEAD)).timestamp())]
    return {"fetched_at": int(time.time()), "window": window, "events": out}


# --- CalDAV mirror ------------------------------------------------------------


def ics_escape(text):
    return (
        text.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,").replace("\n", "\\n")
    )


def ics_fold(line):
    """Fold a content line to 75 octets, as RFC 5545 requires."""
    data = line.encode()
    if len(data) <= 75:
        return line
    parts, chunk = [], b""
    for ch in line:
        enc = ch.encode()
        if len(chunk) + len(enc) > (75 if not parts else 74):
            parts.append(chunk.decode())
            chunk = b""
        chunk += enc
    parts.append(chunk.decode())
    return "\r\n ".join(parts)


def utc_stamp(epoch):
    return datetime.fromtimestamp(epoch, timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def local_date(epoch):
    return datetime.fromtimestamp(epoch, LOCAL_TZ).strftime("%Y%m%d")


def event_uid(e):
    return UID_PREFIX + hashlib.sha256(e["id"].encode()).hexdigest()[:24]


def build_ics(e):
    """Return (uid, content hash, iCalendar text) for a cached event."""
    uid = event_uid(e)
    props = []
    if e["all_day"]:
        # Outlook's all-day end is the next midnight, same as iCalendar's
        # exclusive DTEND for VALUE=DATE.
        props.append(f"DTSTART;VALUE=DATE:{local_date(e['start'])}")
        props.append(f"DTEND;VALUE=DATE:{local_date(e['end'])}")
    else:
        props.append(f"DTSTART:{utc_stamp(e['start'])}")
        props.append(f"DTEND:{utc_stamp(e['end'])}")
    props.append(f"SUMMARY:{ics_escape(e['title'])}")
    desc = []
    if e.get("url"):
        props.append(f"URL:{e['url']}")
        props.append(f"LOCATION:{ics_escape(e['url'])}")
        desc.append(f"Join: {e['url']}")
    if e.get("web_link"):
        desc.append(f"Outlook: {e['web_link']}")
    if desc:
        props.append(f"DESCRIPTION:{ics_escape(chr(10).join(desc))}")
    show_as = (e.get("show_as") or "busy").lower()
    props.append("TRANSP:" + ("TRANSPARENT" if show_as == "free" else "OPAQUE"))
    if show_as == "tentative":
        props.append("STATUS:TENTATIVE")

    digest = hashlib.sha256("\n".join(props).encode()).hexdigest()[:16]
    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//noahbox//outlook-sync//EN",
        "BEGIN:VEVENT",
        f"UID:{uid}",
        f"DTSTAMP:{utc_stamp(time.time())}",
        *props,
        f"X-OUTLOOK-SYNC-HASH:{digest}",
        "END:VEVENT",
        "END:VCALENDAR",
    ]
    return uid, digest, "\r\n".join(ics_fold(l) for l in lines) + "\r\n"


def get_calendar(principal):
    for cal in principal.calendars():
        if cal.name == CALENDAR_NAME:
            return cal
    log(f"creating calendar {CALENDAR_NAME!r}")
    return principal.make_calendar(name=CALENDAR_NAME, cal_id=CALENDAR_ID)


def mirror(data):
    client = caldav.DAVClient(url=f"{NC_URL}/remote.php/dav", username=NC_USER, password=NC_PASSWORD)
    cal = get_calendar(client.principal())

    events = data["events"]
    w_start = datetime.fromtimestamp(data["window"][0], timezone.utc)
    w_end = datetime.fromtimestamp(data["window"][1], timezone.utc)
    r_start = min([w_start] + [datetime.fromtimestamp(e["start"], timezone.utc) for e in events])
    r_end = max([w_end] + [datetime.fromtimestamp(e["end"], timezone.utc) for e in events])

    existing, duplicates = {}, []
    for obj in cal.search(start=r_start, end=r_end, event=True, expand=False):
        comp = obj.icalendar_component
        uid = str(comp.get("uid", ""))
        if not uid.startswith(UID_PREFIX):
            continue
        if uid in existing:
            duplicates.append(obj)
        else:
            existing[uid] = (obj, str(comp.get("x-outlook-sync-hash", "")), comp.get("dtstart").dt)

    created = updated = deleted = 0
    wanted = set()
    for e in events:
        uid, digest, ics = build_ics(e)
        wanted.add(uid)
        current = existing.get(uid)
        if current and current[1] == digest:
            continue
        if current:
            current[0].data = ics
            current[0].save()
            updated += 1
        else:
            cal.save_event(ics)
            created += 1

    def starts_in_window(dt):
        if not isinstance(dt, datetime):  # all-day: a date
            dt = datetime.combine(dt, datetime.min.time(), LOCAL_TZ)
        return w_start <= dt.astimezone(timezone.utc) < w_end

    for uid, (obj, _, dtstart) in existing.items():
        if uid not in wanted and starts_in_window(dtstart):
            obj.delete()
            deleted += 1
    for obj in duplicates:
        obj.delete()
        deleted += 1
    log(f"mirror: created {created}, updated {updated}, deleted {deleted}")
    if CLEANUP_DAYS:
        cleanup(cal)


def cleanup(cal):
    """Delete mirrored events that ended more than CLEANUP_DAYS days ago."""
    cutoff = datetime.now(timezone.utc) - timedelta(days=CLEANUP_DAYS)
    removed = 0
    for obj in cal.search(start=cutoff - timedelta(days=3650), end=cutoff, event=True, expand=False):
        comp = obj.icalendar_component
        if not str(comp.get("uid", "")).startswith(UID_PREFIX):
            continue
        end = comp.get("dtend").dt if comp.get("dtend") else comp.get("dtstart").dt
        if not isinstance(end, datetime):  # all-day: a date
            end = datetime.combine(end, datetime.min.time(), LOCAL_TZ)
        if end.astimezone(timezone.utc) < cutoff:
            obj.delete()
            removed += 1
    log(f"cleanup: removed {removed} events older than {CLEANUP_DAYS} days")


# --- JSON upload for the Mac bar ---------------------------------------------


def webdav(method, path, body=None):
    url = f"{NC_URL}/remote.php/dav/files/{NC_USER}/{path}"
    req = urllib.request.Request(url, data=body, method=method)
    token = b64encode(f"{NC_USER}:{NC_PASSWORD}".encode()).decode()
    req.add_header("Authorization", f"Basic {token}")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status
    except urllib.error.HTTPError as err:
        if method == "MKCOL" and err.code == 405:  # already exists
            return err.code
        raise


def upload(data):
    webdav("MKCOL", JSON_REMOTE_DIR)
    body = json.dumps(data, ensure_ascii=False).encode()
    webdav("PUT", f"{JSON_REMOTE_DIR}/outlook_events.json", body)


# --- alerts -------------------------------------------------------------------


def ntfy(title, message, priority="default", tags="calendar"):
    if not NTFY_URL:
        return
    req = urllib.request.Request(NTFY_URL, data=message.encode(), method="POST")
    req.add_header("Title", title)
    req.add_header("Priority", priority)
    req.add_header("Tags", tags)
    try:
        urllib.request.urlopen(req, timeout=15).close()
    except Exception as exc:
        log(f"ntfy failed: {exc}")


def read_failures():
    try:
        with open(FAIL_FILE) as f:
            return int(f.read().strip() or 0)
    except (OSError, ValueError):
        return 0


def write_failures(n):
    with open(FAIL_FILE, "w") as f:
        f.write(str(n))


def parse_args(argv):
    global DAYS_AHEAD, CLEANUP_DAYS, FAIL_FILE
    args = iter(argv)
    for arg in args:
        if arg == "--days":
            DAYS_AHEAD = int(next(args))
        elif arg == "--cleanup-days":
            CLEANUP_DAYS = int(next(args))
        else:
            raise SystemExit(f"unknown argument: {arg}")
    # Separate failure counters, so one tier's outage doesn't reset the other's.
    if DAYS_AHEAD != 2:
        FAIL_FILE = os.path.join(STATE_DIR, f"failures-{DAYS_AHEAD}d")


def main():
    parse_args(sys.argv[1:])
    for name in ("NEXTCLOUD_URL", "NEXTCLOUD_USER", "NEXTCLOUD_PASSWORD"):
        if not ENV.get(name):
            log(f"missing {name}")
            return 2
    os.makedirs(STATE_DIR, exist_ok=True)
    # One run at a time: both tiers share the Claude work dir and the calendar.
    lock = open(os.path.join(STATE_DIR, "run.lock"), "w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    failures = read_failures()
    try:
        data = fetch_events()
        log(f"fetched {len(data['events'])} events ({DAYS_AHEAD} days)")
        tmp = CACHE_FILE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(tmp, CACHE_FILE)
        upload(data)
        mirror(data)
    except Exception as exc:
        failures += 1
        write_failures(failures)
        log(f"failed ({failures} in a row): {exc}")
        if failures == ALERT_AFTER or (failures > ALERT_AFTER and failures % ALERT_REPEAT == 0):
            title = f"Outlook sync failing ({DAYS_AHEAD}-day)"
            if is_ms_access_error(exc):
                code = re.search(r"AADSTS\d+", str(exc))
                title = f"Microsoft blocked the M365 connector ({code.group(0) if code else 'sign-in'})"
                hint = ("Reconnect the Microsoft 365 connector on claude.ai from the Mac "
                        "browser (Settings > Connectors), not from the phone.")
            elif is_auth_error(exc):
                hint = ("Looks like the Claude login expired: "
                        "pct enter 122, su - outlook, claude, /login.")
            else:
                hint = "Not a login problem; check journalctl -u outlook-sync in CT 122."
            ntfy(title,
                 f"{failures} failed runs in a row.\n{str(exc)[:300]}\n\n{hint}",
                 priority="high", tags="warning")
        return 1

    if failures >= ALERT_AFTER:
        ntfy(f"Outlook sync recovered ({DAYS_AHEAD}-day)", f"Working again after {failures} failed runs.",
             tags="white_check_mark")
    if failures:
        write_failures(0)
    return 0


if __name__ == "__main__":
    sys.exit(main())
