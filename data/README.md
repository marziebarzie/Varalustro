# CDC wastewater, state weekly values (cached for the Dec 10 hackathon)

File: `cdc_wval_state_weekly_2026-08-01_to_2026-11-28.csv`

## Source

- Dataset: CDC Wastewater Viral Activity Level (WVAL) for SARS-CoV-2, Influenza A and RSV, site level
- Dataset id: `atcp-73re` on data.cdc.gov
- API used: https://data.cdc.gov/resource/atcp-73re.json
- Publisher: Centers for Disease Control and Prevention (US government work)
- Pulled: Dec 7, 2026 (UTC)
- CDC release in this pull: every row shows `date_updated` 2026-12-04 11:02, the Friday Dec 4 release

## How it was built

The dataset holds one row per treatment plant, virus and week. The state value here is the median of `site_wval` across the plants reporting that state, virus and week, which is how CDC rolls sites up to a state. The medians were computed on CDC's own server with the Socrata query API, grouped by `week_end` and `state_territory`, one virus at a time.

The query results come straight from CDC's own API. No mirrors, caches or archives were used.

Checks run:
- Site counts: for all 18 weeks, the sum of `covid_n_sites + fluA_n_sites + rsv_n_sites` matches CDC's own row count for that week exactly.
- Medians: Texas and Washington, all 18 weeks, all three viruses (108 values) re-queried separately and matched.

## Span and size

- Weeks: 2026-08-01 to 2026-11-28 (18 MMWR weeks, `week_end` is the Saturday ending the week)
- Rows: 916 (one per state or territory per week)
- Places: 49 states, DC, Guam and the U.S. Virgin Islands

The window starts at this season's flu and RSV baseline reset (Aug 1) and CDC's Aug 14 methods change, so all weeks use one method.

## Columns

| Column | Meaning |
|---|---|
| week_end | Week ending date (YYYY-MM-DD) |
| state_territory | Name as CDC writes it |
| state_code | Two-letter postal code (GU, VI, DC for territories and DC) |
| covid_wval_median | Median site WVAL, SARS-CoV-2 |
| covid_n_sites | Sites reporting SARS-CoV-2 that week |
| covid_level | Level from the cutoffs below |
| fluA_wval_median, fluA_n_sites, fluA_level | Same for Influenza A |
| rsv_wval_median, rsv_n_sites, rsv_level | Same for RSV |

An empty median with `n_sites` 0 means no site reported that virus that week.

The `*_level` columns were computed here from the cutoff table below. A value equal to a cutoff goes in the lower band. They are not CDC's published state category.

| Virus | Very Low | Low | Moderate | High | Very High |
|---|---|---|---|---|---|
| SARS-CoV-2 | ≤2.6 | to 4.9 | to 7.9 | to 11.6 | >11.6 |
| Influenza A | ≤2.4 | to 5.5 | to 10.2 | to 15.6 | >15.6 |
| RSV | ≤1.7 | to 3.4 | to 5.4 | to 8.1 | >8.1 |

## Gaps and cautions

- **Last week is partial.** 2026-11-28 has 1,918 site rows against about 2,700 to 3,200 in other weeks. Expect its values to move when CDC fills it in.
- **No new data before Thursday.** CDC publishes on Fridays, so the next release is Fri Dec 11, the day after the hackathon. This file is current as of the Dec 4 release.
- **North Dakota and Puerto Rico:** no rows at all in this window.
- **DC:** missing 2026-09-19 through 2026-10-17 (5 weeks).
- **Guam:** present only 08-01, 08-08, 08-15, 08-29 and 09-05.
- **Oregon and U.S. Virgin Islands:** missing 2026-11-28.
- **Empty virus cells:** Influenza A missing for Montana (9 weeks), New Mexico (8), Oklahoma (2). RSV missing for Montana (9), Wyoming (9), New Mexico (8), Oklahoma (1).
- **Many values are exactly 1.** About 66% of flu and 87% of RSV state medians are 1, against 9% for COVID. Site values of exactly 1 look like a floor in CDC's data (not confirmed), so low-season flu and RSV show little variation.
- **Small site counts.** Some states rest on one or two plants (for example DC, Louisiana, Mississippi, Tennessee), so their medians jump week to week. Use the `n_sites` columns to weight or flag them.
- **History can change.** CDC recalculates baselines (COVID Apr 1 and Oct 1, flu and RSV Aug 1), which rewrites earlier values. This is a snapshot of the Dec 4 release.
- **Not cached:** the full site-level history back to 2022 (about 594,000 rows). Only the state-level medians for this season are here.
