#!/usr/bin/env python3
"""Flags off-glossary or off-fiction words in player-facing strings (CLAUDE.md -> Glossary).

Scans string literals in scripts/ and text= / tooltip_text= lines in scenes/. Comments are ignored.
Exit 1 if any hit that is not in tools/lint_vocab_allow.txt (one "path:line" per line, for
accepted legacy hits). Run: python tools/lint_vocab.py
"""
import re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
# word -> what to say instead. The Crown never hires, fires, assigns or commands (Story & Setting).
BANNED = {
    r"villagers?": "Freisasse / inhabitant",
    r"peasants?|serfs?|subjects?|citizens?": "Freisasse / inhabitant",
    r"king|queen|lord|ruler": "the Crown",
    r"the player|you command|you order": "the Crown / passive voice",
    r"hire[sd]?|fire[sd]?|assign(?:ed|s)?|recruit": "no individual control - use policy wording",
}
PAT = [(re.compile(r"\b(?:%s)\b" % w, re.I), hint) for w, hint in BANNED.items()]
STR = re.compile(r'"((?:[^"\\]|\\.)*)"')

allow = set()
af = ROOT / "tools" / "lint_vocab_allow.txt"
if af.exists():
    allow = {l.strip() for l in af.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")}

hits = []
for path in list((ROOT / "scripts").rglob("*.gd")) + list((ROOT / "scenes").rglob("*.gd")) + list((ROOT / "scenes").rglob("*.tscn")):
    rel = path.relative_to(ROOT).as_posix()
    for n, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        code = line.split("#", 1)[0] if path.suffix == ".gd" else line
        if path.suffix == ".tscn" and not re.match(r"\s*(text|tooltip_text|title|placeholder_text)\s*=", code):
            continue
        for lit in STR.findall(code):
            if re.fullmatch(r"[a-z_./:%0-9]+", lit):  # identifiers / paths / format keys, not prose
                continue
            for rx, hint in PAT:
                m = rx.search(lit)
                if m and f"{rel}:{n}" not in allow:
                    hits.append(f"{rel}:{n}: '{m.group(0)}' in \"{lit[:60]}\" -> {hint}")

print("\n".join(hits) if hits else "vocab lint: clean")
sys.exit(1 if hits else 0)
