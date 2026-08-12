#!/usr/bin/env python3
"""Low-overhead resumable runner for the local Warehouse dense experiment."""

from __future__ import annotations

import csv
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "dataset_sample/movingai/warehouse_local_dense20_45_random25/manifest.csv"
DATASET = ROOT / "dataset_sample/movingai/warehouse_local_dense20_45_random25"
EXECUTABLE = ROOT / "build_pc_corridor/Release/main.exe"
OUTPUT = ROOT / "results/gacbs-warehouse-local-dense20-45-three-mode-20260812-60s-seed1"
TIME_LIMIT = 60.0
SEED = 1
EXPECTED_CASES = 150
EXPECTED_RUNS = 450
MODES = (
    ("fixed_k1", 1, "fixed"),
    ("fixed_k8", 8, "fixed"),
    ("adaptive_k8", 8, "adaptive"),
)


def iso_now() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def atomic_json(path: Path, payload: dict[str, object]) -> None:
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(temporary, path)


def diagnostics_value(path: Path, key: str) -> str:
    if not path.exists():
        return ""
    pattern = re.compile(rf"^\s*{re.escape(key)}:\s*(.*?)\s*$")
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = pattern.match(line)
        if match:
            return match.group(1)
    return ""


def completed_diagnostics() -> list[Path]:
    return list((OUTPUT / "main").glob("scenario-*/*/warehouse-10-20-10-2-1/random/*-diagnostics.yaml"))


def summarize_progress() -> dict[str, object]:
    paths = completed_diagnostics()
    success = sum(diagnostics_value(path, "final_success").lower() == "true" for path in paths)
    timeout = sum(diagnostics_value(path, "timed_out").lower() == "true" for path in paths)
    failed = len(paths) - success - timeout
    return {
        "completed_runs": len(paths),
        "success": success,
        "timeout": timeout,
        "other_finalized": failed,
    }


def write_status(state: str, message: str, started: float, current: dict[str, object] | None = None) -> None:
    progress = summarize_progress()
    completed = int(progress["completed_runs"])
    elapsed = max(0.0, time.monotonic() - started)
    remaining = EXPECTED_RUNS - completed
    estimate = None if completed == 0 else elapsed / completed * remaining
    payload: dict[str, object] = {
        "state": state,
        "phase": "complete" if state == "complete" else "main",
        **progress,
        "planned_main_runs": EXPECTED_RUNS,
        "remaining_runs": max(0, remaining),
        "progress_percent": round(100.0 * completed / EXPECTED_RUNS, 2),
        "elapsed_seconds_since_resume": round(elapsed, 1),
        "estimated_remaining_seconds": None if estimate is None else round(estimate, 1),
        "current_message": message,
        "current": current,
        "executable": str(EXECUTABLE),
        "executable_sha256": sha256(EXECUTABLE),
        "manifest": str(MANIFEST),
        "manifest_sha256": sha256(MANIFEST),
        "seed": SEED,
        "time_limit_seconds": TIME_LIMIT,
        "updated_at": iso_now(),
        "runner_pid": os.getpid(),
        "controller": "run_warehouse_dense_three_mode.py",
    }
    atomic_json(OUTPUT / "status.json", payload)


def load_cases() -> list[dict[str, str]]:
    with MANIFEST.open(newline="", encoding="utf-8-sig") as handle:
        rows = list(csv.DictReader(handle))
    if len(rows) != EXPECTED_CASES:
        raise RuntimeError(f"expected {EXPECTED_CASES} cases, found {len(rows)}")
    expected_agents = {20, 25, 30, 35, 40, 45}
    if {int(row["agents"]) for row in rows} != expected_agents:
        raise RuntimeError("unexpected agent levels")
    return rows


def run_one(case: dict[str, str], scenario: int, mode: tuple[str, int, str]) -> None:
    mode_name, top_k, policy = mode
    instance = Path(case["instance"]).name
    stem = Path(instance).stem + "-r01"
    run_dir = OUTPUT / "main" / f"scenario-{scenario:02d}" / mode_name / case["map"] / case["scenario_type"]
    run_dir.mkdir(parents=True, exist_ok=True)
    diagnostics = run_dir / f"{stem}-diagnostics.yaml"
    if diagnostics.exists():
        return

    solution = run_dir / f"{stem}-solution.yaml"
    stdout = run_dir / f"{stem}-stdout.log"
    stderr = run_dir / f"{stem}-stderr.log"
    instance_path = DATASET / case["map"] / case["scenario_type"] / instance
    arguments = [
        str(EXECUTABLE),
        "--input", str(instance_path),
        "--output", str(solution),
        "--algorithm", "gacbs_pc_corridor_topk",
        "--gacbs-seed", str(SEED),
        "--gacbs-time-limit", str(TIME_LIMIT),
        "--gacbs-corridor-top-k", str(top_k),
        "--gacbs-diagnostics", str(diagnostics),
        "--gacbs-corridor-topk-policy", policy,
    ]
    with stdout.open("w", encoding="utf-8") as out, stderr.open("w", encoding="utf-8") as err:
        completed = subprocess.run(arguments, stdout=out, stderr=err, check=False)
    if not diagnostics.exists():
        raise RuntimeError(
            f"run produced no diagnostics: scenario={scenario:02d}, mode={mode_name}, "
            f"instance={instance}, exit={completed.returncode}"
        )


def write_index(cases: list[dict[str, str]]) -> None:
    rows: list[dict[str, object]] = []
    for scenario in range(1, 26):
        scenario_cases = sorted(
            (row for row in cases if int(row["scenario_id"]) == scenario),
            key=lambda row: int(row["agents"]),
        )
        for mode_name, top_k, policy in MODES:
            for case in scenario_cases:
                instance = Path(case["instance"]).name
                stem = Path(instance).stem + "-r01"
                diag = OUTPUT / "main" / f"scenario-{scenario:02d}" / mode_name / case["map"] / case["scenario_type"] / f"{stem}-diagnostics.yaml"
                rows.append(
                    {
                        "scenario_block": f"{scenario:02d}",
                        "map": case["map"],
                        "scenario_type": case["scenario_type"],
                        "scenario_id": scenario,
                        "agents": int(case["agents"]),
                        "instance": instance,
                        "mode": mode_name,
                        "top_k": top_k,
                        "policy": policy,
                        "final_success": diagnostics_value(diag, "final_success"),
                        "timed_out": diagnostics_value(diag, "timed_out"),
                        "final_cost": diagnostics_value(diag, "final_cost"),
                        "diagnostics": str(diag.relative_to(ROOT)),
                    }
                )
    with (OUTPUT / "run-index.csv").open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def main() -> int:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    cases = load_cases()
    write_status("running", "Resuming the 450-run experiment with the low-overhead controller.", started)
    try:
        for scenario in range(1, 26):
            scenario_cases = sorted(
                (row for row in cases if int(row["scenario_id"]) == scenario),
                key=lambda row: int(row["agents"]),
            )
            rotation = (scenario - 1) % len(MODES)
            ordered_modes = MODES[rotation:] + MODES[:rotation]
            for mode in ordered_modes:
                for case in scenario_cases:
                    current = {
                        "scenario": scenario,
                        "mode": mode[0],
                        "agents": int(case["agents"]),
                        "instance": Path(case["instance"]).name,
                    }
                    write_status("running", "Running paired Warehouse experiment.", started, current)
                    run_one(case, scenario, mode)
                    write_status("running", "Completed one run.", started, current)
        progress = summarize_progress()
        if int(progress["completed_runs"]) != EXPECTED_RUNS:
            raise RuntimeError(f"expected {EXPECTED_RUNS} diagnostics, found {progress['completed_runs']}")
        write_index(cases)
        write_status("complete", "All 450 Warehouse three-mode runs completed.", started)
        return 0
    except Exception as exc:
        write_status("failed", str(exc), started)
        raise


if __name__ == "__main__":
    raise SystemExit(main())
