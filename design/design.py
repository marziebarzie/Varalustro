"""Varalustro design script: reference model, synthetic inputs and the plaintext twin.

Runs on the laptop (it reads the git-ignored CDC file in data/raw) and writes
the small tracked files under data/ that the VM programs read.

The question each daily estimate answers: what will the next CDC release say
for this state's current week, given last Friday's official value and the
last 7 days of symptom-query counts?

Steps:
  1. Read the public CDC state weekly wastewater values (SARS-CoV-2 by default).
     A week ending Saturday W is treated as published on Friday W + 6.
  2. Make a daily curve per state by straight-line interpolation between week
     midpoints. The synthetic data is drawn from this curve.
  3. Draw SYNTHETIC daily symptom-query counts per state. They are drawn from
     the curve LEAD_DAYS ahead, so by construction they lead wastewater. This
     shows the method can carry such a signal; it is not evidence that real
     search data leads wastewater. No real person or provider data is used.
  4. Each Friday, recalibrate: refit
        estimate = a + b * last_official + sum_k w_k * query_rate(day - k)
     on every day whose target week has already been published, and set the
     band to 1.96 times that fit's residual spread.
  5. Minimum group size: a state-day whose 7-day query total is under
     MIN_GROUP is "not enough data". Its counts are zeroed before encryption
     and it is never shown.
  6. Write the encrypted program's inputs, the server's plaintext weights and
     per-slot offsets, and the twin (the exact circuit arithmetic in float64).
"""

import csv
import datetime as dt
import json
import os
import sys

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw", "cdc_wval_state_weekly_2026-08-01_to_2026-11-28.csv")
OUT = os.path.join(ROOT, "data")

VIRUS = "covid"          # covid | fluA | rsv
LAGS = 7                 # days of query history per estimate
LEAD_DAYS = 5            # synthetic queries are drawn from the curve this far ahead
MIN_GROUP = 200          # minimum 7-day query total for a state-day to be shown
MAX_COUNT = 20000        # input bound the encrypt step enforces per daily count
MIN_TRAIN_WEEKS = 3      # published weeks needed before the first calibration
TEST_FROM = dt.date(2026, 11, 1)
SEED = 20261210

# Level cutoffs from data/README.md (a value equal to a cutoff goes in the lower band).
CUTOFFS = {"covid": [2.6, 4.9, 7.9, 11.6], "fluA": [2.4, 5.5, 10.2, 15.6], "rsv": [1.7, 3.4, 5.4, 8.1]}
LEVELS = ["Very Low", "Low", "Moderate", "High", "Very High"]

# Approximate 2020 Census resident populations in thousands. Used only to size
# the synthetic query volumes, so rounding does not matter.
POP_K = {
    "AL": 5024, "AK": 733, "AZ": 7152, "AR": 3012, "CA": 39538, "CO": 5774, "CT": 3606,
    "DE": 990, "DC": 690, "FL": 21538, "GA": 10712, "HI": 1455, "ID": 1839, "IL": 12813,
    "IN": 6786, "IA": 3190, "KS": 2938, "KY": 4506, "LA": 4658, "ME": 1362, "MD": 6177,
    "MA": 7030, "MI": 10077, "MN": 5706, "MS": 2961, "MO": 6155, "MT": 1084, "NE": 1962,
    "NV": 3105, "NH": 1378, "NJ": 9289, "NM": 2118, "NY": 20201, "NC": 10439, "ND": 779,
    "OH": 11799, "OK": 3959, "OR": 4237, "PA": 13003, "RI": 1097, "SC": 5118, "SD": 887,
    "TN": 6911, "TX": 29146, "UT": 3272, "VT": 643, "VA": 8631, "WA": 7705, "WV": 1794,
    "WI": 5894, "WY": 577,
}


def level_of(v):
    for i, c in enumerate(CUTOFFS[VIRUS]):
        if v <= c:
            return i
    return 4


def main():
    rng = np.random.default_rng(SEED)
    rows = list(csv.DictReader(open(RAW, newline="")))
    states = sorted(POP_K)  # 50 states + DC; territories are left off the map
    weekly = {s: {} for s in states}
    for r in rows:
        s, v = r["state_code"], r[f"{VIRUS}_wval_median"]
        if s in weekly and v not in ("", None):
            weekly[s][dt.date.fromisoformat(r["week_end"])] = float(v)

    week_ends = sorted({dt.date.fromisoformat(r["week_end"]) for r in rows})
    day0 = week_ends[0] - dt.timedelta(days=6)        # first Sunday
    D = (week_ends[-1] - day0).days + 1
    days = [day0 + dt.timedelta(days=i) for i in range(D)]
    have = [s for s in states if len(weekly[s]) >= 2]
    nodata = [s for s in states if s not in have]

    def week_of(d):                 # Saturday ending the week that holds day index d
        return days[d] + dt.timedelta(days=(5 - days[d].weekday()) % 7)

    def published(we, d):           # is week ending `we` out by day index d? (Friday we+6)
        return we + dt.timedelta(days=6) <= days[d]

    def last_official(s, d):
        pub = [we for we in weekly[s] if published(we, d)]
        return (max(pub), weekly[s][max(pub)]) if pub else (None, None)

    # 2. daily curve per state
    t = np.arange(D)
    curve = {}
    for s in have:
        wk = sorted(weekly[s])
        xs = np.array([(w - day0).days - 3 for w in wk], float)
        curve[s] = np.interp(t, xs, [weekly[s][w] for w in wk])

    # 3. synthetic query counts from a provider panel covering part of each state
    dow = np.array([0.98, 0.95, 0.85, 0.90, 1.10, 1.05, 1.00])  # Mon..Sun
    panel, counts = {}, {}
    for s in have:
        panel[s] = int(round(POP_K[s] * 1000 * rng.uniform(0.02, 0.06)))
        habit = rng.uniform(0.85, 1.15)
        ahead = curve[s][np.minimum(t + LEAD_DAYS, D - 1)]
        dw = np.array([dow[x.weekday()] for x in days])
        counts[s] = rng.poisson(habit * (30.0 + 18.0 * ahead) * dw * panel[s] / 1e5).astype(float)

    def rates(s, d):
        return np.array([counts[s][d - k] * 1e5 / panel[s] for k in range(LAGS)])

    # Training rows: every state-day with a known target and a published anchor.
    rows_all = []
    for s in have:
        for d in range(LAGS - 1, D):
            tgt_we = week_of(d)
            _, anchor = last_official(s, d)
            if anchor is None or tgt_we not in weekly[s]:
                continue
            rows_all.append((s, d, tgt_we, anchor, weekly[s][tgt_we]))

    # 4. weekly recalibration
    fridays = sorted({we + dt.timedelta(days=6) for we in week_ends})
    calib = {}   # friday -> (coef, band, n)
    for fr in fridays:
        fi = (fr - day0).days
        if fi >= D:
            fi = D - 1
        tr = [r for r in rows_all if published(r[2], fi)]
        if len({r[2] for r in tr}) < MIN_TRAIN_WEEKS:
            continue
        X = np.array([[1.0, r[3]] + list(rates(r[0], r[1])) for r in tr])
        y = np.array([r[4] for r in tr])
        assert np.linalg.matrix_rank(X) == X.shape[1], "rank-deficient design matrix"
        lam = 1e-3 * len(y)
        coef = np.linalg.solve(X.T @ X + lam * np.diag([0, 0] + [1] * LAGS), X.T @ y)
        resid = y - X @ coef
        calib[fr] = (coef, float(1.96 * np.sqrt(np.mean(resid ** 2))), len(y), float(np.linalg.cond(X)))

    def calib_for(d):
        usable = [fr for fr in calib if fr <= days[d]]
        return max(usable) if usable else None

    # 5/6. layout: one slot per (state, day) from the first calibrated day on
    first = min(d for d in range(D) if calib_for(d) is not None)
    slots = [(s, d) for s in states for d in range(first, D)]
    S = len(slots)
    assert S <= 32768
    lag = np.zeros((S, LAGS))
    pw = np.zeros((S, LAGS))
    off = np.zeros(S)
    info = []
    for i, (s, d) in enumerate(slots):
        rec = {"slot": i, "state": s, "date": days[d].isoformat(), "status": "ok",
               "anchor_week": "", "anchor": "", "band": "", "calibrated": ""}
        if s not in have:
            rec["status"] = "no_cdc_data"
            info.append(rec)
            continue
        c = counts[s][d - LAGS + 1:d + 1][::-1]
        aw, anchor = last_official(s, d)
        fr = calib_for(d)
        coef, band, _, _ = calib[fr]
        rec.update(anchor_week=aw.isoformat(), anchor=anchor, band=round(band, 4), calibrated=fr.isoformat())
        if c.sum() < MIN_GROUP:
            rec["status"] = "not_enough_data"
            info.append(rec)
            continue
        lag[i] = c
        pw[i] = coef[2:] * 1e5 / panel[s]
        off[i] = coef[0] + coef[1] * anchor
        info.append(rec)
    assert lag.max() <= MAX_COUNT
    shown = np.array([r["status"] == "ok" for r in info])

    twin = off + (pw * lag).sum(1)       # the exact circuit, in float64

    # Ground truth: each day's estimate against its own week's CDC value.
    def score(pred):
        e, agree, n = [], 0, 0
        for i, (s, d) in enumerate(slots):
            if not shown[i] or days[d] < TEST_FROM:
                continue
            we = week_of(d)
            if we not in weekly[s]:
                continue
            e.append(abs(pred[i] - weekly[s][we]))
            agree += level_of(pred[i]) == level_of(weekly[s][we])
            n += 1
        return {"state_days_scored": n, "mae": round(float(np.mean(e)), 3), "level_agreement": round(agree / n, 3)}

    anchor_only = np.array([float(r["anchor"]) if r["anchor"] != "" else 0.0 for r in info])

    # ---- write outputs ----
    with open(os.path.join(OUT, "layout.csv"), "w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=list(info[0].keys()))
        wr.writeheader()
        wr.writerows(info)
    with open(os.path.join(OUT, "client_counts_synthetic.csv"), "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow([f"lag{k}" for k in range(LAGS)])
        wr.writerows([[int(v) for v in row] for row in lag])
    with open(os.path.join(OUT, "server_model.csv"), "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["offset"] + [f"w{k}" for k in range(LAGS)])
        for i in range(S):
            wr.writerow([repr(float(off[i]))] + [repr(float(v)) for v in pw[i]])
    with open(os.path.join(OUT, "twin.csv"), "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["slot", "estimate"])
        wr.writerows([[i, repr(float(v))] for i, v in enumerate(twin)])
    with open(os.path.join(OUT, "cdc_truth_weekly.csv"), "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["state", "week_end", "wval"])
        for s in states:
            wr.writerows([[s, we.isoformat(), weekly[s][we]] for we in sorted(weekly[s])])
    summary = {
        "virus": VIRUS, "lags": LAGS, "synthetic_lead_days": LEAD_DAYS, "min_group": MIN_GROUP,
        "max_count": MAX_COUNT, "slots_packed": S,
        "slots_packed_note": "every state and day packed into the ciphertexts, including states with no CDC data and state-days under the minimum group size",
        "first_day": days[first].isoformat(),
        "last_day": days[-1].isoformat(), "states_without_cdc_data": nodata,
        "slots_not_enough_data": int(sum(r["status"] == "not_enough_data" for r in info)),
        "states_not_enough_data_on_last_day": sorted(
            r["state"] for r in info if r["date"] == days[-1].isoformat() and r["status"] == "not_enough_data"),
        "calibrations": {fr.isoformat(): {"band_plus_minus": round(c[1], 3),
                                          "rows": c[2], "condition_number": round(c[3], 1)}
                         for fr, c in sorted(calib.items())},
        "nov_estimate_vs_cdc": score(twin),
        "nov_last_official_vs_cdc": score(anchor_only),
        "cutoffs": CUTOFFS[VIRUS], "levels": LEVELS,
    }
    with open(os.path.join(OUT, "design_summary.json"), "w") as f:
        json.dump(summary, f, indent=2)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    sys.exit(main())
