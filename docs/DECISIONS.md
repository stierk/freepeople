# Decisions

Append-only log of rulings. `story-keeper` reads this **first** on every run so verdicts stay
consistent across many autonomous runs. One entry per decision, newest at the bottom:

`YYYY-MM-DD · #issue · VERDICT (pillar/rule) — reason`

Verdicts: `APPROVE`, `REVISE`, `REJECT` (story-keeper plan check) or `ACCEPT` / `DECLINE` (a human
decision on a trade-off). Cite the pillar number from `CLAUDE.md` → Design pillars.

- 2026-12-02 · M36 · ACCEPT — the order book is the baseline; its regression is not re-litigated and
  not rolled back. Judge later changes on population and deaths against `tools/gate_baseline.json`.
- 2026-12-02 · tools/check.py foresight · OPEN (pillar 1) — baseline measurement fails: Storage Yard +
  Granary at day 0 → pop 0.0 / 30 deaths (0/3 survive); at day 30 → pop 4.0 / 18 deaths; no storage →
  pop 5.3 / 14 deaths (seeds 42,7,123 × 100 days). Early investment is currently *worse* than late
  or none (likely the build cost drains the starting treasury). Not a gate yet; needs a human call
  on whether the scenario or the economy is wrong.
