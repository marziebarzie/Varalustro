"""Compare decrypted estimates with the plaintext twin, score them against CDC,
and write the map's data file (web/nowcast.js).

Usage: python3 design/compare.py <estimates.csv> <mode>
"""

import csv
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOLERANCE = 1e-3   # wastewater units; far below the 0.1 precision CDC reports


def main():
    est_path, mode = sys.argv[1], sys.argv[2]
    summ = json.load(open(os.path.join(ROOT, "data", "design_summary.json")))
    cut = summ["cutoffs"]

    def level(v):
        return next((i for i, c in enumerate(cut) if v <= c), 4)

    fhe = {int(r["slot"]): float(r["estimate"]) for r in csv.DictReader(open(est_path))}
    twin = {int(r["slot"]): float(r["estimate"]) for r in csv.DictReader(open(os.path.join(ROOT, "data", "twin.csv")))}
    layout = list(csv.DictReader(open(os.path.join(ROOT, "data", "layout.csv"))))
    ok = [r for r in layout if r["status"] == "ok"]

    errs = [abs(fhe[int(r["slot"])] - twin[int(r["slot"])]) for r in ok]
    flips = sum(level(fhe[int(r["slot"])]) != level(twin[int(r["slot"])]) for r in ok)
    worst = max(errs)
    passed = worst < TOLERANCE and flips == 0

    q = summ["nov_estimate_vs_cdc"]
    print("-- quality (plaintext design, November, synthetic queries) --")
    print(f"  estimate vs next CDC value: mean abs error {q['mae']}, level agreement {q['level_agreement']:.0%}"
          f" over {q['state_days_scored']} state-days")
    print("  (queries were generated to lead wastewater, so this shows the method, not a real lead time)")
    print("-- encrypted vs plaintext twin --")
    print(f"  shown state-days {len(ok)}, max abs difference {worst:.2e} (tolerance {TOLERANCE}), level flips {flips}")
    print(f"  {'PASS' if passed else 'FAIL'}")

    # Map data: one entry per state per day.
    out = {"virus": summ["virus"], "cutoffs": cut, "levels": summ["levels"],
           "min_group": summ["min_group"], "days": [], "states": {}}
    days = sorted({r["date"] for r in layout})
    out["days"] = days
    for r in layout:
        s = r["state"]
        rec = {"st": r["status"]}
        if r["anchor"]:
            rec["a"] = round(float(r["anchor"]), 2)
            rec["aw"] = r["anchor_week"]
        if r["status"] == "ok":
            rec["e"] = round(fhe[int(r["slot"])], 2)
            rec["b"] = round(float(r["band"]), 2)
        out["states"].setdefault(s, []).append(rec)
    os.makedirs(os.path.join(ROOT, "web"), exist_ok=True)
    with open(os.path.join(ROOT, "web", "nowcast.js"), "w") as f:
        f.write("window.NOWCAST = " + json.dumps(out, separators=(",", ":")) + ";\n")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
