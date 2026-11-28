r"""Tests for scripts/report-work-folder.py.

Run from any directory; the script is imported by file path, so nothing has to be on sys.path:
    python -I <this file>
    python -I -m unittest discover -s <this folder> -p test_report_work_folder.py
(`python -I -m unittest <path to this file>` cannot work: unittest turns a file path into a module
name, and -I keeps the working directory off sys.path, so that import fails for any test file.)

Every fixture lives under tempfile.TemporaryDirectory(). No test reads the real work folder, the
real database or an environment variable it did not pass in: main() is always given an explicit
env dict, and --root, --db and --now are always explicit.
"""
import builtins
import contextlib
import importlib.util
import io
import json
import os
import re
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import types
import unittest
from datetime import datetime, timedelta, timezone
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.normpath(os.path.join(HERE, os.pardir, "scripts", "report-work-folder.py"))


def load_script():
    spec = importlib.util.spec_from_file_location("report_work_folder", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    keep = sys.dont_write_bytecode
    sys.dont_write_bytecode = True  # importing the script by path must not leave a __pycache__ beside it
    try:
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = keep
    return module


rwf = load_script()

EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
DAY = 86_400_000
GIB = 2 ** 30
LIST_KEYS = ("review_candidates", "held", "owner_disposal_only", "unknown", "unmarked")
REVIEW_SENTENCE = "review: confirm the release condition and non-liveness before any deletion."
QUIET = ("--unmarked-days", "36500")  # switch the unmarked-age trigger off where it is not the subject
DROP = object()


class Clock:
    """The report's notion of now, and times expressed relative to it."""

    def __init__(self, now):
        self.now = now
        self.arg = now.isoformat()
        self.ms = (now - EPOCH) // timedelta(milliseconds=1)

    def ago(self, days=0, ms=0):
        """Epoch milliseconds `days` days (plus `ms` milliseconds) before now."""
        return self.ms - int(days * DAY) - ms

    def date(self, offset_days=0):
        """YYYY-MM-DD, `offset_days` from today (negative is the past)."""
        return (self.now.date() + timedelta(days=offset_days)).isoformat()


NOW = Clock(datetime(2026, 11, 17, 12, 0, 0, tzinfo=timezone.utc))


def marker(clock=NOW, **fields):
    """A valid owner.json body (session ses_a, a release date in the past); DROP removes a field."""
    body = {"session": "ses_a", "project": "sample-project", "purpose": "fixture", "release": clock.date(-16)}
    body.update(fields)
    return {key: value for key, value in body.items() if value is not DROP}


class Fixture:
    """A work folder and a session database side by side under one TemporaryDirectory."""

    def __init__(self, case, clock=NOW):
        holder = tempfile.TemporaryDirectory(prefix="rwf-")
        case.addCleanup(holder.cleanup)
        self.case = case
        self.clock = clock
        self.base = holder.name
        self.root = os.path.join(self.base, "work")
        self.dbdir = os.path.join(self.base, "dbdir")
        self.db = os.path.join(self.dbdir, "opencode-v2.db")
        os.mkdir(self.root)
        os.mkdir(self.dbdir)

    @staticmethod
    def write(path, data):
        with open(path, "wb") as handle:
            handle.write(data if isinstance(data, bytes) else data.encode("utf-8"))

    def folder(self, name, body=None, raw=None, parent=None):
        path = os.path.join(parent or self.root, name)
        os.makedirs(path)
        if raw is not None:
            self.write(os.path.join(path, "owner.json"), raw)
        elif body is not None:
            self.write(os.path.join(path, "owner.json"), json.dumps(body))
        return path

    def file(self, name, data=b"x", parent=None):
        path = os.path.join(parent or self.root, name)
        self.write(path, data)
        return path

    def sessions(self, *rows):
        """Create session_v2 with these (id, time_updated, time_busy, time_idle, time_archived) rows."""
        connection = sqlite3.connect(self.db)
        try:
            connection.execute(
                "CREATE TABLE session_v2 (id TEXT PRIMARY KEY, title TEXT, time_created INTEGER, "
                "time_updated INTEGER, time_busy INTEGER, time_idle INTEGER, time_archived INTEGER)")
            connection.executemany(
                "INSERT INTO session_v2 (id, time_updated, time_busy, time_idle, time_archived) "
                "VALUES (?, ?, ?, ?, ?)", rows)
            connection.commit()
        finally:
            connection.close()

    def run(self, *args, env=None, db=True, root=None, now=None):
        argv = ["--root", root or self.root]
        if db:
            argv += ["--db", self.db]
        argv += ["--now", now or self.clock.arg, *args]
        out, err = io.StringIO(), io.StringIO()
        code = rwf.main(argv, {} if env is None else env, out, err)
        return code, out.getvalue(), err.getvalue()

    def report(self, *args, **kwargs):
        code, out, err = self.run("--json", *args, **kwargs)
        self.case.assertEqual((code, err), (0, ""), out)
        return json.loads(out)


def where(report, name):
    """The list a named item landed in: one of LIST_KEYS, "not_due", or None."""
    for key in LIST_KEYS:
        if any(item["name"] == name for item in report["lists"][key]):
            return key
    return "not_due" if any(item["name"] == name for item in report["not_due"]) else None


def entry(report, name):
    everything = [*report["not_due"], *(i for key in LIST_KEYS for i in report["lists"][key])]
    for item in everything:
        if item["name"] == name:
            return item
    raise AssertionError("the report has no item named %r" % name)


def norm(path):
    text = os.fsdecode(path)
    if text.startswith("\\\\?\\"):
        text = text[4:]
    return os.path.normcase(os.path.abspath(text))


@contextlib.contextmanager
def tracked_io():
    """Record every file the code opens and every folder it lists."""
    opened, listed = [], []
    real_open, real_scandir = builtins.open, os.scandir

    def spy_open(file, *args, **kwargs):
        if isinstance(file, (str, bytes, os.PathLike)):
            opened.append(norm(file))
        return real_open(file, *args, **kwargs)

    def spy_scandir(path=".", *args, **kwargs):
        listed.append(norm(path))
        return real_scandir(path, *args, **kwargs)

    with mock.patch("builtins.open", spy_open), mock.patch("os.scandir", spy_scandir):
        yield opened, listed


def inside(path, folder):
    path, folder = norm(path), norm(folder)
    return path == folder or path.startswith(folder + os.sep)


def snapshot(base):
    """Every path under base with kind, size and mtime. Links are recorded, never followed."""
    seen = {}
    stack = [base]
    while stack:
        with os.scandir(stack.pop()) as it:
            for item in it:
                st = os.lstat(item.path)
                seen[os.path.relpath(item.path, base)] = (stat.S_IFMT(st.st_mode), st.st_size, st.st_mtime_ns)
                linked = getattr(st, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
                if stat.S_ISDIR(st.st_mode) and not linked and not stat.S_ISLNK(st.st_mode):
                    stack.append(item.path)
    return seen


def file_bytes(base):
    return sum(size for kind, size, _ in snapshot(base).values() if kind == stat.S_IFREG)


def make_link(kind, link, target):
    """Create a directory symlink or a junction; True when it exists afterwards."""
    try:
        if kind == "symlink":
            os.symlink(target, link, target_is_directory=True)
        elif os.name == "nt":
            if subprocess.run(["cmd", "/c", "mklink", "/J", link, target], capture_output=True).returncode != 0:
                return False
        else:
            return False
    except (OSError, NotImplementedError):
        return False
    return os.path.lexists(link)


def remove_link(link):
    try:
        os.rmdir(link)
    except OSError:
        pass


_KINDS = None


def link_kinds():
    """The directory-link kinds this machine lets a test create (probed once)."""
    global _KINDS
    if _KINDS is None:
        _KINDS = []
        with tempfile.TemporaryDirectory(prefix="rwf-probe-") as probe:
            target = os.path.join(probe, "target")
            os.mkdir(target)
            for kind in ("symlink", "junction"):
                link = os.path.join(probe, kind)
                if make_link(kind, link, target):
                    _KINDS.append(kind)
                    remove_link(link)
    return list(_KINDS)


@contextlib.contextmanager
def exclusive_lock(path):
    """Hold a file open with no sharing, so that any other open of it fails (Windows)."""
    import ctypes
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateFileW.restype = wintypes.HANDLE
    kernel32.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                                     wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel32.CreateFileW(path, 0x80000000, 0, None, 3, 0x80, None)  # GENERIC_READ, no sharing
    if handle in (None, ctypes.c_void_p(-1).value):
        raise OSError(ctypes.get_last_error(), "CreateFileW failed", path)
    try:
        yield
    finally:
        kernel32.CloseHandle(handle)


# ------------------------------------------------------------------------------------ listing

class ListingTests(unittest.TestCase):
    def test_marked_unmarked_and_loose_items_are_listed_and_the_managed_readme_is_not(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(30), None, None, None))
        fx.folder("marked", marker())
        fx.folder("bare")
        fx.file("loose.txt")
        fx.file("README.md", b"managed")
        report = fx.report(*QUIET)
        self.assertEqual(where(report, "marked"), "review_candidates")
        self.assertEqual(where(report, "bare"), "unmarked")
        self.assertEqual(entry(report, "bare")["code"], "no_marker")
        self.assertEqual(where(report, "loose.txt"), "unmarked")
        self.assertEqual(entry(report, "loose.txt")["code"], "loose_file")
        self.assertIsNone(where(report, "README.md"))
        self.assertTrue(report["counts"]["readme_present"])
        self.assertEqual(report["counts"]["top_level_entries"], 4)

    def test_an_unmarked_item_created_after_now_is_shown_as_in_the_future(self):
        fx = Fixture(self)
        fx.folder("bare")
        code, out, err = fx.run(*QUIET, now="2000-01-01")
        self.assertEqual((code, err), (0, ""))
        self.assertTrue([line for line in out.splitlines() if line.startswith("  - bare") and "(in the future)" in line])

    def test_the_readme_exemption_covers_only_a_regular_file_named_exactly_README_md(self):
        for name, as_folder in (("README.md", True), ("Readme.md", False), ("README.txt", False)):
            with self.subTest(name=name, as_folder=as_folder):
                fx = Fixture(self)
                if as_folder:
                    os.mkdir(os.path.join(fx.root, name))
                else:
                    fx.file(name)
                self.assertEqual(where(fx.report(*QUIET), name), "unmarked")

    def test_text_report_has_the_five_lists_in_order_and_only_candidates_carry_the_review_sentence(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(30), None, None, None))
        fx.folder("cand", marker())
        fx.folder("held", marker(hold={"reason": "user review hold"}))
        fx.folder("creds", marker(credentials=True))
        fx.folder("broken", raw="{")
        fx.folder("bare")
        code, out, err = fx.run(*QUIET)
        self.assertEqual((code, err), (0, ""))
        lines = out.splitlines()
        headings = ["Review candidates (1)", "Held (1)", "Owner disposal only (1)", "Unknown (1)", "Unmarked (1)"]
        positions = [lines.index(heading) for heading in headings]
        self.assertEqual(positions, sorted(positions))
        candidates = [line for line in lines[positions[0] + 1:positions[1]] if line.startswith("  - ")]
        self.assertEqual(len(candidates), 1)
        self.assertTrue(candidates[0].endswith(REVIEW_SENTENCE))
        self.assertEqual(sum(REVIEW_SENTENCE in line for line in lines), 1)
        self.assertTrue(any(line.startswith("  - held |") and "user review hold" in line for line in lines))
        self.assertEqual(lines[-1], "no review trigger fired.")


# ----------------------------------------------------------------------------------- releases

class ReleaseTests(unittest.TestCase):
    def test_a_past_release_date_is_a_candidate_and_a_future_one_is_not(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(1), None, None, None))  # recent activity: a date release ignores it
        fx.folder("past", marker(release=NOW.date(-1)))
        fx.folder("today", marker(release=NOW.date(0)))
        fx.folder("future", marker(release=NOW.date(1)))
        report = fx.report()
        self.assertEqual(where(report, "past"), "review_candidates")
        self.assertEqual(entry(report, "past")["code"], "release_date_passed")
        self.assertEqual(where(report, "today"), "not_due")  # the date has not passed yet
        self.assertEqual(where(report, "future"), "not_due")
        self.assertEqual(entry(report, "future")["code"], "release_date_not_passed")

    def test_a_date_release_needs_no_session_data_but_a_word_release_does(self):
        fx = Fixture(self)  # no database file at all
        fx.folder("dated", marker(release=NOW.date(-1)))
        fx.folder("worded", marker(release="when the change lands"))
        report = fx.report()
        self.assertEqual(report["database"]["status"], "missing")
        self.assertEqual(where(report, "dated"), "review_candidates")
        self.assertEqual(where(report, "worded"), "unknown")
        self.assertEqual(entry(report, "worded")["code"], "database_unavailable")

    def test_session_context_is_shown_for_a_date_release_when_the_database_has_the_session(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(30), None, None, None))
        fx.folder("dated", marker(release=NOW.date(-1)))
        item = entry(fx.report(), "dated")
        self.assertEqual(item["session"]["time_updated"], NOW.ago(30))
        self.assertIn("session ses_a:", fx.run()[1])

    def test_a_word_release_is_a_candidate_only_when_recorded_activity_is_older_than_14_days(self):
        fx = Fixture(self)
        fx.sessions(
            ("old", NOW.ago(30), None, None, None),
            ("recent", NOW.ago(3), None, None, None),
            ("edge", NOW.ago(14), None, None, None),                      # exactly 14 days: not older
            ("just_over", NOW.ago(14, ms=1), None, None, None),           # one millisecond older
            ("late_idle", NOW.ago(40), NOW.ago(20), NOW.ago(2), None),    # the latest of the three is time_idle
        )
        want = {"old": "review_candidates", "recent": "not_due", "edge": "not_due",
                "just_over": "review_candidates", "late_idle": "not_due"}
        for sid in want:
            fx.folder("f-" + sid, marker(session=sid, release="when the change lands"))
        report = fx.report()
        for sid, expected in want.items():
            with self.subTest(sid):
                self.assertEqual(where(report, "f-" + sid), expected)
        self.assertEqual(entry(report, "f-recent")["code"], "session_recent_activity")
        longer = fx.report("--activity-days", "40")
        self.assertEqual(where(longer, "f-old"), "not_due")
        self.assertEqual(where(longer, "f-just_over"), "not_due")

    def test_old_time_updated_with_a_later_time_busy_is_active_or_unknown_and_never_a_candidate(self):
        fx = Fixture(self)
        fx.sessions(
            ("running", NOW.ago(60), NOW.ago(1), NOW.ago(5), None),   # busy later than idle: an execution
            ("interrupted", NOW.ago(60), NOW.ago(1), None, None),     # shutdown interruption: busy, never idle
        )
        for sid in ("running", "interrupted"):
            fx.folder("w-" + sid, marker(session=sid, release="when it lands"))
            fx.folder("d-" + sid, marker(session=sid, release=NOW.date(-1)))  # listed whatever the session says
        report = fx.report()
        for sid in ("running", "interrupted"):
            with self.subTest(sid):
                self.assertEqual(where(report, "w-" + sid), "not_due")
                self.assertEqual(entry(report, "w-" + sid)["code"], "session_active_or_unknown")
                self.assertTrue(entry(report, "w-" + sid)["session"]["active_or_unknown"])
                self.assertEqual(where(report, "d-" + sid), "review_candidates")
                self.assertTrue(entry(report, "d-" + sid)["session"]["active_or_unknown"])
        out = fx.run(*QUIET)[1]
        self.assertIn("[active or unknown]", out)
        self.assertNotRegex(out, r"(?<!time_)idle")  # no session is ever labelled idle

    def test_equal_busy_and_idle_times_are_not_labelled_active_or_unknown(self):
        # CP section 3.13 says "missing or earlier": a tie is neither. Pinned so a change is deliberate.
        fx = Fixture(self)
        fx.sessions(("tie", NOW.ago(60), NOW.ago(40), NOW.ago(40), None))
        fx.folder("tied", marker(session="tie", release="when it lands"))
        report = fx.report()
        self.assertEqual(where(report, "tied"), "review_candidates")
        self.assertFalse(entry(report, "tied")["session"]["active_or_unknown"])

    def test_an_archived_session_that_is_still_busy_is_not_treated_as_idle(self):
        fx = Fixture(self)
        fx.sessions(
            ("archived_busy", NOW.ago(60), NOW.ago(5), None, NOW.ago(30)),
            ("archived_quiet", NOW.ago(60), None, None, NOW.ago(30)),  # the control: identical, but not busy
        )
        fx.folder("busy", marker(session="archived_busy", release="when done"))
        fx.folder("quiet", marker(session="archived_quiet", release="when done"))
        report = fx.report()
        self.assertEqual(where(report, "busy"), "not_due")
        self.assertTrue(entry(report, "busy")["session"]["active_or_unknown"])
        self.assertEqual(entry(report, "busy")["session"]["time_archived"], NOW.ago(30))
        self.assertEqual(where(report, "quiet"), "review_candidates")  # archived is context, not a decision

    def test_a_stale_busy_session_with_no_later_idle_still_protects_word_and_image_items(self):
        # Audit R-M2: the busy flag protects whatever the age of the recorded times. A busy flag set 40 days
        # ago with no later idle (an interrupted shutdown, or a run still going) is never a candidate; the
        # control is identical except that the session went idle after it.
        fx = Fixture(self)
        fx.sessions(
            ("ses_stale_busy", NOW.ago(60), NOW.ago(40), None, None),
            ("ses_stale_quiet", NOW.ago(60), NOW.ago(40), NOW.ago(39), None),
        )
        fx.folder("w-busy", marker(session="ses_stale_busy", release="when it lands"))
        fx.folder("w-quiet", marker(session="ses_stale_quiet", release="when it lands"))
        images = fx.folder("images")
        for sid in ("ses_stale_busy", "ses_stale_quiet"):
            fx.folder(sid, parent=images)
        report = fx.report()
        for name in ("w-busy", "images\\ses_stale_busy"):
            with self.subTest(name):
                self.assertEqual(where(report, name), "not_due")
                self.assertEqual(entry(report, name)["code"], "session_active_or_unknown")
                self.assertTrue(entry(report, name)["session"]["active_or_unknown"])
        for name in ("w-quiet", "images\\ses_stale_quiet"):
            with self.subTest(name):
                self.assertEqual(where(report, name), "review_candidates")
                self.assertEqual(entry(report, name)["code"], "old_recorded_activity")


# ---------------------------------------------------------------------- holds and credentials

class HoldAndCredentialsTests(unittest.TestCase):
    def test_an_active_hold_is_never_a_candidate_and_an_expired_until_is_flagged_and_stays_held(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        holds = {
            "no-until": {"reason": "user review hold"},
            "future-until": {"reason": "r", "until": NOW.date(5)},
            "today-until": {"reason": "r", "until": NOW.date(0)},
            "expired-until": {"reason": "r", "until": NOW.date(-1)},
        }
        for name, hold in holds.items():  # a passed date and an old session: all else says "candidate"
            fx.folder(name, marker(hold=hold))
            fx.folder(name + "-word", marker(hold=hold, release="when done"))
        report = fx.report()
        self.assertEqual(report["lists"]["review_candidates"], [])
        for name in holds:
            for suffix in ("", "-word"):
                with self.subTest(name + suffix):
                    self.assertEqual(where(report, name + suffix), "held")
                    self.assertEqual(entry(report, name + suffix)["hold_expired"], name == "expired-until")
        flagged = [line for line in fx.run(*QUIET)[1].splitlines() if "hold expired, review" in line]
        self.assertEqual(sorted(line.split(" | ")[0] for line in flagged),
                         ["  - expired-until", "  - expired-until-word"])
        self.assertIn("user review hold", fx.run(*QUIET)[1])

    def test_credentials_true_is_owner_disposal_only(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("secret", marker(credentials=True))                              # past date, old session
        fx.folder("secret-held", marker(credentials=True, hold={"reason": "r"}))   # credentials come first
        fx.folder("plain", marker(credentials=False))                              # the control
        report = fx.report()
        self.assertEqual(where(report, "secret"), "owner_disposal_only")
        self.assertEqual(entry(report, "secret")["code"], "credentials")
        self.assertEqual(where(report, "secret-held"), "owner_disposal_only")
        self.assertEqual(where(report, "plain"), "review_candidates")

    def test_two_items_identical_except_for_a_hold_only_the_other_is_a_candidate(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        for kind, release in (("date", NOW.date(-1)), ("words", "when it lands")):
            body = marker(release=release)
            held_body = dict(body, hold={"reason": "user review hold"})
            self.assertEqual({k: v for k, v in held_body.items() if k != "hold"}, body)
            fx.folder("pair-a-" + kind, body)
            fx.folder("pair-b-" + kind, held_body)
        report = fx.report()
        for kind in ("date", "words"):
            with self.subTest(kind):
                self.assertEqual(where(report, "pair-a-" + kind), "review_candidates")
                self.assertEqual(where(report, "pair-b-" + kind), "held")

    def test_extra_keys_in_a_marker_or_a_hold_are_ignored(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("extra-marker-key", marker(notes="anything"))
        fx.folder("extra-hold-key", marker(hold={"reason": "r", "set_by": "someone"}))
        report = fx.report()
        self.assertEqual(where(report, "extra-marker-key"), "review_candidates")
        self.assertEqual(where(report, "extra-hold-key"), "held")

    def test_a_non_empty_string_hold_as_interlink_writes_it_is_held_with_its_reason_and_no_date(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        text = "released only by Interlink's exact-exit repair"
        for kind, release in (("date", NOW.date(-1)), ("words", "when it lands")):  # each is a candidate without a hold
            fx.folder("string-" + kind, marker(release=release, hold=text))
            fx.folder("nohold-" + kind, marker(release=release))                   # the confusable twin: no hold at all
            fx.folder("blank-" + kind, marker(release=release, hold="   "))        # a blank string is not a hold
        fx.folder("string-spaced", marker(hold="  keep as written  "))
        report = fx.report()
        for kind in ("date", "words"):
            with self.subTest(kind):
                held = entry(report, "string-" + kind)
                self.assertEqual(where(report, "string-" + kind), "held")
                self.assertEqual((held["code"], held["reason"]), ("hold", "hold: " + text))
                self.assertEqual(held["marker"]["hold"], {"reason": text, "until": None})
                self.assertFalse(held["hold_expired"])
                self.assertEqual(where(report, "nohold-" + kind), "review_candidates")
                self.assertEqual(where(report, "blank-" + kind), "unknown")
                self.assertEqual(entry(report, "blank-" + kind)["code"], "hold_malformed")
        self.assertEqual(where(report, "string-spaced"), "held")
        self.assertEqual(entry(report, "string-spaced")["marker"]["hold"], {"reason": "  keep as written  ", "until": None})
        self.assertEqual([i["name"] for i in report["lists"]["held"]], ["string-date", "string-spaced", "string-words"])
        lines = [line for line in fx.run(*QUIET)[1].splitlines() if line.startswith("  - string-date | ")]
        self.assertEqual(len(lines), 1)
        self.assertIn("hold: " + text, lines[0])
        self.assertNotIn(" until ", lines[0])


# --------------------------------------------------------------------------------- unknown

class UnknownTests(unittest.TestCase):
    def test_a_malformed_marker_or_hold_is_unknown_and_never_a_candidate(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        cases = {  # every one would be a candidate if the defect were ignored
            "not-json": ("{not json", "marker_malformed"),
            "empty-file": ("", "marker_malformed"),
            "array": ("[]", "marker_malformed"),
            "string": ('"ses_a"', "marker_malformed"),
            "no-session": (json.dumps(marker(session=DROP)), "marker_malformed"),
            "no-project": (json.dumps(marker(project=DROP)), "marker_malformed"),
            "no-purpose": (json.dumps(marker(purpose=DROP)), "marker_malformed"),
            "no-release": (json.dumps(marker(release=DROP)), "marker_malformed"),
            "blank-purpose": (json.dumps(marker(purpose="   ")), "marker_malformed"),
            "numeric-session": (json.dumps(marker(session=5)), "marker_malformed"),
            "null-release": (json.dumps(marker(release=None)), "marker_malformed"),
            "credentials-string": (json.dumps(marker(credentials="yes")), "marker_malformed"),
            "impossible-date": (json.dumps(marker(release="2026-02-30")), "marker_malformed"),
            # a non-empty string is a valid hold (Interlink writes one), so only blank and non-string holds are here
            "hold-empty-string": (json.dumps(marker(hold="")), "hold_malformed"),
            "hold-blank-string": (json.dumps(marker(hold="   ")), "hold_malformed"),
            "hold-number": (json.dumps(marker(hold=7)), "hold_malformed"),
            "hold-true": (json.dumps(marker(hold=True)), "hold_malformed"),
            "hold-null": (json.dumps(marker(hold=None)), "hold_malformed"),
            "hold-list": (json.dumps(marker(hold=["keep"])), "hold_malformed"),
            "hold-no-reason": (json.dumps(marker(hold={})), "hold_malformed"),
            "hold-blank-reason": (json.dumps(marker(hold={"reason": " "})), "hold_malformed"),
            "hold-until-words": (json.dumps(marker(hold={"reason": "r", "until": "soon"})), "hold_malformed"),
            "hold-until-null": (json.dumps(marker(hold={"reason": "r", "until": None})), "hold_malformed"),
            "hold-until-impossible": (json.dumps(marker(hold={"reason": "r", "until": "2026-13-01"})),
                                      "hold_malformed"),
        }
        for name, (raw, _) in cases.items():
            fx.folder(name, raw=raw)
        fx.folder("control", marker())  # the valid base the defects were cut from
        report = fx.report()
        self.assertEqual([i["name"] for i in report["lists"]["review_candidates"]], ["control"])
        for name, (_, code) in cases.items():
            with self.subTest(name):
                self.assertEqual(where(report, name), "unknown")
                self.assertEqual(entry(report, name)["code"], code)

    def test_a_marker_with_a_utf8_byte_order_mark_is_read(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("bom", raw=b"\xef\xbb\xbf" + json.dumps(marker()).encode("utf-8"))
        self.assertEqual(where(fx.report(), "bom"), "review_candidates")

    def test_an_oversized_marker_is_unknown_and_not_parsed(self):
        fx = Fixture(self)
        fx.folder("huge", raw=json.dumps(marker(purpose="x" * (rwf.MAX_MARKER_BYTES + 10))))
        report = fx.report()
        self.assertEqual(where(report, "huge"), "unknown")
        self.assertEqual(entry(report, "huge")["code"], "marker_unreadable")

    def test_an_owner_json_that_is_not_a_regular_file_is_unknown_and_not_read(self):
        fx = Fixture(self)
        os.makedirs(os.path.join(fx.root, "dir-marker", "owner.json"))
        with tracked_io() as (opened, _):
            report = fx.report()
        self.assertEqual(where(report, "dir-marker"), "unknown")
        self.assertEqual(entry(report, "dir-marker")["code"], "marker_unreadable")
        self.assertIn("not a regular file", entry(report, "dir-marker")["reason"])
        self.assertEqual(opened, [])

    @unittest.skipUnless(os.name == "nt", "needs Windows file-sharing semantics")
    def test_a_marker_that_cannot_be_opened_is_unknown(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        locked = fx.folder("locked", marker())
        fx.folder("control", marker())
        path = os.path.join(locked, "owner.json")
        with exclusive_lock(path):
            try:
                open(path, "rb").close()
            except OSError:
                pass
            else:
                self.skipTest("the exclusive lock did not block a second open on this machine")
            report = fx.report()
        self.assertEqual(where(report, "locked"), "unknown")
        self.assertEqual(entry(report, "locked")["code"], "marker_unreadable")
        self.assertEqual(where(report, "control"), "review_candidates")

    def test_a_marker_naming_a_session_the_database_lacks_is_unknown(self):
        fx = Fixture(self)
        fx.sessions(("ses_other", NOW.ago(60), None, None, None))
        fx.folder("dated", marker(session="ses_gone"))  # past date: a candidate if the session were not missing
        fx.folder("worded", marker(session="ses_gone", release="when done"))
        fx.folder("present", marker(session="ses_other"))  # the control
        fx.folder("held-gone", marker(session="ses_gone", hold={"reason": "r"}))  # a hold is decided first
        fx.folder("creds-gone", marker(session="ses_gone", credentials=True))
        report = fx.report()
        for name in ("dated", "worded"):
            self.assertEqual(where(report, name), "unknown")
            self.assertEqual(entry(report, name)["code"], "session_not_in_database")
        self.assertEqual(where(report, "present"), "review_candidates")
        self.assertEqual(where(report, "held-gone"), "held")
        self.assertEqual(where(report, "creds-gone"), "owner_disposal_only")

    def test_a_missing_unreadable_or_wrong_database_leaves_session_dependent_items_in_unknown(self):
        def not_a_database(fx):
            fx.write(fx.db, b"this is not a database " * 300)

        def other_tables_only(fx):
            connection = sqlite3.connect(fx.db)
            connection.execute("CREATE TABLE session (id TEXT, time_updated INTEGER)")
            connection.commit()
            connection.close()

        def missing_columns(fx):
            connection = sqlite3.connect(fx.db)
            connection.execute("CREATE TABLE session_v2 (id TEXT, time_updated INTEGER)")
            connection.commit()
            connection.close()

        cases = {  # name: (prepare, pass --db, expected status)
            "missing": (lambda fx: None, True, "missing"),
            "not configured": (lambda fx: None, False, "not_configured"),
            "unreadable": (not_a_database, True, "unreadable"),
            "no session_v2 table": (other_tables_only, True, "no_table"),
            "session_v2 without the columns": (missing_columns, True, "no_table"),
            "a folder": (lambda fx: os.mkdir(fx.db), True, "unreadable"),
        }
        for name, (prepare, give_db, status) in cases.items():
            with self.subTest(name):
                fx = Fixture(self)
                prepare(fx)
                fx.folder("word", marker(release="when done"))
                fx.folder("dated", marker(release=NOW.date(-1)))      # needs no session data
                fx.folder("held", marker(hold={"reason": "r"}))
                fx.folder("creds", marker(credentials=True))
                os.makedirs(os.path.join(fx.root, "images", "ses_a"))
                report = fx.report(db=give_db)
                self.assertEqual(report["database"]["status"], status)
                self.assertEqual(where(report, "word"), "unknown")
                self.assertEqual(entry(report, "word")["code"], "database_unavailable")
                self.assertEqual(where(report, "images\\ses_a"), "unknown")
                self.assertEqual([i["name"] for i in report["lists"]["review_candidates"]], ["dated"])
                self.assertEqual(where(report, "held"), "held")
                self.assertEqual(where(report, "creds"), "owner_disposal_only")

    def test_unusable_session_rows_are_unknown_for_a_word_release(self):
        fx = Fixture(self)
        fx.sessions(("nulls", None, None, None, None), ("texty", "yesterday", None, None, None))
        fx.folder("w-nulls", marker(session="nulls", release="when done"))
        fx.folder("w-texty", marker(session="texty", release="when done"))
        fx.folder("d-texty", marker(session="texty", release=NOW.date(-1)))  # a date release needs no times
        report = fx.report()
        self.assertEqual(entry(report, "w-nulls")["code"], "session_no_activity")
        self.assertEqual(entry(report, "w-texty")["code"], "session_row_invalid")
        self.assertEqual(where(report, "d-texty"), "review_candidates")
        self.assertFalse(entry(report, "d-texty")["session"]["valid"])


# ---------------------------------------------------------------------------------- images

class ImagesTests(unittest.TestCase):
    def build(self):
        fx = Fixture(self)
        fx.sessions(
            ("ses_old", NOW.ago(40), None, None, None),
            ("ses_new", NOW.ago(1), None, None, None),
            ("ses_busy", NOW.ago(40), NOW.ago(2), None, None),
        )
        images = os.path.join(fx.root, "images")
        for sid in ("ses_old", "ses_new", "ses_busy", "ses_gone"):
            os.makedirs(os.path.join(images, sid))
        fx.file("stray.png", parent=images)
        # Decoys inside the children: reading any of them would change what is reported.
        old = os.path.join(images, "ses_old")
        fx.write(os.path.join(old, "owner.json"), "{not json")
        fx.write(os.path.join(old, "blob.bin"), os.urandom(512))
        fx.write(os.path.join(old, "locked.bin"), b"held open by the test on Windows")
        os.makedirs(os.path.join(old, "deep", "deeper"))
        fx.file("inner.txt", parent=os.path.join(old, "deep", "deeper"))
        fx.write(os.path.join(images, "ses_new", "owner.json"), json.dumps(marker(credentials=True)))
        fx.write(os.path.join(images, "ses_busy", "owner.json"), json.dumps(marker(hold={"reason": "decoy"})))
        fx.folder("kept", marker(session="ses_old"))  # a real top-level marker: the positive control
        return fx, images

    def test_children_are_classified_from_their_names_alone_with_nothing_inside_them_opened(self):
        fx, images = self.build()
        with contextlib.ExitStack() as stack:
            if os.name == "nt":  # an unreadable file inside a child must change nothing either
                stack.enter_context(exclusive_lock(os.path.join(images, "ses_old", "locked.bin")))
            with tracked_io() as (opened, listed):
                code, out, err = fx.run("--json")
        self.assertEqual((code, err), (0, ""))
        report = json.loads(out)
        want = {"images\\ses_old": "review_candidates", "images\\ses_new": "not_due",
                "images\\ses_busy": "not_due", "images\\ses_gone": "unknown", "images\\stray.png": "unknown"}
        for name, expected in want.items():
            with self.subTest(name):
                self.assertEqual(where(report, name), expected)
        self.assertTrue(entry(report, "images\\ses_busy")["session"]["active_or_unknown"])
        self.assertEqual(entry(report, "images\\ses_gone")["code"], "session_not_in_database")
        self.assertEqual(entry(report, "images\\stray.png")["code"], "not_a_folder")
        self.assertEqual(report["counts"]["images_session_folders"], 4)
        self.assertEqual(report["lists"]["owner_disposal_only"], [])  # the decoy markers changed nothing
        self.assertEqual(report["lists"]["held"], [])
        self.assertEqual(where(report, "kept"), "review_candidates")
        # Only the work folder and images were listed; the one real top-level marker was the only file opened.
        self.assertEqual(sorted(listed), sorted([norm(fx.root), norm(images)]))
        self.assertEqual(opened, [norm(os.path.join(fx.root, "kept", "owner.json"))])

    def test_the_images_folder_needs_no_marker_and_is_never_unmarked(self):
        fx = Fixture(self)
        os.makedirs(os.path.join(fx.root, "images"))
        report = fx.report("--unmarked-days", "0")
        self.assertIsNone(where(report, "images"))
        self.assertEqual(report["lists"]["unmarked"], [])
        self.assertEqual(report["counts"]["images_session_folders"], 0)
        self.assertEqual(report["review_due"], [])

    def test_a_file_named_images_is_an_ordinary_unmarked_item(self):
        fx = Fixture(self)
        fx.file("images")
        self.assertEqual(where(fx.report(*QUIET), "images"), "unmarked")

    def test_only_a_folder_named_exactly_images_is_the_images_exception(self):
        fx = Fixture(self)
        os.makedirs(os.path.join(fx.root, "Images", "ses_a"))
        report = fx.report(*QUIET)
        self.assertEqual(where(report, "Images"), "unmarked")
        self.assertIsNone(report["counts"]["images_session_folders"])


# --------------------------------------------------------------------------------- reparse

class LinkDetectionTests(unittest.TestCase):
    """The reparse attribute is honoured on its own. Other kinds of reparse point (OneDrive placeholders,
    deduplicated files) cannot be created here without privilege, so the pure checks get synthetic stat
    results; the real symlink and junction cases are in ReparseTests."""

    @staticmethod
    def fake(attributes=0, mode=stat.S_IFREG, tag=0):
        return types.SimpleNamespace(st_file_attributes=attributes, st_mode=mode, st_reparse_tag=tag)

    def test_the_reparse_attribute_alone_marks_a_link(self):
        flag = stat.FILE_ATTRIBUTE_REPARSE_POINT
        self.assertTrue(rwf.link_in_stat(self.fake(flag, stat.S_IFREG)))
        self.assertTrue(rwf.link_in_stat(self.fake(flag | stat.FILE_ATTRIBUTE_DIRECTORY, stat.S_IFDIR)))
        self.assertTrue(rwf.link_in_stat(self.fake(0, stat.S_IFLNK)))
        self.assertFalse(rwf.link_in_stat(self.fake(stat.FILE_ATTRIBUTE_ARCHIVE, stat.S_IFREG)))
        self.assertFalse(rwf.link_in_stat(self.fake(stat.FILE_ATTRIBUTE_DIRECTORY, stat.S_IFDIR)))
        self.assertFalse(rwf.link_in_stat(types.SimpleNamespace(st_mode=stat.S_IFREG)))  # no Windows field

    def test_the_note_for_an_unfamiliar_reparse_point_names_its_tag(self):
        with tempfile.TemporaryDirectory() as folder:  # an ordinary folder: only the attribute can flag it
            flagged = self.fake(stat.FILE_ATTRIBUTE_REPARSE_POINT, stat.S_IFREG, 0x9000001A)
            self.assertEqual(rwf.reparse_note(folder, flagged), "tag 0x9000001A")
            self.assertIsNone(rwf.reparse_note(folder, self.fake(stat.FILE_ATTRIBUTE_ARCHIVE, stat.S_IFREG)))


class ReparseTests(unittest.TestCase):
    def need_kinds(self):
        kinds = link_kinds()
        if not kinds:
            self.skipTest("this machine lets the test create neither a directory symlink nor a junction")
        return kinds

    def make_target(self, fx):
        """A folder outside the work folder: a valid marker, a 5000-byte file and a nested marker."""
        target = os.path.join(fx.base, "target")
        fx.folder("inner", marker(purpose="TARGET-PURPOSE-MARK"), parent=target)
        fx.write(os.path.join(target, "owner.json"), json.dumps(marker(purpose="TARGET-PURPOSE-MARK")))
        fx.write(os.path.join(target, "big.bin"), b"x" * 5000)
        return target

    def test_a_top_level_reparse_point_is_listed_without_being_followed(self):
        kinds = self.need_kinds()
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        target = self.make_target(fx)
        plain = fx.folder("plain", marker())  # a marked sibling: the positive control for the tracker
        names = {}
        for kind in kinds:
            link = os.path.join(fx.root, "linked-" + kind)
            self.assertTrue(make_link(kind, link, target))
            self.addCleanup(remove_link, link)
            names[kind] = "linked-" + kind
        expected_bytes = file_bytes(fx.root)  # a walk that does not follow links
        with tracked_io() as (opened, listed):
            code, out, err = fx.run("--json", "--size")
        self.assertEqual((code, err), (0, ""))
        report = json.loads(out)
        for kind, name in names.items():
            with self.subTest(kind):
                item = entry(report, name)
                self.assertEqual(where(report, name), "unknown")
                self.assertEqual((item["code"], item["kind"]), ("reparse_point", "link"))
                self.assertIn("reparse point; not followed", item["reason"])
        self.assertNotIn("TARGET-PURPOSE-MARK", out)
        self.assertEqual(where(report, "plain"), "review_candidates")
        self.assertIn(norm(os.path.join(plain, "owner.json")), opened)  # the tracker sees real opens
        self.assertIn(norm(plain), listed)                                 # and real folder listings
        self.assertFalse([p for p in opened + listed if inside(p, target)])
        self.assertEqual(report["size"]["total_bytes"], expected_bytes)    # the target's 5000 bytes are not in it
        self.assertEqual(report["size"]["links_not_followed"], len(kinds))
        self.assertIn("reparse point; not followed", fx.run(*QUIET)[1])

    def test_an_owner_json_that_is_a_reparse_point_is_not_read(self):
        for kind in self.need_kinds():
            with self.subTest(kind):
                fx = Fixture(self)
                target = os.path.join(fx.base, "marker-target")
                os.mkdir(target)
                holder = fx.folder("holder")
                link = os.path.join(holder, "owner.json")
                self.assertTrue(make_link(kind, link, target))
                self.addCleanup(remove_link, link)
                with tracked_io() as (opened, _):
                    report = fx.report()
                self.assertEqual(where(report, "holder"), "unknown")
                self.assertEqual(entry(report, "holder")["code"], "marker_unreadable")
                self.assertIn("reparse point", entry(report, "holder")["reason"])
                self.assertEqual(opened, [])

    def test_a_reparse_point_under_images_is_unknown_and_not_followed(self):
        for kind in self.need_kinds():
            with self.subTest(kind):
                fx = Fixture(self)
                fx.sessions(("ses_a", NOW.ago(60), None, None, None))
                target = self.make_target(fx)
                images = os.path.join(fx.root, "images")
                os.makedirs(os.path.join(images, "ses_a"))
                link = os.path.join(images, "ses_linked")
                self.assertTrue(make_link(kind, link, target))
                self.addCleanup(remove_link, link)
                with tracked_io() as (opened, listed):
                    report = fx.report()
                self.assertEqual(where(report, "images\\ses_a"), "review_candidates")
                self.assertEqual(where(report, "images\\ses_linked"), "unknown")
                self.assertEqual(entry(report, "images\\ses_linked")["code"], "reparse_point")
                self.assertFalse([p for p in opened + listed if inside(p, target)])

    def test_a_root_that_is_itself_a_reparse_point_is_refused(self):
        for kind in self.need_kinds():
            with self.subTest(kind):
                fx = Fixture(self)
                link = os.path.join(fx.base, "root-link")
                self.assertTrue(make_link(kind, link, fx.root))
                self.addCleanup(remove_link, link)
                code, out, err = fx.run(root=link)
                self.assertEqual((code, out), (2, ""))
                self.assertIn("reparse point", err)

    def test_the_size_walk_does_not_follow_a_reparse_point_inside_a_tree(self):
        kinds = self.need_kinds()
        fx = Fixture(self)
        target = self.make_target(fx)
        data = fx.folder("data", marker())
        fx.file("own.bin", b"z" * 300, parent=data)
        nested = os.path.join(data, "sub", "deeper")
        os.makedirs(nested)
        for kind in kinds:
            link = os.path.join(nested, "link-" + kind)
            self.assertTrue(make_link(kind, link, target))
            self.addCleanup(remove_link, link)
        with tracked_io() as (opened, listed):
            report = fx.report("--size")
        size = report["size"]
        self.assertEqual(size["total_bytes"], file_bytes(fx.root))  # the target's 5000+ bytes are not in it
        self.assertEqual(entry(report, "data")["size_bytes"], file_bytes(data))
        self.assertEqual((size["links_not_followed"], size["unreadable_entries"]), (len(kinds), 0))
        self.assertIn(norm(nested), listed)  # the walk did reach the folder holding the links
        self.assertFalse([p for p in opened + listed if inside(p, target)])


# --------------------------------------------------------------------------------- triggers

class TriggerTests(unittest.TestCase):
    def test_the_item_count_trigger_fires_only_above_the_limit(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        for n in range(3):
            fx.folder("m%d" % n, marker())
        fx.file("README.md")  # four top-level entries in all
        for limit, fires in ((4, False), (3, True)):
            with self.subTest(limit=limit):
                report = fx.report("--max-items", str(limit), *QUIET)
                self.assertEqual([t["trigger"] for t in report["review_due"]], ["max_items"] if fires else [])
        last = fx.run("--max-items", "3", *QUIET)[1].splitlines()[-1]
        self.assertTrue(last.startswith("review due:"), last)
        self.assertIn("4 top-level items (limit 3)", last)
        self.assertNotIn("review due", fx.run("--max-items", "4", *QUIET)[1])

    def test_the_size_trigger_fires_only_above_the_limit_and_only_with_size(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.file("payload.bin", b"x" * 3000, parent=fx.folder("data", marker()))
        fx.file("loose.bin", b"y" * 777)
        total = file_bytes(fx.root)
        at_limit = fx.report("--size", "--max-gb", repr(total / GIB), *QUIET)  # exact: a power-of-two scale
        self.assertEqual(at_limit["size"]["total_bytes"], total)
        self.assertEqual(at_limit["review_due"], [])
        over = fx.report("--size", "--max-gb", repr((total - 1) / GIB), *QUIET)
        self.assertEqual([t["trigger"] for t in over["review_due"]], ["max_gb"])
        unmeasured = fx.report("--max-gb", "0", *QUIET)  # without --size nothing is measured, so nothing fires
        self.assertFalse(unmeasured["size"]["measured"])
        self.assertEqual(unmeasured["review_due"], [])
        last = fx.run("--size", "--max-gb", "0", *QUIET)[1].splitlines()[-1]
        self.assertTrue(last.startswith("review due:") and "in total (limit 0 GB)" in last, last)

    def test_size_covers_every_top_level_entry_including_images_and_the_readme(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.file("payload.bin", b"a" * 1000, parent=fx.folder("marked", marker()))
        fx.file("payload.bin", b"b" * 2000, parent=fx.folder("bare"))
        fx.file("loose.bin", b"c" * 300)
        fx.file("README.md", b"d" * 40)
        images = os.path.join(fx.root, "images")
        fx.file("payload.bin", b"e" * 5000, parent=fx.folder("ses_a", parent=images))
        fx.file("stray.png", b"f" * 70, parent=images)
        report = fx.report("--size", *QUIET)
        self.assertEqual(report["size"]["total_bytes"], file_bytes(fx.root))
        for name, path in (("marked", fx.root), ("bare", fx.root), ("loose.bin", fx.root),
                           ("images\\ses_a", images), ("images\\stray.png", images)):
            with self.subTest(name):
                actual = os.path.join(path, name.split("\\")[-1])
                expected = file_bytes(actual) if os.path.isdir(actual) else os.path.getsize(actual)
                self.assertEqual(entry(report, name)["size_bytes"], expected)
        self.assertIsNone(entry(fx.report(), "bare")["size_bytes"])  # without --size nothing is measured

    def test_the_unmarked_age_trigger_fires_only_above_the_limit(self):
        for label, make in (("folder", lambda fx: fx.folder("unmarked-item")),
                            ("loose file", lambda fx: fx.file("unmarked-item"))):
            with self.subTest(label):
                fx = Fixture(self)
                fx.folder("old-marked", marker())  # marked items never count for this trigger
                st = os.lstat(make(fx))
                born = getattr(st, "st_birthtime", st.st_ctime)

                def at(offset):
                    return datetime.fromtimestamp(born + 2 * 86400 + offset, timezone.utc).isoformat()

                just_under = fx.report("--unmarked-days", "2", now=at(-5))
                self.assertEqual(just_under["review_due"], [])
                just_over = fx.report("--unmarked-days", "2", now=at(5))
                self.assertEqual([t["trigger"] for t in just_over["review_due"]], ["unmarked_age"])
                self.assertIn("unmarked-item", just_over["review_due"][0]["detail"])

    def test_a_trigger_never_moves_an_item_between_lists(self):
        later = Clock(datetime.now(timezone.utc) + timedelta(days=3))  # the unmarked items are ~3 days old
        fx = Fixture(self, clock=later)
        fx.sessions(("ses_old", later.ago(40), None, None, None), ("ses_new", later.ago(1), None, None, None),
                    ("ses_busy", later.ago(40), later.ago(2), None, None))
        past = later.date(-1)
        fx.folder("cand", marker(later, session="ses_old", release=past))
        fx.folder("word-cand", marker(later, session="ses_old", release="when done"))
        fx.folder("future", marker(later, session="ses_new", release=later.date(5)))
        fx.folder("held", marker(later, session="ses_old", release=past, hold={"reason": "r"}))
        fx.folder("creds", marker(later, session="ses_old", release=past, credentials=True))
        fx.folder("broken", raw="{")
        fx.folder("bare")
        fx.file("loose.txt")
        fx.file("README.md")
        for sid in ("ses_old", "ses_new", "ses_busy", "ses_gone"):
            os.makedirs(os.path.join(fx.root, "images", sid))
        quiet = fx.report(*QUIET)
        loud = fx.report("--max-items", "1", "--size", "--max-gb", "0", "--unmarked-days", "0")
        self.assertEqual(quiet["review_due"], [])
        self.assertEqual(sorted(t["trigger"] for t in loud["review_due"]), ["max_gb", "max_items", "unmarked_age"])

        def shape(report):
            lists = {key: [(i["name"], i["code"], i["reason"]) for i in report["lists"][key]] for key in LIST_KEYS}
            return lists, [(i["name"], i["code"]) for i in report["not_due"]]

        self.assertTrue(all(shape(quiet)[0][key] for key in LIST_KEYS) and shape(quiet)[1])  # not vacuous
        self.assertEqual(shape(quiet), shape(loud))
        last = fx.run("--max-items", "1", "--size", "--max-gb", "0", "--unmarked-days", "0")[1].splitlines()[-1]
        self.assertTrue(last.startswith("review due:"), last)
        for phrase in ("top-level items", "in total", "unmarked item(s) older than"):
            self.assertIn(phrase, last)


# ----------------------------------------------------------------------- no writes, database use

class DiskAndDatabaseTests(unittest.TestCase):
    def test_the_snapshot_helper_can_tell_when_something_changed(self):
        fx = Fixture(self)
        path = fx.file("a.txt", b"one")
        before = snapshot(fx.base)
        fx.file("a.txt", b"one!")
        self.assertNotEqual(snapshot(fx.base), before)  # size
        before = snapshot(fx.base)
        os.utime(path, ns=(1, 1))
        self.assertNotEqual(snapshot(fx.base), before)  # mtime
        before = snapshot(fx.base)
        fx.file("b.txt")
        self.assertNotEqual(snapshot(fx.base), before)  # a new file

    def test_a_run_writes_renames_and_deletes_nothing(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None), ("ses_busy", NOW.ago(60), NOW.ago(2), None, None))
        fx.folder("cand", marker())
        fx.folder("held", marker(hold={"reason": "r"}))
        fx.folder("creds", marker(credentials=True))
        fx.folder("broken", raw="{")
        fx.folder("bare")
        fx.file("loose.txt")
        fx.file("README.md")
        os.makedirs(os.path.join(fx.root, "images", "ses_a"))
        os.makedirs(os.path.join(fx.root, "images", "ses_busy"))
        kinds = link_kinds()
        if kinds:
            link = os.path.join(fx.root, "a-link")
            make_link(kinds[0], link, fx.dbdir)
            self.addCleanup(remove_link, link)
        before = snapshot(fx.base)
        for args in ((), ("--json",), ("--size",), ("--json", "--size")):
            self.assertEqual(fx.run(*args)[0], 0)
        self.assertEqual(snapshot(fx.base), before)

    def test_the_database_is_opened_read_only_never_immutable_and_only_the_wanted_rows_are_read(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None), ("ses_img", NOW.ago(60), None, None, None),
                    ("ses_unrelated", NOW.ago(60), None, None, None))
        fx.folder("m", marker(session="ses_a"))
        os.makedirs(os.path.join(fx.root, "images", "ses_img"))
        uris, statements = [], []
        real_connect = sqlite3.connect

        def spy(database, *args, **kwargs):
            uris.append(database)
            connection = real_connect(database, *args, **kwargs)
            connection.set_trace_callback(statements.append)
            return connection

        with mock.patch.object(sqlite3, "connect", spy):
            report = fx.report()
        self.assertEqual(where(report, "m"), "review_candidates")
        self.assertEqual(len(uris), 1)
        self.assertTrue(uris[0].startswith("file:") and "mode=ro" in uris[0], uris[0])
        self.assertNotIn("immutable", uris[0])
        self.assertTrue(statements)
        for statement in statements:
            self.assertRegex(statement, r"^(SELECT|PRAGMA table_info)", statement)
        selects = "\n".join(s for s in statements if s.startswith("SELECT"))
        self.assertIn("WHERE id IN", selects)
        self.assertIn("ses_a", selects)
        self.assertIn("ses_img", selects)
        self.assertNotIn("ses_unrelated", selects)

    def test_a_database_held_open_by_a_writer_in_wal_mode_is_read_including_uncheckpointed_rows(self):
        # The live database is open in the service in WAL mode while the report reads it.
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        writer = sqlite3.connect(fx.db)
        self.addCleanup(writer.close)
        self.assertEqual(writer.execute("PRAGMA journal_mode=WAL").fetchone()[0], "wal")
        writer.execute("INSERT INTO session_v2 (id, time_updated) VALUES ('ses_wal', ?)", (NOW.ago(60),))
        writer.commit()
        self.assertGreater(os.path.getsize(fx.db + "-wal"), 0)  # the row is in the log, not yet in the file
        fx.folder("from-wal", marker(session="ses_wal", release="when done"))
        report = fx.report()
        self.assertEqual(report["database"]["status"], "ok")
        self.assertEqual(where(report, "from-wal"), "review_candidates")

    def test_reading_a_cleanly_closed_wal_database_adds_at_most_sqlites_own_empty_sidecars(self):
        # With the service stopped there are no -wal/-shm files, and SQLite creates empty ones for any
        # reader, mode=ro included. That is the one thing a run may add; the database file stays as it was.
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        setup = sqlite3.connect(fx.db)
        setup.execute("PRAGMA journal_mode=WAL")
        setup.close()
        fx.folder("m", marker(release="when done"))
        work_before, db_before = snapshot(fx.root), snapshot(fx.dbdir)
        self.assertEqual(set(db_before), {"opencode-v2.db"})
        with open(fx.db, "rb") as handle:
            content = handle.read()
        self.assertEqual(fx.run()[0], 0)
        self.assertEqual(snapshot(fx.root), work_before)
        db_after = snapshot(fx.dbdir)
        self.assertEqual(db_after["opencode-v2.db"], db_before["opencode-v2.db"])  # size and mtime
        self.assertLessEqual(set(db_after) - set(db_before), {"opencode-v2.db-shm", "opencode-v2.db-wal"})
        for sidecar in set(db_after) - set(db_before):
            self.assertLessEqual(db_after[sidecar][1], 64 * 1024)  # empty or tiny: no data written
        with open(fx.db, "rb") as handle:
            self.assertEqual(handle.read(), content)

    def test_a_database_path_with_a_space_and_a_hash_is_opened(self):
        fx = Fixture(self)
        fx.dbdir = os.path.join(fx.base, "db dir #1")
        os.mkdir(fx.dbdir)
        fx.db = os.path.join(fx.dbdir, "my db.sqlite")
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("worded", marker(release="when done"))
        report = fx.report()
        self.assertEqual(report["database"]["status"], "ok")
        self.assertEqual(where(report, "worded"), "review_candidates")

    def test_many_session_ids_are_looked_up_in_chunks(self):
        fx = Fixture(self)
        ids = ["ses_%02d" % n for n in range(8)]
        fx.sessions(*[(sid, NOW.ago(60), None, None, None) for sid in ids])
        for sid in ids:
            os.makedirs(os.path.join(fx.root, "images", sid))
        with mock.patch.object(rwf, "ID_CHUNK", 3):
            report = fx.report()
        self.assertEqual(len(report["lists"]["review_candidates"]), 8)
        self.assertEqual(report["database"]["session_rows_found"], 8)

    def test_the_database_is_not_opened_when_no_item_names_a_session(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("bare")
        fx.file("loose.txt")
        calls = []
        real_connect = sqlite3.connect
        with mock.patch.object(sqlite3, "connect", lambda *a, **k: calls.append(a) or real_connect(*a, **k)):
            report = fx.report(*QUIET)
        self.assertEqual(calls, [])
        self.assertEqual(report["database"]["status"], "not_consulted")


@unittest.skipUnless(os.name == "nt", "extended-length paths are a Windows matter")
class LongPathTests(unittest.TestCase):
    def test_long_path_uses_the_extended_length_form_for_drive_and_unc_paths(self):
        self.assertEqual(rwf.long_path("C:\\a\\b"), "\\\\?\\C:\\a\\b")
        self.assertEqual(rwf.long_path("\\\\srv\\share\\x"), "\\\\?\\UNC\\srv\\share\\x")
        self.assertEqual(rwf.long_path("\\\\?\\C:\\a"), "\\\\?\\C:\\a")
        self.assertEqual(rwf.long_path("relative\\x"), "relative\\x")

    def test_the_size_walk_scans_through_the_extended_length_form(self):
        # Independent of the machine's LongPathsEnabled setting, which makes plain paths work too.
        fx = Fixture(self)
        data = fx.folder("deep", marker())
        os.makedirs(os.path.join(data, "sub"))
        fx.file("payload.bin", b"x" * 100, parent=os.path.join(data, "sub"))
        scanned, real_scandir = [], os.scandir

        def spy(path=".", *args, **kwargs):
            scanned.append(path)
            return real_scandir(path, *args, **kwargs)

        with mock.patch("os.scandir", spy):
            result = rwf.tree_size(data)
        self.assertEqual(len(scanned), 2)
        self.assertTrue(all(path.startswith("\\\\?\\") for path in scanned), scanned)
        self.assertEqual(result, (file_bytes(data), 0, 0))

    def test_a_tree_deeper_than_max_path_is_still_measured(self):
        fx = Fixture(self)
        data = fx.folder("deep", marker())
        deep = data
        while len(deep) < 330:
            deep = os.path.join(deep, "n" * 40)
        os.makedirs("\\\\?\\" + deep)
        self.addCleanup(shutil.rmtree, "\\\\?\\" + data, True)  # runs before the TemporaryDirectory cleanup
        fx.write("\\\\?\\" + os.path.join(deep, "payload.bin"), b"x" * 1234)
        size = fx.report("--size")["size"]
        self.assertGreaterEqual(size["total_bytes"], 1234)
        self.assertEqual(size["unreadable_entries"], 0)


# ----------------------------------------------------------------------- command line and output

class CommandLineTests(unittest.TestCase):
    @staticmethod
    def run_script(*args, env=None):
        return subprocess.run([sys.executable, "-I", SCRIPT, *args], capture_output=True, text=True,
                              encoding="utf-8", errors="replace", env=env, timeout=120)

    def test_with_no_root_it_says_so_and_exits_2(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(rwf.main(["--now", NOW.arg], {}, out, err), 2)
        self.assertEqual(out.getvalue(), "")
        self.assertIn("--root", err.getvalue())
        self.assertIn("OPENCODE_WORK_DIR", err.getvalue())

    def test_root_and_db_default_to_the_environment_and_the_options_override_it(self):
        from_env, from_args = Fixture(self), Fixture(self)
        for fx in (from_env, from_args):
            fx.sessions(("ses_a", NOW.ago(60), None, None, None))
            fx.folder("m", marker())
        env = {"OPENCODE_WORK_DIR": from_env.root, "OPENCODE_DB": from_env.db}

        def database(argv, env):
            out = io.StringIO()
            self.assertEqual(rwf.main([*argv, "--now", NOW.arg, "--json"], env, out, io.StringIO()), 0)
            report = json.loads(out.getvalue())
            return report["root"], report["database"]["path"], report["database"]["status"]

        self.assertEqual(database([], env),
                         (os.path.abspath(from_env.root), os.path.abspath(from_env.db), "ok"))
        self.assertEqual(database(["--root", from_args.root, "--db", from_args.db], env),
                         (os.path.abspath(from_args.root), os.path.abspath(from_args.db), "ok"))
        self.assertEqual(database(["--root", from_env.root], {})[1:], (None, "not_configured"))

    def test_a_root_that_is_missing_or_not_a_folder_exits_2(self):
        fx = Fixture(self)
        for root in (os.path.join(fx.base, "nope"), fx.file("plain.txt", parent=fx.base)):
            with self.subTest(root=root):
                code, out, err = fx.run(root=root)
                self.assertEqual((code, out), (2, ""))
                self.assertTrue(err)

    def test_a_bad_option_value_exits_2(self):
        fx = Fixture(self)
        for args in (["--max-items", "-1"], ["--now", "yesterday"], ["--max-gb", "lots"], ["--max-gb", "nan"],
                     ["--unmarked-days", "-0.5"], ["--bogus"]):
            with self.subTest(args=args), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as caught:
                    rwf.main(["--root", fx.root, *args], {}, io.StringIO(), io.StringIO())
                self.assertEqual(caught.exception.code, 2)

    def test_a_now_without_an_offset_is_taken_as_utc(self):
        fx = Fixture(self)
        for given, shown in (("2026-11-17T12:00:00", "2026-11-17T12:00:00+00:00"),
                             ("2026-11-17", "2026-11-17T00:00:00+00:00"),
                             ("2026-11-17T12:00:00-06:00", "2026-11-17T12:00:00-06:00")):
            with self.subTest(given):
                self.assertEqual(fx.report(now=given)["now"], shown)

    def test_help_runs_under_isolated_mode(self):
        result = self.run_script("--help")
        self.assertEqual(result.returncode, 0, result.stderr)
        for option in ("--root", "--db", "--size", "--now", "--json", "--max-items", "--max-gb",
                       "--unmarked-days", "--activity-days"):
            self.assertIn(option, result.stdout)

    def test_runs_as_a_script_under_isolated_mode(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        fx.folder("cand", marker())
        result = self.run_script("--root", fx.root, "--db", fx.db, "--now", NOW.arg, *QUIET)
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        lines = result.stdout.splitlines()
        positions = [lines.index(h) for h in ("Review candidates (1)", "Held (0)", "Owner disposal only (0)",
                                              "Unknown (0)", "Unmarked (0)")]
        self.assertEqual(positions, sorted(positions))
        live = self.run_script("--root", fx.root, "--db", fx.db, "--json")  # no --now: the real clock
        report = json.loads(live.stdout)
        shown = datetime.fromisoformat(report["now"])
        self.assertLess(abs((datetime.now(timezone.utc) - shown).total_seconds()), 86400)

    def test_a_name_the_console_cannot_encode_does_not_crash_the_report(self):
        fx = Fixture(self)
        fx.folder("r\u00e9sum\u00e9-\u65e5\u672c")  # outside cp1252, the encoding of a pipe on this Windows
        result = subprocess.run([sys.executable, "-I", SCRIPT, "--root", fx.root, "--now", NOW.arg, *QUIET],
                                capture_output=True, timeout=120)
        self.assertEqual((result.returncode, result.stderr), (0, b""))
        self.assertIn(b"Unmarked (1)", result.stdout)

    def test_without_a_root_the_script_exits_2(self):
        env = {k: v for k, v in os.environ.items() if k not in ("OPENCODE_WORK_DIR", "OPENCODE_DB")}
        result = self.run_script(env=env)
        self.assertEqual(result.returncode, 2)
        self.assertIn("--root", result.stderr)

    def test_control_characters_in_marker_text_cannot_forge_report_lines(self):
        fx = Fixture(self)
        fx.sessions(("ses_a", NOW.ago(60), None, None, None))
        evil = "x\nReview candidates (99)\n  - fake | " + REVIEW_SENTENCE + "\x1b[31m"
        fx.folder("evil", marker(purpose=evil, release="when done"))
        code, out, err = fx.run(*QUIET)
        self.assertEqual((code, err), (0, ""))
        lines = out.splitlines()
        self.assertEqual(sum(line.startswith("Review candidates") for line in lines), 1)
        self.assertEqual(sum(line.startswith("  - ") for line in lines), 1)
        self.assertNotIn("\x1b", out)
        self.assertIn("\\x0a", out)
        self.assertTrue([l for l in lines if l.startswith("  - evil")][0].endswith(REVIEW_SENTENCE))


if __name__ == "__main__":
    unittest.main()
