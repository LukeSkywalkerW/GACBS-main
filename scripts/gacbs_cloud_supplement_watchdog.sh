#!/usr/bin/env bash
set -u

ROOT=/root/autodl-tmp/GACBS-corridor500-cloud-20260809
OUT="$ROOT/results/gacbs-corridor500-five-mode-supplement500-cloud-20260811-60s-seed1"
RUNNER="$ROOT/scripts/run_gacbs_five_mode_corridor500_supplement_linux.py"
MANIFEST="$ROOT/dataset_sample/movingai/corridor500_random25/manifest.csv"
DATASET="$ROOT/dataset_sample/movingai/corridor500_random25"
EXECUTABLE="$ROOT/build/main"

mkdir -p "$OUT"
echo $$ > "$OUT/watchdog.pid"

while true; do
  state=""
  runner_pid=""
  if [[ -f "$OUT/status.json" ]]; then
    state=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("state", ""))' "$OUT/status.json" 2>/dev/null || true)
    runner_pid=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("runner_pid", ""))' "$OUT/status.json" 2>/dev/null || true)
  fi
  if [[ "$state" == "complete" ]]; then
    exit 0
  fi
  if [[ -n "$runner_pid" ]] && kill -0 "$runner_pid" 2>/dev/null; then
    sleep 60
    continue
  fi

  echo "$(date -Is) starting/resuming supplement controller" >> "$OUT/watchdog.log"
  nohup env GACBS_POOL_SCALE=1.0 python3 "$RUNNER" \
    --root "$ROOT" \
    --manifest "$MANIFEST" \
    --dataset-root "$DATASET" \
    --executable "$EXECUTABLE" \
    --output "$OUT" \
    --time-limit 60 \
    --seed 1 \
    --resume \
    >> "$OUT/controller-stdout.log" \
    2>> "$OUT/controller-stderr.log" &
  echo $! > "$OUT/controller.pid"
  sleep 60
done
