#!/usr/bin/env bash
set -u

ROOT=/root/autodl-tmp/GACBS-corridor500-cloud-20260809
ORIGINAL="$ROOT/results/gacbs-corridor500-five-mode-cloud-20260809-60s-seed1"
SUPPLEMENT="$ROOT/results/gacbs-corridor500-five-mode-supplement500-cloud-20260811-60s-seed1"
OUT="$ROOT/results/gacbs-corridor500-failure-retry-cloud-20260811-60s-seed1"
RUNNER="$ROOT/scripts/run_gacbs_failure_retry_linux.py"
DATASET="$ROOT/dataset_sample/movingai/corridor500_random25"
EXECUTABLE="$ROOT/build/main"

mkdir -p "$OUT"
echo $$ > "$OUT/gatekeeper-watchdog.pid"
echo "$(date -Is) gatekeeper started; waiting for supplement completion" >> "$OUT/gatekeeper-watchdog.log"

while true; do
  retry_state=""
  retry_pid=""
  if [[ -f "$OUT/status.json" ]]; then
    retry_state=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("state", ""))' "$OUT/status.json" 2>/dev/null || true)
    retry_pid=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("runner_pid", ""))' "$OUT/status.json" 2>/dev/null || true)
  fi
  if [[ "$retry_state" == "complete" ]]; then
    echo "$(date -Is) retry complete; gatekeeper exiting" >> "$OUT/gatekeeper-watchdog.log"
    exit 0
  fi
  if [[ -n "$retry_pid" ]] && kill -0 "$retry_pid" 2>/dev/null; then
    sleep 60
    continue
  fi

  supplement_state=""
  supplement_rows="0"
  if [[ -f "$SUPPLEMENT/status.json" ]]; then
    supplement_state=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("state", ""))' "$SUPPLEMENT/status.json" 2>/dev/null || true)
  fi
  if [[ -f "$SUPPLEMENT/summary.csv" ]]; then
    supplement_rows=$(python3 -c 'import csv,sys; print(sum(1 for _ in csv.DictReader(open(sys.argv[1], encoding="utf-8-sig"))))' "$SUPPLEMENT/summary.csv" 2>/dev/null || echo 0)
  fi
  if [[ "$supplement_state" != "complete" || "$supplement_rows" != "500" ]]; then
    sleep 60
    continue
  fi

  echo "$(date -Is) supplement complete with 500 rows; starting/resuming failure retry" >> "$OUT/gatekeeper-watchdog.log"
  nohup env GACBS_POOL_SCALE=1.0 python3 "$RUNNER" \
    --root "$ROOT" \
    --dataset-root "$DATASET" \
    --executable "$EXECUTABLE" \
    --source-summary "$ORIGINAL/summary.csv" \
    --source-summary "$SUPPLEMENT/summary.csv" \
    --output "$OUT" \
    --time-limit 60 \
    --seed 1 \
    --resume \
    >> "$OUT/controller-stdout.log" \
    2>> "$OUT/controller-stderr.log" &
  echo $! > "$OUT/controller.pid"
  sleep 60
done
