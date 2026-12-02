#!/usr/bin/env python3
"""Freisassen pipeline checks. Headless Godot turbo runs, exit code 0 = pass.

  python tools/check.py smoke       # ~2 min: fresh 20-day run + old-save load, fails on script errors
  python tools/check.py gate        # ~15 min: 3 seeds x 100 days vs tools/gate_baseline.json
  python tools/check.py gate --update-baseline
  python tools/check.py foresight   # early vs late Storage Yard + Granary (design pillar 1)
  python tools/check.py all         # smoke, then gate, then lint (what `ship-issue` runs)

Judged on POPULATION and DEATHS (CLAUDE.md); p2p_share is printed beside them, never alone.
Runs are bit-reproducible per seed, so a baseline difference is a code difference, not noise.
"""
import argparse, json, os, re, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GODOT = Path(os.environ.get("GODOT", Path.home() / ".godot_tools" / "Godot_v4.6.3-stable_win64_console.exe"))
SAVE = Path(os.environ["APPDATA"]) / "Godot" / "app_userdata" / "Freisassen" / "savegame.json"
BASELINE = ROOT / "tools" / "gate_baseline.json"
FIXTURE = ROOT / "tests" / "fixtures" / "savegame_m43.json"
SEEDS = [42, 7, 123]
# Engine shutdown noise after a clean --quit; says nothing about the run (see tools/bench.ps1).
NOISE = re.compile(r"still in use at exit|ObjectDB instances leaked|RID allocations|resources? still in use|leaked at exit")
BAD = re.compile(r"SCRIPT ERROR|Parse Error|Invalid (access|call|operand)|^ERROR:", re.M)


def live_game() -> bool:
    """A non-headless Godot on this project rewrites savegame.json from memory every minute."""
    out = subprocess.run(["powershell", "-NoProfile", "-Command",
        "Get-CimInstance Win32_Process -Filter \"Name like 'Godot%'\" | % { $_.CommandLine }"],
        capture_output=True, text=True).stdout
    return any("freepeople" in l and "--headless" not in l for l in out.splitlines())


def run(tag, days, seed, extra=(), timeout=1800):
    """One headless turbo run -> dict(code, result, errors). Own tag so parallel runs don't collide."""
    res = Path(tempfile.gettempdir()) / f"fs_{tag}.json"
    res.unlink(missing_ok=True)
    cmd = [str(GODOT), "--headless", "--path", str(ROOT), "--", f"--turbo={days}", "--turbo-step=1.0",
           f"--turbo-seed={seed}", f"--turbo-tag={tag}", f"--turbo-result={res}", *extra]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return {"code": -1, "result": None, "errors": ["timeout"], "tag": tag}
    text = p.stdout + "\n" + p.stderr
    errors = [l for l in text.splitlines() if BAD.search(l) and not NOISE.search(l)]
    if "RESULT=" not in text and p.returncode not in (0, 1):
        errors.append(f"no RESULT line, exit {p.returncode}")
    return {"code": p.returncode, "tag": tag, "errors": errors,
            "result": json.loads(res.read_text()) if res.exists() else None}


def batch(jobs, parallel=3):
    with ThreadPoolExecutor(parallel) as ex:
        return list(ex.map(lambda j: run(**j), jobs))


class SaveGuard:
    """turbo deletes/plants user://savegame.json. With a live game it rewrites itself from memory;
    otherwise put the player's save back."""
    def __enter__(self):
        self.live = live_game()
        self.copy = None
        if SAVE.exists() and not self.live:
            self.copy = Path(tempfile.gettempdir()) / f"freisassen_save_{int(time.time())}.bak"
            shutil.copy(SAVE, self.copy)
        elif self.live:
            print("note: a live game is running; it owns savegame.json and will rewrite it.")
        return self

    def __exit__(self, *a):
        if self.copy:
            shutil.copy(self.copy, SAVE)


def mean(xs):
    return sum(xs) / len(xs) if xs else 0.0


def smoke():
    ok = True
    if not (ROOT / ".godot").exists():
        print("no .godot/ - run `godot --headless --path . --import` once (then `git checkout -- '*.import'`: "
              "Godot rewrites their line endings)")
        return False
    jobs = [dict(tag="smoke_fresh", days=20, seed=42)]
    if FIXTURE.exists():
        jobs.append(dict(tag="smoke_load", days=5, seed=42, extra=[f"--turbo-load={FIXTURE}"]))
    else:
        print(f"WARN: no save fixture at {FIXTURE}; save-compat not checked")
    with SaveGuard():
        for r in batch(jobs, 1):  # sequential: both touch the same user://savegame.json
            bad = r["errors"] or r["result"] is None or r["code"] not in (0, 1)
            pop = r["result"]["population"] if r["result"] else "?"
            print(f"smoke {r['tag']}: {'FAIL' if bad else 'ok'} (exit {r['code']}, pop {pop})")
            for e in r["errors"][:8]:
                print("   ", e)
            ok &= not bad
    return ok


def summarize(rs):
    return {"survived": sum(r["result"]["survived"] for r in rs), "n": len(rs),
            "pop": mean([r["result"]["population"] for r in rs]),
            "deaths": sum(r["result"]["deaths"] for r in rs),
            "p2p_share": mean([r["result"]["p2p_share"] for r in rs])}


def gate(update, days=100):
    with SaveGuard():
        rs = batch([dict(tag=f"gate_{s}", days=days, seed=s) for s in SEEDS])
    if any(r["result"] is None or r["errors"] for r in rs):
        print("GATE FAIL: run crashed or logged script errors", [r["errors"][:3] for r in rs])
        return False
    cur = summarize(rs)
    cur.update(days=days, seeds=SEEDS)
    print(f"current : pop {cur['pop']:.1f}  deaths {cur['deaths']}  survived {cur['survived']}/{cur['n']}  "
          f"p2p_share {cur['p2p_share']:.2f} (read beside pop, never alone)")
    if update or not BASELINE.exists():
        BASELINE.write_text(json.dumps(cur, indent=1) + "\n")
        print(f"baseline written -> {BASELINE.relative_to(ROOT)}")
        return True
    base = json.loads(BASELINE.read_text())
    print(f"baseline: pop {base['pop']:.1f}  deaths {base['deaths']}  survived {base['survived']}/{base['n']}")
    fails = []
    if cur["survived"] < base["survived"]:
        fails.append("fewer seeds survive")
    if cur["pop"] < base["pop"] * 0.8:
        fails.append(f"mean population down >20% ({base['pop']:.1f} -> {cur['pop']:.1f})")
    if cur["deaths"] > base["deaths"] + max(2, base["deaths"] * 0.25):
        fails.append(f"deaths up >25% / +2 ({base['deaths']} -> {cur['deaths']})")
    print("GATE " + ("FAIL: " + "; ".join(fails) if fails else "pass"))
    return not fails


def foresight(days=100, late=30):
    """Pillar 1: the same lever pulled early must beat pulling it late (and doing nothing)."""
    variants = {"early": ["--turbo-storage"], "late": ["--turbo-storage", f"--turbo-storage-day={late}"], "none": []}
    jobs = [dict(tag=f"fs_{v}_{s}", days=days, seed=s, extra=x) for v, x in variants.items() for s in SEEDS]
    with SaveGuard():
        rs = batch(jobs)
    if any(r["result"] is None for r in rs):
        print("FORESIGHT FAIL: a run crashed", [r["errors"][:3] for r in rs])
        return False
    by = {v: summarize([r for r in rs if r["tag"].startswith(f"fs_{v}_")]) for v in variants}
    for v, s in by.items():
        print(f"{v:5}: pop {s['pop']:.1f}  deaths {s['deaths']}  survived {s['survived']}/{s['n']}")
    e, l = by["early"], by["late"]
    good = (e["pop"], -e["deaths"]) > (l["pop"], -l["deaths"])
    print("FORESIGHT " + ("pass: early beats late" if good else
          "FAIL: pulling the lever early is no better than late - the core fantasy is flattened"))
    return good


def lint():
    return subprocess.run([sys.executable, str(ROOT / "tools" / "lint_vocab.py")]).returncode == 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["smoke", "gate", "foresight", "all"])
    ap.add_argument("--update-baseline", action="store_true")
    a = ap.parse_args()
    ok = {"smoke": smoke, "foresight": foresight, "gate": lambda: gate(a.update_baseline),
          "all": lambda: lint() and smoke() and gate(False)}[a.cmd]()
    sys.exit(0 if ok else 1)
