#!/usr/bin/env python3
"""Emit one read-only JSON snapshot of the cloud corridor-500 experiment."""

from __future__ import annotations

import csv
import json
import os
from collections import defaultdict
from pathlib import Path


ROOT = Path(
    "/root/autodl-tmp/GACBS-corridor500-cloud-20260809/results/"
    "gacbs-corridor500-five-mode-cloud-20260809-60s-seed1"
)


def read_text(name: str) -> str:
    path = ROOT / name
    return path.read_text(encoding="utf-8", errors="replace") if path.exists() else ""


def mtime(name: str) -> float | None:
    path = ROOT / name
    return path.stat().st_mtime if path.exists() else None


status_text = read_text("status.json")
status = json.loads(status_text) if status_text else {}
summary_path = ROOT / "summary.csv"
if summary_path.exists():
    with summary_path.open(newline="", encoding="utf-8-sig") as handle:
        rows = list(csv.DictReader(handle))
else:
    rows = []

walls: list[float] = []
groups: dict[tuple[str, str], dict[str, object]] = defaultdict(dict)
for row in rows:
    key = (row.get("map", "unknown"), row.get("mode") or row.get("algorithm", "unknown"))
    group = groups[key]
    if not group:
        group.update(map=key[0], mode=key[1], runs=0, success=0, timeout=0, failed=0,
                     wall_sum=0.0, wall_n=0)
    group["runs"] = int(group["runs"]) + 1
    succeeded = str(row.get("final_success", "")).lower() in {"true", "1"}
    timed_out = str(row.get("timed_out", "")).lower() in {"true", "1"}
    if succeeded:
        group["success"] = int(group["success"]) + 1
    if timed_out:
        group["timeout"] = int(group["timeout"]) + 1
    if not succeeded and not timed_out:
        group["failed"] = int(group["failed"]) + 1
    try:
        wall = float(row.get("wall_seconds", ""))
    except (TypeError, ValueError):
        continue
    walls.append(wall)
    group["wall_sum"] = float(group["wall_sum"]) + wall
    group["wall_n"] = int(group["wall_n"]) + 1

for group in groups.values():
    count = int(group["wall_n"])
    group["avg_wall_seconds"] = float(group["wall_sum"]) / count if count else None

pid = status.get("runner_pid")
runner_alive = False
if isinstance(pid, int):
    try:
        os.kill(pid, 0)
        runner_alive = True
    except OSError:
        pass

print(json.dumps({
    "status": status,
    "summary_rows": len(rows),
    "wall_count": len(walls),
    "wall_sum": sum(walls),
    "wall_avg": sum(walls) / len(walls) if walls else None,
    "runner_alive": runner_alive,
    "summary_mtime": mtime("summary.csv"),
    "status_mtime": mtime("status.json"),
    "stdout_mtime": mtime("controller-stdout.log"),
    "stderr_mtime": mtime("controller-stderr.log"),
    "groups": sorted(groups.values(), key=lambda item: (str(item["map"]), str(item["mode"]))),
    "failed_rows": [
        {key: row.get(key, "") for key in ("map", "mode", "instance", "exit_code", "final_success", "timed_out", "out_of_memory")}
        for row in rows
        if str(row.get("final_success", "")).lower() not in {"true", "1"}
        and str(row.get("timed_out", "")).lower() not in {"true", "1"}
    ][-20:],
    "stdout_tail": "\n".join(read_text("controller-stdout.log").splitlines()[-15:]),
    "stderr_tail": "\n".join(read_text("controller-stderr.log").splitlines()[-30:]),
}, ensure_ascii=False))
