#!/usr/bin/env python3
"""count_backlog() counts every open entry, whichever way the file writes it.

Entries come as `## BL-NNN — title` headings, as `- **BL-NNN** — text` bullets
under topic headings, or as both in one file. Counting only the headings showed
a file of 22 open bullets as 7, its number of topic headings. A bullet that says
it is resolved, or sits under a "Completed" heading, is not open.

Temp homes only. Stdlib + PyYAML, no pytest. Run:
  python3 -I src/vault-portfolio/core/skills/portfolio/tests/test-backlog-count.py
"""
import importlib.util
import os
import sys
import tempfile
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "portfolio-rebuild.py"

for _k in list(os.environ):
    if _k.startswith(("OBSIDIAN_", "BUSINESS_", "VAULT_CONTEXT_")):
        os.environ.pop(_k)
os.environ["HOME"] = tempfile.mkdtemp(prefix="backlog-count-home-")

spec = importlib.util.spec_from_file_location("portfolio_rebuild", SCRIPT)
pr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pr)

FAILURES = []


# Samples write an id as BL#001: this tree ships no literal backlog id.
def check(name, text, want_n, want_titles=None):
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "backlog.md").write_text(text.replace("BL#", "BL" + "-"), encoding="utf-8")
        n, titles = pr.count_backlog(Path(d))
    ok = n == want_n and (want_titles is None or titles == want_titles)
    print(f"  {'ok' if ok else 'FAIL'}: {name}")
    if not ok:
        FAILURES.append(name)
        print(f"        want {want_n} {want_titles}, got {n} {titles}")


check("canonical headings", "# Backlog\n\n## BL#002 — Two\n\n- **Opened:** x\n\n## BL#001 — One\n",
      2, ["Two", "One"])
check("sectioned h3 headings", "# Backlog\n\n## Open\n\n### BL#001 — One\n", 1, ["One"])
check("freeform headings", "# Backlog\n\n## Open\n\n## Fix the thing\n\n- a note\n", 1, ["Fix the thing"])

check("bullets under topic headings count, the headings do not",
      "# App — Backlog\n\n## Deferred features\n\n"
      "- **BL#001 — Level unlock.** Levels 2/3 are\n  playable at once.\n"
      "- **BL#002 — Hold to run.** Later.\n\n## Testing\n\n- **BL#003 — Playtest.** Three runs.\n",
      3, ["Level unlock", "Hold to run", "Playtest"])
check("a resolved bullet is not open, wherever the marker sits in it",
      "## Bugs\n\n- **BL#001 — Old.** It was so.\n  **RESOLVED 2026-07-16 (some plan):** done.\n"
      "- **BL#002 — Live.** Still so.\n", 1, ["Live"])
check("a marker in the next section does not close the bullet before it",
      "## A\n\n- **BL#001 — Live.** Still so.\n\n## B\n\n**RESOLVED** things live elsewhere.\n", 1, ["Live"])
check("bullets under a completed heading are not open, and later sections are",
      "## Open\n\n- **BL#005** — Five.\n\n## Completed\n\n- **BL#001** — One. Done.\n\n"
      "### July\n\n- **BL#002** — Two.\n\n## Ideas\n\n- **BL#006** — Six.\n", 2, ["Five", "Six"])
check("headings and bullets in one file add up",
      "## BL#063 — Decide\n\n- **Opened:** x\n\n---\n\n- **BL#061** — Two rows in\n"
      "  one file share a shell. More text.\n", 2, ["Decide", "Two rows in one file share a shell"])
check("a bullet naming a counted entry is a reference, not a second entry",
      "## BL#002 — Two\n\n- **BL#001** — see that one.\n\n## BL#001 — One\n", 2, ["Two", "One"])
check("only closed bullets: 0, not the number of headings",
      "# Backlog\n\n_No open items._\n\n## Reconciled 2026-06-28\n\n"
      "- **BL#015 … BL#029** — dropped.\n- **BL#014 ✅ — Shipped.** Yes.\n", 0, [])
check("an indented bullet is a note inside an entry",
      "## Work\n\n- **BL#001 — One.** Text.\n  - **BL#009** — closed long ago.\n", 1, ["One"])
long = "word " * 60
check("a long first sentence is cut", f"## Work\n\n- **BL#001** — {long}\n", 1,
      [("word " * 20).strip()[:99].rstrip() + "…"])

if FAILURES:
    print(f"{len(FAILURES)} FAILED", file=sys.stderr)
    sys.exit(1)
print("ALL OK")
