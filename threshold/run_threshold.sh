#!/usr/bin/env bash
# Threshold-key prototype (synthetic data): 2-of-2 keys, same circuit, fused decryption.
# Usage: threshold/run_threshold.sh [--cpu]    (no flag: server runs on the Fog)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"; RUN="$ROOT/run_threshold"
A="$RUN/party_A"; B="$RUN/party_B"; PUB="$RUN/public"; SERVER="$RUN/server_home"
MODE="${1:-fog}"
NSLOTS=$(( $(wc -l < "$ROOT/data/client_counts_synthetic.csv") - 1 ))

[ -f "$BUILD/CMakeCache.txt" ] || cmake -S "$ROOT" -B "$BUILD" >/dev/null
cmake --build "$BUILD" -j >/dev/null
rm -rf "$RUN" "$ROOT"/varalustro_server_workload_*
mkdir -p "$A" "$B" "$PUB" "$SERVER"

echo "== threshold toy: $MODE =="
NOISE=""
if [ "${FLOOD:-1}" = "1" ]; then
  NOISE=$("$BUILD/varalustro_noise_estimate" "$ROOT/data/client_counts_synthetic.csv" "$ROOT/data/server_model.csv")
  echo "noise flooding: phase-1 noise estimate (log2) $NOISE"
fi
"$BUILD/varalustro_keygen_threshold" "$A" "$B" "$PUB" $NOISE
"$BUILD/varalustro_encrypt" "$PUB" "$ROOT/data/client_counts_synthetic.csv"   # under the joint public key
cp "$PUB/cc.bin" "$PUB/pk.bin" "$PUB"/ct_lag*.bin "$ROOT/data/server_model.csv" "$SERVER/"
for f in sk.bin sk_share.bin; do [ ! -e "$SERVER/$f" ] || { echo "[FATAL] secret material in server home"; exit 1; }; done

cd "$ROOT"
if [ "$MODE" = "--cpu" ]; then
  "$BUILD/varalustro_server" "$SERVER" --cpu
else
  fog submit "$BUILD/varalustro_server" "$SERVER" --hollow --target="${FOG_TARGET:-FOG}"
fi
cp "$SERVER/ct_result.bin" "$PUB/"
"$BUILD/varalustro_decrypt_threshold" "$PUB" "$A" "$B" "$NSLOTS" "$RUN/estimates.csv" "$ROOT/data/twin.csv"
python3 - "$RUN/estimates.csv" <<'EOF'
import csv, sys
cut = [2.6, 4.9, 7.9, 11.6]
lvl = lambda v: next((i for i, c in enumerate(cut) if v <= c), 4)
est = {int(r["slot"]): float(r["estimate"]) for r in csv.DictReader(open(sys.argv[1]))}
twin = {int(r["slot"]): float(r["estimate"]) for r in csv.DictReader(open("data/twin.csv"))}
ok = [int(r["slot"]) for r in csv.DictReader(open("data/layout.csv")) if r["status"] == "ok"]
err = max(abs(est[i] - twin[i]) for i in ok)
flips = sum(lvl(est[i]) != lvl(twin[i]) for i in ok)
print(f"fused result vs plaintext twin: {len(ok)} state-days, max abs difference {err:.2e}, level flips {flips}")
print("PASS" if err < 1e-3 and flips == 0 else "FAIL")
EOF
