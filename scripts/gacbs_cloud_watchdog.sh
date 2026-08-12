#!/usr/bin/env bash
set -u

ROOT=/root/autodl-tmp/GACBS-corridor500-cloud-20260809
OUTPUT="$ROOT/results/gacbs-corridor500-five-mode-cloud-20260809-60s-seed1"
RUNNER="$ROOT/scripts/run_gacbs_five_mode_corridor500_linux.py"
MANIFEST="$ROOT/dataset_sample/movingai/corridor500_random25/manifest.csv"
DATASET="$ROOT/dataset_sample/movingai/corridor500_random25"
EXECUTABLE="$ROOT/build/main"
WATCHDOG_LOG="$OUTPUT/watchdog.log"

mkdir -p "$OUTPUT"
echo "$(date --iso-8601=seconds) watchdog started pid=$$" >> "$WATCHDOG_LOG"

while true; do
  state=""
  runner_pid=""
  if [[ -f "$OUTPUT/status.json" ]]; then
    state="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("state", ""))' "$OUTPUT/status.json" 2>/dev/null || true)"
    runner_pid="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("runner_pid", ""))' "$OUTPUT/status.json" 2>/dev/null || true)"
  fi

  if [[ "$state" == "complete" ]]; then
    echo "$(date --iso-8601=seconds) experiment complete; watchdog exiting" >> "$WATCHDOG_LOG"
    exit 0
  fi

  if [[ -n "$runner_pid" ]] && kill -0 "$runner_pid" 2>/dev/null; then
    sleep 60
    continue
  fi

  echo "$(date --iso-8601=seconds) runner missing state=$state; resuming" >> "$WATCHDOG_LOG"
  nohup python3 -u "$RUNNER" \
    --root "$ROOT" \
    --manifest "$MANIFEST" \
    --dataset-root "$DATASET" \
    --executable "$EXECUTABLE" \
    --output "$OUTPUT" \
    --time-limit 60 \
    --seed 1 \
    --resume \
    >> "$OUTPUT/controller-stdout.log" \
    2>> "$OUTPUT/controller-stderr.log" \
    < /dev/null &

  sleep 90
done
