#!/usr/bin/env python3
"""Run the corridor-500 five-mode protocol on a Linux CUDA host.

This is the Linux counterpart of run_gacbs_five_mode_corridor500.ps1.  It
keeps the same 25 scenario blocks, cyclic five-mode order, solver arguments,
60-second solver limit and seed.  Results are written after every run so an
interrupted cloud job can be resumed safely.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import re
import subprocess
import time
from collections import OrderedDict
from datetime import datetime, timezone
from pathlib import Path


EXPECTED_AGENTS = {
    "random-32-32-20": [30, 40, 50, 60, 70],
    "warehouse-10-20-10-2-1": [50, 70, 90, 110, 130],
    "room-64-64-8": [15, 20, 25, 30, 35],
    "maze-128-128-1": [6, 9, 12, 15, 18],
}

MODES = [
    {"name": "gacbs", "algorithm": "gacbs", "top_k": 1, "policy": "fixed"},
    {"name": "gacbs_pc", "algorithm": "gacbs_pc", "top_k": 1, "policy": "fixed"},
    {"name": "fixed_k1", "algorithm": "gacbs_pc_corridor_topk", "top_k": 1, "policy": "fixed"},
    {"name": "fixed_k8", "algorithm": "gacbs_pc_corridor_topk", "top_k": 8, "policy": "fixed"},
    {"name": "adaptive_k8", "algorithm": "gacbs_pc_corridor_topk", "top_k": 8, "policy": "adaptive"},
]

BASE_FIELDS = [
    "instance", "algorithm", "repetition", "seed", "agents", "exit_code",
    "wall_seconds", "final_success", "timed_out", "out_of_memory",
    "out_of_memory_source", "out_of_memory_stage", "final_cost",
    "high_level_splits", "high_level_nodes", "diagnostics_file", "map",
    "scenario_type", "phase_a_geometric", "phase_a_safe",
    "phase_a_accepted", "phase_a_success", "phase_a_timed_out", "mode",
    "scenario_block",
]


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def read_diag(path: Path) -> dict[str, str]:
    if not path.exists():
        return {}
    values: dict[str, str] = {}
    pattern = re.compile(r"^\s*([A-Za-z0-9_]+):\s*(.*?)\s*$")
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = pattern.match(line)
        if not match:
            continue
        value = match.group(2).split(" #", 1)[0].strip().strip('"')
        values[match.group(1)] = value
    return values


def write_csv(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = list(BASE_FIELDS)
    seen = set(fields)
    for row in rows:
        for key in row:
            if key not in seen:
                fields.append(key)
                seen.add(key)
    temporary = path.with_suffix(path.suffix + ".tmp")
    with temporary.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    temporary.replace(path)


def utc_now() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--dataset-root", type=Path, required=True)
    parser.add_argument("--executable", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--time-limit", type=float, default=60.0)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()

    args.root = args.root.resolve()
    args.manifest = args.manifest.resolve()
    args.dataset_root = args.dataset_root.resolve()
    args.executable = args.executable.resolve()
    args.output = args.output.resolve()
    if args.time_limit <= 0:
        raise ValueError("time limit must be positive")
    for path in (args.manifest, args.dataset_root, args.executable):
        if not path.exists():
            raise FileNotFoundError(path)

    with args.manifest.open(newline="", encoding="utf-8-sig") as handle:
        cases = list(csv.DictReader(handle))
    if len(cases) != 500:
        raise RuntimeError(f"corridor manifest must contain 500 cases, got {len(cases)}")
    for map_name, expected in EXPECTED_AGENTS.items():
        selected = [case for case in cases if case["map"] == map_name]
        agents = sorted({int(case["agents"]) for case in selected})
        if len(selected) != 125 or agents != expected:
            raise RuntimeError(f"unexpected coverage for {map_name}: {len(selected)} cases, {agents}")

    args.output.mkdir(parents=True, exist_ok=True)
    summary_path = args.output / "summary.csv"
    rows: list[dict[str, str]] = []
    if args.resume and summary_path.exists():
        with summary_path.open(newline="", encoding="utf-8-sig") as handle:
            rows = list(csv.DictReader(handle))
    completed = {(row["scenario_block"], row["mode"], row["instance"]) for row in rows}
    started = time.monotonic()

    def write_status(state: str, phase: str, message: str) -> None:
        elapsed = max(0.0, time.monotonic() - started)
        done = len(rows)
        payload = {
            "state": state,
            "phase": phase,
            "completed_runs": done,
            "planned_main_runs": 2500,
            "remaining_runs": max(0, 2500 - done),
            "progress_percent": round(100.0 * done / 2500, 2),
            "elapsed_seconds": round(elapsed, 1),
            "estimated_remaining_seconds": round(elapsed / done * (2500 - done), 1) if done else None,
            "current_message": message,
            "executable": str(args.executable),
            "executable_sha256": sha256(args.executable),
            "manifest": str(args.manifest),
            "manifest_sha256": sha256(args.manifest),
            "seed": args.seed,
            "time_limit_seconds": args.time_limit,
            "updated_at": utc_now(),
            "runner_pid": os.getpid(),
        }
        temporary = args.output / "status.json.tmp"
        temporary.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        temporary.replace(args.output / "status.json")

    metadata = {
        "design": "500 corridor-heavy MovingAI cases x five paired GACBS modes",
        "maps": sorted(EXPECTED_AGENTS),
        "agent_levels": EXPECTED_AGENTS,
        "scenario_type": "random",
        "scenarios_per_cell": 25,
        "source_case_count": 500,
        "planned_run_count": 2500,
        "mode_names": [mode["name"] for mode in MODES],
        "order_design": "Scenario-id blocks 01-25 with cyclic five-mode Latin rotation",
        "source_manifest": str(args.manifest),
        "source_manifest_sha256": sha256(args.manifest),
        "executable": str(args.executable),
        "executable_sha256": sha256(args.executable),
        "time_limit_seconds": args.time_limit,
        "seed": args.seed,
        "started_at": utc_now(),
        "controller": "run_gacbs_five_mode_corridor500_linux.py",
    }
    (args.output / "run-metadata.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")

    try:
        write_status("running", "main", "Starting 2500 five-mode runs.")
        for scenario_id in range(1, 26):
            label = f"{scenario_id:02d}"
            scenario_cases = [case for case in cases if int(case["scenario_id"]) == scenario_id]
            if len(scenario_cases) != 20:
                raise RuntimeError(f"scenario {label} expected 20 cases, got {len(scenario_cases)}")
            rotation = (scenario_id - 1) % len(MODES)
            ordered_modes = [MODES[(rotation + offset) % len(MODES)] for offset in range(len(MODES))]
            for mode in ordered_modes:
                grouped: OrderedDict[tuple[str, str], list[dict[str, str]]] = OrderedDict()
                for case in scenario_cases:
                    grouped.setdefault((case["map"], case["scenario_type"]), []).append(case)
                for (map_name, scenario_type), group_cases in grouped.items():
                    group_dir = args.output / "main" / f"scenario-{label}" / mode["name"] / map_name / scenario_type
                    group_dir.mkdir(parents=True, exist_ok=True)
                    group_rows: list[dict[str, str]] = []
                    for case in group_cases:
                        key = (label, mode["name"], Path(case["instance"]).name)
                        if key in completed:
                            continue
                        instance = args.dataset_root / map_name / scenario_type / Path(case["instance"]).name
                        stem = instance.stem
                        run_stem = f"{stem}-r01"
                        solution = group_dir / f"{run_stem}-solution.yaml"
                        diagnostics = group_dir / f"{run_stem}-diagnostics.yaml"
                        stdout_path = group_dir / f"{run_stem}-stdout.log"
                        stderr_path = group_dir / f"{run_stem}-stderr.log"
                        message = f"Scenario {label}, mode {mode['name']}, {map_name}, {instance.name}"
                        write_status("running", "main", message)
                        print(f"run: {message}", flush=True)
                        command = [
                            str(args.executable), "--input", str(instance), "--output", str(solution),
                            "--algorithm", mode["algorithm"], "--gacbs-seed", str(args.seed),
                            "--gacbs-time-limit", str(args.time_limit), "--gacbs-corridor-top-k",
                            str(mode["top_k"]), "--gacbs-diagnostics", str(diagnostics),
                        ]
                        if mode["algorithm"] == "gacbs_pc_corridor_topk":
                            command += ["--gacbs-corridor-topk-policy", mode["policy"]]
                        begun = time.monotonic()
                        with stdout_path.open("w", encoding="utf-8") as out, stderr_path.open("w", encoding="utf-8") as err:
                            result = subprocess.run(command, cwd=args.root, stdout=out, stderr=err, check=False)
                        wall = time.monotonic() - begun
                        diag = read_diag(diagnostics)
                        row = {
                            "instance": instance.name,
                            "algorithm": mode["algorithm"],
                            "repetition": "1",
                            "seed": str(args.seed),
                            "agents": str(case["agents"]),
                            "exit_code": str(result.returncode),
                            "wall_seconds": f"{wall:.6f}",
                            "final_success": diag.get("final_success", ""),
                            "timed_out": diag.get("timed_out", ""),
                            "out_of_memory": diag.get("out_of_memory", ""),
                            "out_of_memory_source": diag.get("out_of_memory_source", ""),
                            "out_of_memory_stage": diag.get("out_of_memory_stage", ""),
                            "final_cost": diag.get("final_cost", ""),
                            "high_level_splits": diag.get("split_events", ""),
                            "high_level_nodes": diag.get("high_level_nodes_materialized", ""),
                            "diagnostics_file": str(diagnostics),
                            "map": map_name,
                            "scenario_type": scenario_type,
                            "phase_a_geometric": case.get("phase_a_geometric", ""),
                            "phase_a_safe": case.get("phase_a_safe", ""),
                            "phase_a_accepted": case.get("phase_a_accepted", ""),
                            "phase_a_success": case.get("phase_a_success", ""),
                            "phase_a_timed_out": case.get("phase_a_timed_out", ""),
                            "mode": mode["name"],
                            "scenario_block": label,
                        }
                        for diag_key, diag_value in diag.items():
                            row.setdefault(diag_key, diag_value)
                        rows.append(row)
                        group_rows.append(row)
                        completed.add(key)
                        write_csv(group_dir / "summary.csv", group_rows)
                        write_csv(summary_path, rows)
                        write_status("running", "main", f"Completed {message}")
        if len(rows) != 2500:
            raise RuntimeError(f"main experiment expected 2500 rows, got {len(rows)}")
        write_status("complete", "complete", "All 2500 corridor-heavy five-mode runs completed.")
        print("All 2500 corridor-heavy five-mode runs completed.", flush=True)
    except Exception as exc:
        write_status("failed", "failed", str(exc))
        raise


if __name__ == "__main__":
    main()
