#!/usr/bin/env bash
# test_index_sessions_opencode_v2.sh — OpenCode 2 sessions must reach the index.
#
# Regression: OpenCode 2 writes sessions to `session_v2` and leaves the old
# `session` table in place, frozen. The indexer read only the old one, so it
# reported zero sessions, with no error, while OpenCode was in daily use.
# Also runs the extraction query the storage-paths reference documents, so the
# reference cannot drift from the schema this fixture encodes.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 1
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP"

python3 - "$ROOT" "$TMP" <<'PY' || exit 1
import json, os, re, sqlite3, subprocess, sys, time

root, home = sys.argv[1], sys.argv[2]
db = os.path.join(home, ".local/share/opencode/opencode.db")
os.makedirs(os.path.dirname(db))
now = int(time.time() * 1000)
COLS = ("(id TEXT PRIMARY KEY, title TEXT, directory TEXT, parent_id TEXT, "
        "time_created INTEGER, time_updated INTEGER)")


def fresh(*tables):
    if os.path.exists(db):
        os.remove(db)
    con = sqlite3.connect(db)
    for t in tables:
        con.execute(f"CREATE TABLE {t} {COLS}")
    return con


def add(con, table, sid, title, parent=None, updated=now):
    con.execute(f"INSERT INTO {table} VALUES (?,?,?,?,?,?)",
                (sid, title, "/home/alice/dev/demo", parent, updated, updated))


def index(script):
    r = subprocess.run([sys.executable, script, "--days", "7", "--tool", "opencode"],
                       capture_output=True, text=True, check=True)
    assert not r.stderr, r.stderr
    return {s["session_id"]: s
            for s in json.loads(r.stdout)["tools"]["opencode"]["sessions"]}, r.stdout


SCRIPTS = [os.path.join(root, p, "scripts/index-sessions.py")
           for p in ("plugins/obsidian-wiki", "ports/cursor/obsidian-wiki")]
for script in SCRIPTS:
    where = os.path.relpath(script, root).split("/")[0]

    # OpenCode 2: new rows only in session_v2, a migrated row in both.
    con = fresh("session", "session_v2")
    add(con, "session", "ses_migrated0001", "old title")
    add(con, "session_v2", "ses_migrated0001", "new title")
    add(con, "session_v2", "ses_newnewne0002", "v2 only")
    add(con, "session_v2", "ses_childchi0003", "subagent", parent="ses_newnewne0002")
    add(con, "session_v2", "ses_ancienta0004", "stale", updated=now - 90 * 86400 * 1000)
    add(con, "session", "ses_unmigrat0005", "old table only")
    con.commit(); con.close()
    got, raw = index(script)
    assert set(got) == {"ses_migrated0001", "ses_newnewne0002",
                        "ses_childchi0003", "ses_unmigrat0005"}, sorted(got)
    assert raw.count('"ses_migrated0001"') == 1, "migrated session listed twice"
    assert got["ses_migrated0001"]["title"] == "new title", "v2 row must win"
    assert got["ses_newnewne0002"]["interactive"] is True
    assert got["ses_childchi0003"]["interactive"] is False
    assert got["ses_newnewne0002"]["short_id"] == "newnewne"
    print(f"  ok: {where}: session_v2 read, migrated rows listed once, window kept")

    # Either table alone.
    for table in ("session", "session_v2"):
        con = fresh(table); add(con, table, "ses_onlyonly0006", "t")
        con.commit(); con.close()
        got, _ = index(script)
        assert set(got) == {"ses_onlyonly0006"}, (table, sorted(got))
    print(f"  ok: {where}: a store with only one of the tables is read")

    # Neither table: an error in the index, not an empty result.
    fresh("session_v9").close()
    _, raw = index(script)
    assert "no session table" in json.loads(raw)["tools"]["opencode"].get("error", ""), raw
    print(f"  ok: {where}: an unknown schema is recorded as an error")

# The documented OpenCode 2 extraction query, against both body layouts.
con = sqlite3.connect(":memory:")
con.executescript("""
CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);
CREATE TABLE session_part (message_id TEXT, session_id TEXT, ordinal INTEGER, type TEXT, data TEXT);
""")
J = json.dumps
con.executemany("INSERT INTO session_message VALUES (?,?,?,?,?)", [
    ("m1", "ses_x", "user", 1, J({"text": "question"})),
    ("m2", "ses_x", "assistant", 2, J({"content": [
        {"type": "reasoning", "text": "hidden"}, {"type": "text", "text": "inline"}]})),
    ("m3", "ses_x", "assistant", 3, J({"content": []})),
    ("m4", "ses_x", "idle", 4, J({})),
    ("m5", "ses_y", "user", 1, J({"text": "other session"})),
])
con.executemany("INSERT INTO session_part VALUES (?,?,?,?,?)", [
    ("m3", "ses_x", 0, "reasoning", J({"type": "reasoning", "text": "hidden"})),
    ("m3", "ses_x", 1, "text", J({"type": "text", "text": "part one"})),
    ("m3", "ses_x", 2, "tool", J({"type": "tool"})),
    ("m3", "ses_x", 3, "text", J({"type": "text", "text": "part two"})),
])
want = [("user", "question"), ("assistant", "inline"),
        ("assistant", "part one"), ("assistant", "part two")]
for ref in ("plugins/obsidian-wiki/skills/scan-sessions/references/storage-paths.md",
            "ports/cursor/obsidian-wiki/skills/wiki-scan-sessions/references/storage-paths.md"):
    text = open(os.path.join(root, ref), encoding="utf-8").read()
    blocks = [b for b in re.findall(r"```sql\n(.*?)```", text, re.S) if "session_part" in b]
    assert len(blocks) == 1, f"{ref}: expected one session_part query, found {len(blocks)}"
    rows = con.execute(blocks[0].replace("<ses_id>", "ses_x").rstrip().rstrip(";")).fetchall()
    assert [tuple(r[:2]) for r in rows] == want, (ref, rows)
print("  ok: the documented extraction query returns both body layouts in order")
PY

echo "ALL OK"
