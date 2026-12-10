#!/usr/bin/env bash
# run_test.sh: keygen -> encrypt -> server -> decrypt, then compare to the plaintext twin.
#
# Usage: ./run_test.sh [--cpu | --sim | --sim-full | -h]
#   (no flag)   run the server on the Niobium Fog under `fog submit` (records hollow)
#   --cpu       plain OpenFHE on this machine
#   --sim       hollow record, replay in the local simulator
#   --sim-full  real-math record, replay in the local simulator
# Env: FOG_TARGET (default FOG; FUNC_SIM is the hardware-free simulator)
set -euo pipefail

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }
MODE=fog; FLAG=""; HOLLOW=""
case "${1:-}" in
  --cpu) MODE=cpu; FLAG=--cpu;;
  --sim) MODE=sim; HOLLOW=--hollow;;
  --sim-full) MODE=sim-full;;
  "") MODE=fog; HOLLOW=--hollow;;
  -h|--help) usage; exit 0;;
  *) usage; exit 2;;
esac
FOG_TARGET="${FOG_TARGET:-FOG}"

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"; RUN="$ROOT/run_$MODE"
CLIENT="$RUN/client_home"; SERVER="$RUN/server_home"
NSLOTS=$(( $(wc -l < "$ROOT/data/client_counts_synthetic.csv") - 1 ))

[ -f "$BUILD/CMakeCache.txt" ] || cmake -S "$ROOT" -B "$BUILD" >/dev/null
cmake --build "$BUILD" -j >/dev/null
rm -rf "$RUN" "$ROOT"/varalustro_server_workload_* "$ROOT"/nbcc_fhetch_replay_source_* "$ROOT"/fhetch_driver_source_*
mkdir -p "$CLIENT" "$SERVER"


echo "== Varalustro run: $MODE =="
"$BUILD/varalustro_keygen" "$CLIENT"
"$BUILD/varalustro_encrypt" "$CLIENT" "$ROOT/data/client_counts_synthetic.csv"

# Provision the server home: context, public key, model and ciphertext only.
cp "$CLIENT/cc.bin" "$CLIENT/pk.bin" "$CLIENT"/ct_lag*.bin "$SERVER/"
cp "$ROOT/data/server_model.csv" "$SERVER/"
# Negative test: the server must refuse a home that holds a secret key.
cp "$CLIENT/sk.bin" "$SERVER/sk.bin"
if "$BUILD/varalustro_server" "$SERVER" --cpu >/dev/null 2>&1; then
  echo "[FATAL] server started with a secret key in its home"; exit 1
fi
rm -f "$SERVER/sk.bin"
for f in sk.bin client_counts_synthetic.csv; do [ ! -e "$SERVER/$f" ] || { echo "[FATAL] $f in server home"; exit 1; }; done

cd "$ROOT"
case "$MODE" in
  fog)
    if [ ! -s "$HOME/.fog/credentials" ] && [ -z "${FOG_API_TOKEN:-}" ]; then
      echo "No Fog API key found. Sign in with: fog login"; echo "Account-free check: ./run_test.sh --sim"; exit 1
    fi
    fog submit "$BUILD/varalustro_server" "$SERVER" $HOLLOW --target="$FOG_TARGET";;
  *) "$BUILD/varalustro_server" "$SERVER" $FLAG $HOLLOW;;
esac
cp "$SERVER/ct_result.bin" "$CLIENT/"
"$BUILD/varalustro_decrypt" "$CLIENT" "$NSLOTS" "$RUN/estimates.csv"

python3 "$ROOT/design/compare.py" "$RUN/estimates.csv" "$MODE"
