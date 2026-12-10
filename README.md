# Varalustro

Live map (aggregate layer only): https://varalustro.pages.dev

## Summary

**Why this matters.** In 2016, researchers in Portland, Oregon, found toxic metals in the air that routine monitoring had missed, and residents learned long after the first signs (OPB, March 3, 2016). Public health signals are often thin, slow or scattered. Varalustro shows how private signals can be pooled, encrypted end to end, to show risk sooner without exposing anyone.

**What it is.** A US states map shaded by last Friday's official CDC wastewater level for SARS-CoV-2, with a daily estimate of where each state's next CDC update is heading.

**Why.** Wastewater data updates once a week, so health departments wait between Fridays. Symptom-search counts arrive daily, but they are sensitive and on their own they have misled before, so they are only usable if nobody but the health agency can read them and every estimate stays anchored to wastewater.

**How.** Providers encrypt their daily per-state counts on their side with the agency's public key. The Niobium Fog runs the nowcast on the ciphertext with CKKS (Fully Homomorphic Encryption for real numbers) and returns an encrypted result. Only the agency decrypts it, and the public map shows state-level aggregates only. The model recalibrates to the official wastewater value every Friday.

**Result.** On the Fog, the encrypted result matched the plaintext twin on all 4,343 state-days shown, to within 1.2e-9, with no level changes.

**Running today:** the encrypted nowcast on the Fog, matched to the plaintext twin on all 4,343 state-days.

A 2-of-2 threshold-key prototype (agency and one hospital) runs the same nowcast, a circuit that needs no evaluation keys, on the Fog with synthetic data and noise flooding; neither party can decrypt alone; max difference from the plaintext twin about 1e-8, with no risk level changes across the 4,343 state-days. Prototype: tested on the Fog with OpenFHE's CKKS noise-flooding decryption mode (NOISE_FLOODING_DECRYPT, two-phase noise estimation), which OpenFHE still marks as experimental. Statistical security and adversarial query settings were left at library defaults and would be chosen deliberately for production. (OpenFHE's NOISE_FLOODING_MULTIPARTY mode applies to BFV/BGV, not CKKS.) Code and run script: `threshold/` (`bash threshold/run_threshold.sh`).

**Next:** threshold keys with noise flooding in the main pipeline, with production security settings, so no single party can decrypt alone, and encrypted self-reports from people's own devices (see Where this goes).

**Honest limits.** The search counts here are **synthetic** and were generated to run ahead of wastewater, so this shows the method works end to end, not that real search data predicts illness or that a real lead time exists. States under the minimum group size show "not enough data". For public health readiness only.

## Protected from whom

- [x] The Fog operator: computes on ciphertext, never sees values
- [x] The network and cloud host: carry ciphertext only
- [x] Other providers: never see each other's counts (by design; the demo has one synthetic provider)
- [x] The public: sees state-level aggregates only
- [ ] The agency: single key in the main pipeline; a 2-of-2 threshold prototype also runs on the Fog

## What the map shows

Each state tile is shaded by its most recent official CDC level for SARS-CoV-2 (Very Low to Very High) and carries an arrow for the encrypted estimate: up when the whole uncertainty band sits above last Friday's value, down when it sits below, and a flat arrow otherwise. Selecting a state shows the official value, the estimate and its band in words. A date slider replays the season from Aug 28 to Nov 28, 2026.

States whose last 7 days hold fewer than 200 searches show "not enough data". Their counts are replaced with zeros before encryption, so the real counts never enter. North Dakota has no CDC wastewater data in this window.

Open `web/index.html` in a browser. It reads `web/nowcast.js`, which the Fog run writes.

## Privacy model

There is one data owner: the public health agency. Search providers encrypt their daily per-state counts with the agency's public key, the compute service (the Niobium Fog) runs the model on ciphertext, and only the agency holds the secret key and can decrypt. In this demo one VM plays both the providers and the agency.

```mermaid
flowchart LR
  P[Provider<br/>daily counts by state] --> E[Encrypted on the<br/>provider's side<br/>agency public key]
  E --> F[Niobium Fog<br/>computes on ciphertext]
  C[CDC wastewater<br/>public weekly value] -->|recalibrates every Friday| F
  F --> R[Encrypted result]
  R --> A[Agency decrypts<br/>only key holder]
  A --> M[Public map<br/>aggregates only]
```

## What the Fog sees

Texas, Nov 28, 2026, as the map shows it: official level High (8.1, week ending Nov 21); estimate for the next update Moderate, about 7.0, usually between 4.8 and 9.1, so no clear change yet.

The same estimate as the Fog handled it, from the encrypted result of the Fog run that produced the map (synthetic data):

```
0a f6 c9 63 f9 03 75 e1 cd b9 fc f3 58 05 30 fd
20 f5 7f 27 0b 07 67 44 62 a0 e3 bb 97 0a 6a 1c
5b 92 ad a3 ea 07 8e 41 1b 54 0c ba 69 06 25 7b
4f 47 d1 14 ad 07 bd dd cc 84 f2 2c fc 04 8a ee
```

64 bytes shown of the encrypted result the Fog returned. The Fog produced this without ever seeing the value. Only the key holder(s) can decrypt it.

| Party | What it sees |
|---|---|
| Provider | Its own count |
| Transport and the Fog | Ciphertext only |
| Agency | The decrypted aggregate (threshold prototype: agency and hospital together) |
| Public | State totals only |

- **What the compute service sees:** ciphertext, the public key, and its own model weights. It holds no secret key and refuses to start if one is present in its folder (`run_test.sh` checks this on every run).
- **What the agency learns:** one estimate per state per day. It never receives an individual's search.
- **Aggregate only, with a minimum group size:** a state-day with fewer than 200 searches over 7 days is replaced with zeros before encryption, so the real counts never enter and a small group cannot be singled out from the output.
- **Anchored to wastewater:** every estimate is the official CDC value plus a modeled change, and the model is refit every Friday when the new value arrives. Search signals on their own drifted badly in the past (Lazer et al., "The Parable of Google Flu", Science, 2014), so nothing here is published from search data alone.
- **Use:** public health readiness at state level only. It measures the system, never a person, and it is not for targeting, policing or insurance.

Not covered: a malicious compute service that returns a wrong result, side channels such as timing, and collusion between the agency and a provider. Publishing decrypted CKKS values is a known risk class; values are rounded to two decimals, and this is not a full mitigation.

**Next step: threshold keys.** With the agency and each hospital holding a share, decryption needs them together (threshold or multiparty CKKS). No single party could then decrypt alone. A 2-of-2 prototype already runs on the Fog (see Running today); bringing it into the main pipeline is the next step.

## What happens on the Fog

1. The client encodes the inputs (7 days of counts, every state and day in the slots of one ciphertext per day) and encrypts them with CKKS under the agency's public key.
2. The ciphertexts, the encryption context and the public key are submitted as a Fog job. This circuit needs no evaluation keys (no rotations or ciphertext-by-ciphertext multiplies).
3. The Fog runs the nowcast circuit on the ciphertext.
4. The encrypted result returns to the client.
5. The client decrypts it and checks it against the plaintext twin: matched on all 4,343 state-days.

The secret key never leaves the client.

## The computation

For every state and day, packed into the slots of one ciphertext per day of history:

```
estimate = offset + sum over the last 7 days of  weight[day] * search_count[day]
offset   = intercept + anchor_weight * last Friday's CDC value
```

The weights already include each state's panel size, so one multiply turns a count into a weighted rate. The server does 7 ciphertext-by-plaintext multiplies and 7 additions, which is one multiplicative level. The CKKS context uses ring dimension 65536, depth 2 and 128-bit security. Inputs start one level down, since the circuit uses only one level. The circuit needs no rotation or relinearization keys, and the result is compressed to one tower before it returns. Risk levels, arrows and bands are applied after decryption, in the clear, by the agency.

## Results

| Check | Result |
|---|---|
| Encrypted result on the Fog vs plaintext twin | max difference 1.2e-9 over 4,343 state-days, 0 level changes |
| Same check on CPU and in the local simulator | same agreement |

The plaintext twin (`data/twin.csv`, written by `design/design.py`) runs the exact circuit arithmetic in ordinary floating point, so any difference in the encrypted result comes from encryption alone. The plaintext twin and the encrypted circuit design follow Niobium's FHE Application Design Skill.

## Where this goes

**Next: self-reported symptoms.** A person submits a symptom report. It is encrypted on their device before it leaves, goes straight into the encrypted state total, and only the total is ever decrypted. The report form would carry one plain line: "Encrypted on my device before it leaves." It is not built yet and is shown with synthetic data only; it is not part of the public site. It would also need protection against repeat or fake submissions that doesn't identify the person submitting.

## Run it

Everything builds and runs on the event VM through `vm.sh` (`vm.cmd` on Windows). Copy `vm.env.example` to `vm.env` and set your VM address first.

```bash
python3 design/design.py        # on the laptop: reads data/raw, writes data/*.csv and the twin
./vm.sh "./run_test.sh --cpu"   # plain OpenFHE on the VM
./vm.sh "./run_test.sh --sim"   # record the trace, replay in the local simulator
./vm.sh "./run_test.sh"         # run the server on the Niobium Fog (needs fog login)
```

Each run checks the decrypted estimates against the plaintext twin (`data/twin.csv`), prints PASS or FAIL, and rewrites `web/nowcast.js`.

## Layout

| Path | What it is |
|---|---|
| `design/design.py` | Synthetic searches, weekly recalibrated model, minimum group size, plaintext twin |
| `design/compare.py` | Encrypted vs twin check and the map's data file |
| `app/common.hpp` | Parameters and the one shared circuit |
| `app/keygen.cpp`, `encrypt.cpp`, `decrypt.cpp` | Agency and provider side |
| `app/server.cpp` | Compute side: CPU, simulator or Fog |
| `run_test.sh` | Runs keygen, encrypt, server and decrypt with separate client and server folders |
| `threshold/` | 2-of-2 threshold-key prototype: noise estimate, joint keygen, fused decryption with noise flooding, single-party check |
| `web/` | The map page, local working copy |
| `site/` | Public copy of the map, aggregate layer only (`python design/build_site.py`) |
| `data/` | Derived inputs. `data/raw` (the cached CDC file) is not in the repository; see `data/README.md` |

## Data

CDC National Wastewater Surveillance System, Wastewater Viral Activity Level, dataset `atcp-73re` on data.cdc.gov, release of Dec 4, 2026 (public domain, US government work). State values are medians of site values. Approximate 2020 Census populations size the synthetic search volumes. No real personal data is used anywhere.

## Sources

- Data: CDC National Wastewater Surveillance System (public domain), including WastewaterSCAN data (Stanford, Emory and Verily), CC BY-NC 4.0. Search data is synthetic.
- WastewaterSCAN data is licensed CC BY-NC 4.0: non-commercial use only.
- CDC Wastewater Viral Activity Level for SARS-CoV-2, Influenza A and RSV: https://catalog.data.gov/dataset/cdc-wastewater-viral-activity-level-for-sars-cov-2-influenza-a-and-rsv
- CDC, wastewater surveillance success story: https://cdc.gov/advanced-molecular-detection/php/success-stories/wastewater-surveillance.html
- Lazer, Kennedy, King and Vespignani, "The Parable of Google Flu: Traps in Big Data Analysis" (Science, 2014): https://gking.harvard.edu/publication/the-parable-of-google-flu-traps-in-big-data-analysis/
- Privacy precedent, Chicago multi-site study: https://arxiv.org/pdf/2203.00146
- Third-party code notices: THIRD_PARTY_NOTICES.md.