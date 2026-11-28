r"""Advisory report on the agent work folder.

Lists the work folder's top-level items for human review under five headings:
Review candidates, Held, Owner disposal only, Unknown, Unmarked. It is advisory. It
names items worth reviewing, never "what can go"; it never writes, moves or deletes a
work-folder item or any application data, and a candidate still needs its release
condition confirmed plus the ordinary ownership and non-liveness checks
(/sub-workspace-hygiene). One backend side effect: opening a WAL database read-only when
no writer has it open makes SQLite create its empty -wal and -shm files; the database
itself is unchanged (with the service running they already exist).

Inputs, and nothing else:
  * the work folder's top-level entries, and the owner.json directly inside each
    non-link top-level folder (read only when it is a regular file, never a link);
  * one shallow exception: the NAMES of the folders directly under images\ (OpenCode's
    per-session image folders, named by session ID). Nothing inside them is opened;
  * the v2 session database, opened read-only (mode=ro, never immutable), and only for
    the session IDs the markers and images\ names mention;
  * with --size only: a metadata-only walk of the trees for the size trigger.
Reparse points (symlinks, junctions, any other kind) seen when an entry is inspected are
not followed. The caller-selected root is trusted: a folder replaced by a link between
its inspection and the read of its owner.json can still be read through, and the report
makes no atomic or confined-read guarantee against such concurrent replacement (it is
advisory and authorizes nothing). The two paths given explicitly (--root, --db) are used
as given, but a --root or --db that is itself a reparse point is refused rather than
followed.

Session data is context, never evidence of idleness (CP section 3.13): an execution
sets time_busy without changing time_updated, its end sets time_idle without changing
it, an interrupted shutdown sets nothing, and archiving does not stop a session. So
"recorded activity" is the latest of time_updated, time_busy and time_idle, a session
is labelled "active or unknown" when time_busy is set and time_idle is missing or
earlier, and no session is ever labelled idle.

Where the CP is silent, this script decides (and tests/test_report_work_folder.py pins it):
  * Precedence per item: reparse point; malformed marker or hold; credentials; hold; a session
    the available database lacks; a date release; then the word-condition session test.
  * "Passed" is strictly before today (release date, hold until). "Older than" is strictly
    greater. A time_busy equal to time_idle is not "earlier", so it is not labelled.
  * Strict markers: a date-shaped release that is not a real date, a null or non-date hold
    "until", and a non-boolean credentials value are malformed. Unknown extra keys are ignored.
  * A session row with no recorded time, or with non-integer times, is Unknown, not "not due".
  * The item-count trigger counts every top-level entry (README.md and images included).

Run: python -I report-work-folder.py [--root PATH] [--db PATH] [--size]
The exit status is 0 whenever the report runs, 2 when it cannot (no root, bad option).
"""
import argparse
import datetime as dt
import json
import os
import re
import sqlite3
import stat
import sys
from pathlib import Path
from types import SimpleNamespace

DAY_MS = 86_400_000
GIB = 1024 ** 3  # "GB" in --max-gb and in the output: 2**30 bytes, as Windows reports it
MARKER_NAME = "owner.json"
README_NAME = "README.md"
IMAGES_NAME = "images"
MAX_MARKER_BYTES = 64 * 1024
ID_CHUNK = 500
DB_COLUMNS = ("id", "time_updated", "time_busy", "time_idle", "time_archived")
DATE_SHAPE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
EPOCH = dt.datetime(1970, 1, 1, tzinfo=dt.timezone.utc)
REVIEW_TAIL = "review: confirm the release condition and non-liveness before any deletion."

# (bucket, JSON key, heading), in print order
LISTS = (
    ("review", "review_candidates", "Review candidates"),
    ("held", "held", "Held"),
    ("owner", "owner_disposal_only", "Owner disposal only"),
    ("unknown", "unknown", "Unknown"),
    ("unmarked", "unmarked", "Unmarked"),
)


# ---------------------------------------------------------------- text safety

def _escape(ch):
    code = ord(ch)
    if code < 0x100:
        return "\\x%02x" % code
    return "\\u%04x" % code if code < 0x10000 else "\\U%08x" % code


def clean(value, limit=200):
    """Printable single-line text: control characters escaped (a name or a marker
    string cannot forge report lines), long values cut."""
    text = "".join(ch if ch.isprintable() else _escape(ch) for ch in str(value))
    return text if len(text) <= limit else text[: limit - 3] + "..."


def os_error_text(exc):
    return "%s: %s" % (type(exc).__name__, exc.strerror or exc)


# ------------------------------------------------------------------ file system

def link_in_stat(st):
    """True when an lstat result describes a symlink or any Windows reparse point."""
    flagged = getattr(st, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    return bool(flagged) or stat.S_ISLNK(st.st_mode)


def reparse_note(path, st):
    """The kind of link when path is a symlink, junction or other reparse point, else None.
    Looks at the lstat result and asks islink/isjunction too; never follows anything."""
    if not link_in_stat(st):
        isjunction = getattr(os.path, "isjunction", None)
        if not (os.path.islink(path) or (isjunction and isjunction(path))):
            return None
    tag = getattr(st, "st_reparse_tag", 0)
    return "tag 0x%08X" % tag if tag else "symbolic link"


def creation_time(st):
    """Entry creation time: st_birthtime when present, else st_ctime (creation time on
    Windows before Python 3.12; inode-change time elsewhere, so only an approximation)."""
    return getattr(st, "st_birthtime", st.st_ctime)


def list_dir_names(path):
    with os.scandir(path) as it:
        return sorted(entry.name for entry in it)


def long_path(path):
    """Windows extended-length form, so deep trees (node_modules) are walked past MAX_PATH."""
    if os.name != "nt" or path.startswith("\\\\?\\"):
        return path
    if path.startswith("\\\\"):
        return "\\\\?\\UNC\\" + path[2:]
    return "\\\\?\\" + path if len(path) > 2 and path[1] == ":" else path


def tree_size(path):
    """(bytes, unreadable entries, links not followed): metadata only, links never followed."""
    total = unreadable = links = 0
    stack = [long_path(path)]
    while stack:
        current = stack.pop()
        try:
            with os.scandir(current) as it:
                for entry in it:
                    try:
                        st = entry.stat(follow_symlinks=False)
                        is_junction = getattr(entry, "is_junction", None)
                        if link_in_stat(st) or entry.is_symlink() or (is_junction and is_junction()):
                            links += 1
                        elif stat.S_ISDIR(st.st_mode):
                            stack.append(entry.path)
                        elif stat.S_ISREG(st.st_mode):
                            total += st.st_size
                    except OSError:
                        unreadable += 1
        except OSError:
            unreadable += 1
    return total, unreadable, links


# ----------------------------------------------------------------------- marker

def nonempty(value):
    return isinstance(value, str) and value.strip() != ""


def parse_date(text):
    """A YYYY-MM-DD string -> date, or None when it is not a real calendar date."""
    try:
        return dt.date(int(text[0:4]), int(text[5:7]), int(text[8:10]))
    except ValueError:
        return None


def parse_hold(value):
    """A hold dict, or an error string. A hold is an object (reason a non-empty string, optional
    until a YYYY-MM-DD date; unknown extra keys are ignored) or a non-empty string, which is how
    Interlink writes one: the string is the reason, kept exactly as written, and there is no date.
    A blank string and any other type are errors."""
    if nonempty(value):
        return {"reason": value, "until": None}
    if not isinstance(value, dict):
        return "hold is not an object or a non-empty string"
    if not nonempty(value.get("reason")):
        return "hold.reason is missing or not a non-empty string"
    until = None
    if "until" in value:
        text = value["until"]
        if isinstance(text, str) and DATE_SHAPE.fullmatch(text):
            until = parse_date(text)
        if until is None:
            return "hold.until is not an ISO date (YYYY-MM-DD)"
    return {"reason": value["reason"], "until": until}


def parse_marker(raw):
    """(kind, payload): ("ok", marker) or ("malformed" | "malformed_hold", reason text)."""
    try:
        data = json.loads(raw.decode("utf-8-sig"))  # tolerate the BOM Windows tools write
    except (ValueError, RecursionError) as exc:
        return "malformed", "owner.json is not valid JSON (%s)" % clean(exc, 100)
    if not isinstance(data, dict):
        return "malformed", "owner.json is not a JSON object"
    bad = [key for key in ("session", "project", "purpose", "release") if not nonempty(data.get(key))]
    if bad:
        return "malformed", "owner.json lacks a non-empty string for: " + ", ".join(bad)
    if "credentials" in data and not isinstance(data["credentials"], bool):
        return "malformed", "owner.json credentials is not a boolean"
    release_date = None
    if DATE_SHAPE.fullmatch(data["release"]):
        release_date = parse_date(data["release"])
        if release_date is None:
            return "malformed", "owner.json release looks like a date but is not a real date: " + clean(data["release"], 40)
    hold = None
    if "hold" in data:
        hold = parse_hold(data["hold"])
        if isinstance(hold, str):
            return "malformed_hold", "owner.json " + hold
    return "ok", {
        "session": data["session"],
        "project": data["project"],
        "purpose": data["purpose"],
        "release": data["release"],
        "release_date": release_date,
        "hold": hold,
        "credentials": data.get("credentials", False),
    }


def read_marker(folder):
    """(kind, payload) for <folder>/owner.json: "absent", "unreadable" (reason text),
    or what parse_marker returns. Opens it only when it is a regular file, not a link."""
    path = os.path.join(folder, MARKER_NAME)
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return "absent", None
    except OSError as exc:
        return "unreadable", "owner.json cannot be examined (%s)" % os_error_text(exc)
    note = reparse_note(path, st)
    if note:
        return "unreadable", "owner.json is a reparse point; not read (%s)" % note
    if not stat.S_ISREG(st.st_mode):
        return "unreadable", "owner.json is not a regular file; not read"
    try:
        with open(path, "rb") as handle:
            raw = handle.read(MAX_MARKER_BYTES + 1)
    except OSError as exc:
        return "unreadable", "owner.json is unreadable (%s)" % os_error_text(exc)
    if len(raw) > MAX_MARKER_BYTES:
        return "unreadable", "owner.json is larger than %d bytes; not parsed" % MAX_MARKER_BYTES
    return parse_marker(raw)


# ---------------------------------------------------------------------- database

class SessionRow:
    """One session_v2 row: integer milliseconds since the epoch, or None."""

    def __init__(self, values):
        self.id, self.updated, self.busy, self.idle, self.archived = values
        times = (self.updated, self.busy, self.idle, self.archived)
        self.bad = any(t is not None and (isinstance(t, bool) or not isinstance(t, int)) for t in times)

    @property
    def activity(self):
        """The latest of time_updated, time_busy and time_idle, or None."""
        if self.bad:
            return None
        times = [t for t in (self.updated, self.busy, self.idle) if t is not None]
        return max(times) if times else None

    @property
    def active_or_unknown(self):
        """time_busy is set and time_idle is missing or earlier (equal is not earlier)."""
        if self.bad or self.busy is None:
            return False
        return self.idle is None or self.idle < self.busy


class SessionDb:
    """status: ok | not_configured | missing | unreadable | no_table | not_consulted."""

    def __init__(self, status, detail, path=None, rows=None):
        self.status = status
        self.detail = detail
        self.path = path
        self.rows = rows or {}


def load_sessions(db_arg, ids):
    """Read-only look-up of exactly the rows for ids. Never raises for a bad database."""
    if not ids:
        return SessionDb("not_consulted", "no item names a session")
    if not db_arg:
        return SessionDb("not_configured", "no database given (--db or OPENCODE_DB)")
    path = os.path.abspath(db_arg)
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return SessionDb("missing", "database file not found", path)
    except OSError as exc:
        return SessionDb("unreadable", "database cannot be examined (%s)" % os_error_text(exc), path)
    note = reparse_note(path, st)
    if note:
        return SessionDb("unreadable", "database path is a reparse point; not followed (%s)" % note, path)
    if not stat.S_ISREG(st.st_mode):
        return SessionDb("unreadable", "database path is not a file", path)
    connection = None
    try:
        connection = sqlite3.connect(Path(path).as_uri() + "?mode=ro", uri=True, timeout=2)
        have = [row[1] for row in connection.execute("PRAGMA table_info(session_v2)")]
        if not have:
            return SessionDb("no_table", "database has no session_v2 table", path)
        lacking = [column for column in DB_COLUMNS if column not in have]
        if lacking:
            return SessionDb("no_table", "session_v2 lacks column(s): " + ", ".join(lacking), path)
        rows = {}
        for start in range(0, len(ids), ID_CHUNK):
            chunk = ids[start:start + ID_CHUNK]
            query = "SELECT %s FROM session_v2 WHERE id IN (%s)" % (", ".join(DB_COLUMNS), ",".join("?" * len(chunk)))
            for values in connection.execute(query, chunk):
                rows[values[0]] = SessionRow(values)
        return SessionDb("ok", "read-only", path, rows)
    except sqlite3.Error as exc:
        return SessionDb("unreadable", "database unreadable (%s)" % clean(exc, 120), path)
    finally:
        if connection is not None:
            connection.close()


# -------------------------------------------------------------------- the report

class Item:
    def __init__(self, name, kind, path=None, st=None):
        self.name = name          # display name; images folders are images\<id>
        self.kind = kind          # folder | file | link | images-folder | images-other | other
        self.path = path
        self.st = st
        self.bucket = None        # review | held | owner | unknown | unmarked | not_due
        self.code = None
        self.reason = ""
        self.marker = None
        self.session_id = None
        self.session = None       # SessionRow when the database is available and has it
        self.hold_expired = False
        self.created = None       # creation time of an unmarked item (epoch seconds)
        self.size = None          # bytes, only with --size


def settle(item, bucket, code, reason):
    item.bucket, item.code, item.reason = bucket, code, reason
    return item


def examine_folder(name, path, st):
    item = Item(name, "folder", path, st)
    kind, payload = read_marker(path)
    if kind == "absent":
        item.created = creation_time(st)
        return settle(item, "unmarked", "no_marker", "folder without owner.json")
    if kind == "ok":
        item.marker = payload
        item.session_id = payload["session"]
        return item
    codes = {"unreadable": "marker_unreadable", "malformed": "marker_malformed", "malformed_hold": "hold_malformed"}
    return settle(item, "unknown", codes[kind], payload)


def scan_images(path, items):
    """The shallow exception: names of the folders directly under images\\, not opened."""
    try:
        names = list_dir_names(path)
    except OSError as exc:
        items.append(settle(Item(IMAGES_NAME, "folder", path), "unknown", "images_unlistable",
                            "images folder cannot be listed (%s)" % os_error_text(exc)))
        return 0
    folders = 0
    for name in names:
        child = os.path.join(path, name)
        display = IMAGES_NAME + "\\" + name
        try:
            st = os.lstat(child)
        except FileNotFoundError:
            continue
        except OSError as exc:
            items.append(settle(Item(display, "images-other", child), "unknown", "entry_unreadable",
                                "cannot be examined (%s)" % os_error_text(exc)))
            continue
        note = reparse_note(child, st)
        if note:
            items.append(settle(Item(display, "link", child, st), "unknown", "reparse_point",
                                "reparse point; not followed (%s)" % note))
        elif not stat.S_ISDIR(st.st_mode):
            items.append(settle(Item(display, "images-other", child, st), "unknown", "not_a_folder",
                                "not a folder; images holds session folders named by session ID"))
        else:
            item = Item(display, "images-folder", child, st)
            item.session_id = name
            items.append(item)
            folders += 1
    return folders


def session_verdict(db, sid, row, now_ms, activity_days):
    """The word-condition session test: (bucket, code, reason). "review" only when the
    recorded activity is older than activity_days and the session is not active or unknown."""
    if db.status != "ok":
        return "unknown", "database_unavailable", "needs session data but the database is unavailable (%s)" % db.detail
    if row is None:
        return "unknown", "session_not_in_database", "session %s is not in the database" % clean(sid, 80)
    if row.bad:
        return "unknown", "session_row_invalid", "session row has non-integer time values"
    if row.active_or_unknown:
        return "not_due", "session_active_or_unknown", "session is active or unknown"
    if row.activity is None:
        return "unknown", "session_no_activity", "session has no recorded activity"
    if now_ms - row.activity > activity_days * DAY_MS:
        return "review", "old_recorded_activity", ""
    return "not_due", "session_recent_activity", "session recorded activity is within %g days" % activity_days


def classify(item, db, now_ms, today, opts):
    marker = item.marker
    if marker is None:  # an images folder: the session test is the whole rule
        bucket, code, reason = session_verdict(db, item.session_id, item.session, now_ms, opts.activity_days)
        if bucket == "review":
            reason = "owner session (from the folder name) has recorded activity older than %g days and is not active or unknown" % opts.activity_days
        return settle(item, bucket, code, reason)
    if marker["credentials"]:
        return settle(item, "owner", "credentials", "credentials: true; only its owner disposes of it")
    hold = marker["hold"]
    if hold:
        item.hold_expired = hold["until"] is not None and hold["until"] < today
        until = " until " + hold["until"].isoformat() if hold["until"] else ""
        return settle(item, "held", "hold", "hold: %s%s" % (clean(hold["reason"], 160), until))
    if db.status == "ok" and item.session is None:
        return settle(item, "unknown", "session_not_in_database",
                      "session %s is not in the database" % clean(marker["session"], 80))
    due = marker["release_date"]
    if due is not None:
        if due < today:
            return settle(item, "review", "release_date_passed", "release date %s has passed" % due.isoformat())
        return settle(item, "not_due", "release_date_not_passed", "release date %s has not passed" % due.isoformat())
    bucket, code, reason = session_verdict(db, marker["session"], item.session, now_ms, opts.activity_days)
    if bucket == "review":
        reason = "release condition is in words; owner session's recorded activity is older than %g days and not active or unknown" % opts.activity_days
    return settle(item, bucket, code, reason)


def build_report(root, names, db_arg, now, opts):
    now_ms = (now - EPOCH) // dt.timedelta(milliseconds=1)
    today = now.date()
    items = []
    top_count = len(names)
    readme = None
    images_folders = None
    for name in names:
        path = os.path.join(root, name)
        try:
            st = os.lstat(path)
        except FileNotFoundError:
            top_count -= 1  # vanished between listing and examination
            continue
        except OSError as exc:
            items.append(settle(Item(name, "other", path), "unknown", "entry_unreadable",
                                "cannot be examined (%s)" % os_error_text(exc)))
            continue
        note = reparse_note(path, st)
        if note:
            items.append(settle(Item(name, "link", path, st), "unknown", "reparse_point",
                                "reparse point; not followed (%s)" % note))
        elif name == README_NAME and stat.S_ISREG(st.st_mode):
            readme = st  # the managed README: exempt from Unmarked
        elif not stat.S_ISDIR(st.st_mode):
            item = Item(name, "file", path, st)
            item.created = creation_time(st)
            items.append(settle(item, "unmarked", "loose_file", "loose file"))
        elif name == IMAGES_NAME:
            images_folders = scan_images(path, items)
        else:
            items.append(examine_folder(name, path, st))

    ids = sorted({item.session_id for item in items if item.session_id})
    db = load_sessions(db_arg, ids)
    for item in items:
        if item.session_id and db.status == "ok":
            item.session = db.rows.get(item.session_id)
        if item.bucket is None:
            classify(item, db, now_ms, today, opts)

    size = {"measured": False}
    if opts.size:
        unreadable = links = 0
        total = readme.st_size if readme is not None else 0
        for item in items:
            if item.kind in ("folder", "images-folder") and item.st is not None:
                item.size, bad, found = tree_size(item.path)
                unreadable, links = unreadable + bad, links + found
            elif item.kind == "link":
                item.size, links = 0, links + 1
            elif item.st is not None:
                item.size = item.st.st_size
            else:
                item.size, unreadable = 0, unreadable + 1
            total += item.size
        size = {"measured": True, "total_bytes": total, "unreadable_entries": unreadable, "links_not_followed": links}

    lists = {bucket: sorted((i for i in items if i.bucket == bucket), key=lambda i: (i.name.casefold(), i.name))
             for bucket, _, _ in LISTS}
    not_due = sorted((i for i in items if i.bucket == "not_due"), key=lambda i: (i.name.casefold(), i.name))

    triggers = []
    if top_count > opts.max_items:
        triggers.append(("max_items", "%d top-level items (limit %d)" % (top_count, opts.max_items)))
    if size["measured"] and size["total_bytes"] > opts.max_gb * GIB:
        triggers.append(("max_gb", "%s in total (limit %g GB)" % (fmt_bytes(size["total_bytes"]), opts.max_gb)))
    now_ts = now.timestamp()
    old = [(i, (now_ts - i.created) / 86400) for i in lists["unmarked"]
           if i.created is not None and now_ts - i.created > opts.unmarked_days * 86400]
    if old:
        shown = ", ".join("%s (%.1f days)" % (clean(i.name, 60), age) for i, age in old[:10])
        more = " and %d more" % (len(old) - 10) if len(old) > 10 else ""
        triggers.append(("unmarked_age", "%d unmarked item(s) older than %g days: %s%s"
                         % (len(old), opts.unmarked_days, shown, more)))

    return SimpleNamespace(root=root, now=now, now_ms=now_ms, db=db, ids=ids, lists=lists, not_due=not_due,
                           top_count=top_count, images_folders=images_folders, readme=readme is not None,
                           size=size, triggers=triggers, opts=opts)


# ---------------------------------------------------------------------- output

def fmt_bytes(count):
    for unit, size in (("GB", GIB), ("MB", 1024 ** 2), ("KB", 1024)):
        if count >= size:
            return "%.2f %s" % (count / size, unit)
    return "%d B" % count


def fmt_ms(value, tz):
    try:
        return dt.datetime.fromtimestamp(value / 1000, tz).isoformat(timespec="seconds")
    except (OverflowError, OSError, ValueError):
        return "%d ms" % value


def fmt_ts(value, tz):
    try:
        return dt.datetime.fromtimestamp(value, tz).isoformat(timespec="seconds")
    except (OverflowError, OSError, ValueError):
        return "%s s" % value


def days_ago(days):
    return "%.1f days ago" % days if days >= 0 else "in the future"


def session_text(item, rep):
    row = item.session
    if row is None:
        return None
    tz = rep.now.tzinfo
    if row.bad:
        return "session %s: recorded times are not integers (unreadable)" % clean(row.id, 80)
    head = "session %s%s:" % (clean(row.id, 80), " [active or unknown]" if row.active_or_unknown else "")
    if row.activity is None:
        parts = [head, "no recorded activity"]
    else:
        age = (rep.now_ms - row.activity) / DAY_MS
        parts = [head, "recorded activity %s (%s)" % (fmt_ms(row.activity, tz), days_ago(age))]
    for label, value in (("time_updated", row.updated), ("time_busy", row.busy),
                         ("time_idle", row.idle), ("time_archived", row.archived)):
        parts.append("%s=%s" % (label, "NULL" if value is None else fmt_ms(value, tz)))
    return " ".join(parts)


def item_line(item, rep):
    facts = [item.reason]
    if item.hold_expired:
        facts.append("hold expired, review")
    if item.bucket == "unmarked" and item.created is not None:
        age = (rep.now.timestamp() - item.created) / 86400
        facts.append("created %s (%s)" % (fmt_ts(item.created, rep.now.tzinfo), days_ago(age)))
    marker = item.marker
    if marker is not None:
        facts += ["project " + clean(marker["project"], 60), "purpose " + clean(marker["purpose"], 120),
                  "release " + clean(marker["release"], 120)]
        if item.bucket == "owner" and marker["hold"]:
            facts.append("hold: " + clean(marker["hold"]["reason"], 120))
    context = session_text(item, rep)
    if context:
        facts.append(context)
    if item.size is not None:
        facts.append("size " + fmt_bytes(item.size))
    if item.bucket == "review":
        facts.append(REVIEW_TAIL)
    return "  - %s | %s" % (clean(item.name), " | ".join(facts))


def database_text(rep):
    db = rep.db
    if db.status == "ok":
        return "database: %s (read-only; %d of %d session id(s) found)" % (clean(db.path, 300), len(db.rows), len(rep.ids))
    if db.status == "not_consulted":
        return "database: not consulted (%s)" % db.detail
    return "database: unavailable - %s; items that need session data are listed under Unknown" % db.detail


def render_text(rep, out):
    def line(text=""):
        print(text, file=out)

    line("Work folder report - advisory only: it lists items to review and never decides, deletes or authorizes deletion.")
    line("root: " + clean(rep.root, 400))
    line("now: " + rep.now.isoformat(timespec="seconds"))
    line(database_text(rep))
    for bucket, _, heading in LISTS:
        entries = rep.lists[bucket]
        line()
        line("%s (%d)" % (heading, len(entries)))
        if not entries:
            line("  (none)")
        for item in entries:
            line(item_line(item, rep))
    line()
    counts = {bucket: len(rep.lists[bucket]) for bucket, _, _ in LISTS}
    line("summary: %d top-level entries; %d review candidate(s), %d held, %d owner disposal only, %d unknown, "
         "%d unmarked; %d not due (not listed)."
         % (rep.top_count, counts["review"], counts["held"], counts["owner"], counts["unknown"],
            counts["unmarked"], len(rep.not_due)))
    if rep.images_folders is not None:
        line("images\\: %d session folder(s) classified from their names only; nothing inside them was opened."
             % rep.images_folders)
    size = rep.size
    if size["measured"]:
        line("size: %s in total; %d unreadable entries skipped; %d links not followed."
             % (fmt_bytes(size["total_bytes"]), size["unreadable_entries"], size["links_not_followed"]))
    else:
        line("size: not measured (pass --size to walk the trees for the size trigger).")
    if rep.triggers:
        line("review due: " + "; ".join(text for _, text in rep.triggers))
    else:
        line("no review trigger fired.")


def session_json(row, tz):
    if row is None:
        return None
    return {"id": row.id, "time_updated": row.updated, "time_busy": row.busy, "time_idle": row.idle,
            "time_archived": row.archived, "recorded_activity": row.activity,
            "active_or_unknown": row.active_or_unknown, "valid": not row.bad}


def marker_json(marker):
    if marker is None:
        return None
    hold = marker["hold"]
    return {"session": marker["session"], "project": marker["project"], "purpose": marker["purpose"],
            "release": marker["release"], "release_kind": "date" if marker["release_date"] else "condition",
            "hold": None if hold is None else {"reason": hold["reason"],
                                               "until": hold["until"].isoformat() if hold["until"] else None},
            "credentials": marker["credentials"]}


def item_json(item, rep):
    return {"name": item.name, "kind": item.kind, "code": item.code, "reason": item.reason,
            "hold_expired": item.hold_expired, "marker": marker_json(item.marker),
            "session": session_json(item.session, rep.now.tzinfo), "size_bytes": item.size,
            "created": None if item.created is None else fmt_ts(item.created, rep.now.tzinfo)}


def render_json(rep, out):
    db = rep.db
    payload = {
        "root": rep.root,
        "now": rep.now.isoformat(timespec="seconds"),
        "database": {"path": db.path, "status": db.status, "detail": db.detail,
                     "session_ids_requested": len(rep.ids), "session_rows_found": len(db.rows)},
        "lists": {key: [item_json(i, rep) for i in rep.lists[bucket]] for bucket, key, _ in LISTS},
        "not_due": [{"name": i.name, "code": i.code, "reason": i.reason,
                     "session": session_json(i.session, rep.now.tzinfo)} for i in rep.not_due],
        "counts": {"top_level_entries": rep.top_count, "images_session_folders": rep.images_folders,
                   "readme_present": rep.readme},
        "size": rep.size,
        "review_due": [{"trigger": code, "detail": text} for code, text in rep.triggers],
    }
    json.dump(payload, out, indent=2)
    out.write("\n")


# --------------------------------------------------------------------------- CLI

def parse_now(text):
    try:
        value = dt.datetime.fromisoformat(text)
    except ValueError:
        raise argparse.ArgumentTypeError("not an ISO-8601 date or date-time: %r" % text)
    return value if value.tzinfo else value.replace(tzinfo=dt.timezone.utc)


def non_negative(kind):
    def convert(text):
        try:
            value = kind(text)
        except ValueError:
            raise argparse.ArgumentTypeError("not a number: %r" % text)
        if value != value or value < 0:  # NaN would switch a trigger off without saying so
            raise argparse.ArgumentTypeError("must be zero or more: %r" % text)
        return value
    return convert


def build_parser():
    parser = argparse.ArgumentParser(
        prog="report-work-folder.py",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        description="Advisory report on the agent work folder. It lists review "
                    "candidates, held, owner-disposal-only, unknown and unmarked items. It never writes, moves "
                    "or deletes a work-folder item or application data, and it never authorizes deletion (SQLite "
                    "may create an empty -wal/-shm beside a database no writer has open).",
        epilog="Review triggers (more items than --max-items, a total over --max-gb with --size, or an unmarked "
               "item older than --unmarked-days) end the report with a 'review due:' line. They prompt a review "
               "and never move an item between lists. Session times are context, never evidence that a session "
               "is idle. GB means 2**30 bytes.\n"
               "Exit status: 0 whenever the report runs; 2 when it cannot (no work folder, bad option).")
    parser.add_argument("--root", metavar="PATH",
                        help="the work folder (default: environment variable OPENCODE_WORK_DIR)")
    parser.add_argument("--db", metavar="PATH",
                        help="the v2 session database, opened read-only (default: environment variable "
                             "OPENCODE_DB; when neither is set the database counts as missing)")
    parser.add_argument("--size", action="store_true",
                        help="walk the trees (metadata only, links never followed, unreadable entries skipped) "
                             "to total sizes for the --max-gb trigger")
    parser.add_argument("--now", type=parse_now, metavar="ISO-8601",
                        help="use this as the current time (for tests; a value without an offset is UTC)")
    parser.add_argument("--json", action="store_true", help="print the same lists as JSON")
    parser.add_argument("--max-items", type=non_negative(int), default=200, metavar="N",
                        help="review due when there are more top-level entries than this (default: 200)")
    parser.add_argument("--max-gb", type=non_negative(float), default=250.0, metavar="GB",
                        help="with --size, review due when the total is larger than this (default: 250)")
    parser.add_argument("--unmarked-days", type=non_negative(float), default=2.0, metavar="DAYS",
                        help="review due when an unmarked item is older than this (default: 2)")
    parser.add_argument("--activity-days", type=non_negative(float), default=14.0, metavar="DAYS",
                        help="a word-condition item is a review candidate only when its session's recorded "
                             "activity is older than this (default: 14)")
    return parser


def main(argv=None, env=None, out=None, err=None):
    env = os.environ if env is None else env
    own_streams = out is None
    out = sys.stdout if out is None else out
    err = sys.stderr if err is None else err
    if own_streams:
        for stream in (out, err):
            try:
                stream.reconfigure(errors="backslashreplace")  # a name the console cannot show must not crash
            except (AttributeError, ValueError, OSError):
                pass
    args = build_parser().parse_args(argv)

    root_arg = args.root or env.get("OPENCODE_WORK_DIR")
    if not root_arg:
        print("report-work-folder: no work folder given. Pass --root PATH or set OPENCODE_WORK_DIR.", file=err)
        return 2
    root = os.path.abspath(root_arg)
    try:
        st = os.lstat(root)
        note = reparse_note(root, st)
        if note:
            print("report-work-folder: %s is a reparse point (%s); links are never followed. Pass the real folder path."
                  % (clean(root, 300), note), file=err)
            return 2
        if not stat.S_ISDIR(st.st_mode):
            print("report-work-folder: %s is not a folder." % clean(root, 300), file=err)
            return 2
        names = list_dir_names(root)
    except OSError as exc:
        print("report-work-folder: cannot read the work folder %s (%s)." % (clean(root, 300), os_error_text(exc)),
              file=err)
        return 2

    now = args.now or dt.datetime.now().astimezone()
    report = build_report(root, names, args.db or env.get("OPENCODE_DB"), now, args)
    (render_json if args.json else render_text)(report, out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
