#!/usr/bin/env python3
"""Retry every non-timeout failure from the final combined cloud results once.

The original 2000-row batch and the independent 500-row supplement remain
read-only.  This runner builds an exact failed-run manifest from both summaries,
writes to a separate output directory, and supports map-aware resume keys.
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
from datetime import datetime, timezone
from pathlib import Path


MODES = {
    "gacbs": {"algorithm": "gacbs", "top_k": 1, "policy": "fixed"},
    "gacbs_pc": {"algorithm": "gacbs_pc", "top_k": 1, "policy": "fixed"},
    "fixed_k1": {"algorithm": "gacbs_pc_corridor_topk", "top_k": 1, "policy": "fixed"},
    "fixed_k8": {"algorithm": "gacbs_pc_corridor_topk", "top_k": 8, "policy": "fixed"},
    "adaptive_k8": {"algorithm": "gacbs_pc_corridor_topk", "top_k": 8, "policy": "adaptive"},
}

BASE_FIELDS = [
    "instance", "algorithm", "repetition", "seed", "agents", "exit_code",
    "wall_seconds", "final_success", "timed_out", "out_of_memory",
    "out_of_memory_source", "out_of_memory_stage", "final_cost",
    "high_level_splits", "high_level_nodes", "diagnostics_file", "map",
    "scenario_type", "mode", "scenario_block", "retry_attempt",
    "original_source", "original_exit_code", "original_wall_seconds",
    "original_out_of_memory", "original_diagnostics_file",
]


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def truth(value: object) -> bool:
    return str(value).strip().lower() == "true"


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


def read_diag(path: Path) -> dict[str, str]:
    if not path.exists():
        return {}
    values: dict[str, str] = {}
    pattern = re.compile(r"^\s*([A-Za-z0-9_]+):\s*(.*?)\s*$")
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = pattern.match(line)
        if match:
            values[match.group(1)] = match.group(2).split(" #", 1)[0].strip().strip('"')
    return values


def write_csv(path: Path, rows: list[dict[str, str]]) -> None:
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


def now() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--dataset-root", type=Path, required=True)
    parser.add_argument("--executable", type=Path, required=True)
    parser.add_argument("--source-summary", type=Path, action="append", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--time-limit", type=float, default=60.0)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()

    args.root = args.root.resolve()
    args.dataset_root = args.dataset_root.resolve()
    args.executable = args.executable.resolve()
    args.source_summary = [path.resolve() for path in args.source_summary]
    args.output = args.output.resolve()
    for path in [args.root, args.dataset_root, args.executable, *args.source_summary]:
        if not path.exists():
            raise FileNotFoundError(path)
    if args.time_limit <= 0:
        raise ValueError("time limit must be positive")

    combined: list[dict[str, str]] = []
    for source in args.source_summary:
        for row in read_rows(source):
            copied = dict(row)
            copied["_source_summary"] = str(source)
            combined.append(copied)
    if len(combined) != 2500:
        raise RuntimeError(f"combined source summaries expected 2500 rows, got {len(combined)}")

    strict_keys = [
        (row.get("scenario_block", ""), row.get("mode", ""), row.get("map", ""),
         row.get("instance", ""), row.get("repetition", ""), row.get("seed", ""))
        for row in combined
    ]
    if len(set(strict_keys)) != 2500:
        raise RuntimeError("combined source summaries contain duplicate strict keys")

    failures = [
        row for row in combined
        if not truth(row.get("final_success")) and not truth(row.get("timed_out"))
    ]
    mode_order = {name: index for index, name in enumerate(MODES)}
    failures.sort(key=lambda row: (
        int(row.get("scenario_block", "0") or 0),
        mode_order.get(row.get("mode", ""), 99),
        row.get("map", ""), row.get("instance", ""),
    ))
    for row in failures:
        if row.get("mode") not in MODES:
            raise RuntimeError(f"unknown mode in failed row: {row.get('mode')}")

    args.output.mkdir(parents=True, exist_ok=True)
    manifest_path = args.output / "failed-runs-manifest.csv"
    manifest_fields = [
        "scenario_block", "mode", "map", "scenario_type", "agents", "instance",
        "repetition", "seed", "original_source", "original_exit_code",
        "original_wall_seconds", "original_out_of_memory", "original_diagnostics_file",
    ]
    manifest_rows = [{
        "scenario_block": row.get("scenario_block", ""),
        "mode": row.get("mode", ""),
        "map": row.get("map", ""),
        "scenario_type": row.get("scenario_type", "random"),
        "agents": row.get("agents", ""),
        "instance": row.get("instance", ""),
        "repetition": row.get("repetition", "1"),
        "seed": row.get("seed", str(args.seed)),
        "original_source": row.get("_source_summary", ""),
        "original_exit_code": row.get("exit_code", ""),
        "original_wall_seconds": row.get("wall_seconds", ""),
        "original_out_of_memory": row.get("out_of_memory", ""),
        "original_diagnostics_file": row.get("diagnostics_file", ""),
    } for row in failures]
    with manifest_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=manifest_fields)
        writer.writeheader()
        writer.writerows(manifest_rows)

    summary_path = args.output / "summary.csv"
    rows: list[dict[str, str]] = read_rows(summary_path) if args.resume and summary_path.exists() else []
    completed = {
        (row.get("scenario_block", ""), row.get("mode", ""), row.get("map", ""),
         row.get("instance", ""), row.get("retry_attempt", "1"))
        for row in rows
    }
    planned = len(failures)
    started = time.monotonic()

    def write_status(state: str, phase: str, message: str) -> None:
        elapsed = max(0.0, time.monotonic() - started)
        done = len(rows)
        payload = {
            "state": state,
            "phase": phase,
            "completed_runs": done,
            "planned_main_runs": planned,
            "remaining_runs": max(0, planned - done),
            "progress_percent": round(100.0 * done / planned, 2) if planned else 100.0,
            "elapsed_seconds": round(elapsed, 1),
            "estimated_remaining_seconds": round(elapsed / done * (planned - done), 1) if done else None,
            "current_message": message,
            "source_total_rows": len(combined),
            "source_failure_rows": planned,
            "source_summaries": [str(path) for path in args.source_summary],
            "source_summary_sha256": {str(path): sha256(path) for path in args.source_summary},
            "failed_runs_manifest": str(manifest_path),
            "executable": str(args.executable),
            "executable_sha256": sha256(args.executable),
            "seed": args.seed,
            "time_limit_seconds": args.time_limit,
            "updated_at": now(),
            "runner_pid": os.getpid(),
        }
        temporary = args.output / "status.json.tmp"
        temporary.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        temporary.replace(args.output / "status.json")

    metadata = {
        "design": "one independent retry for every final combined non-timeout failure",
        "selection": "final_success != true and timed_out != true",
        "source_total_rows": len(combined),
        "planned_retry_count": planned,
        "retry_attempts_per_failed_run": 1,
        "mode_names": list(MODES),
        "resume_key": ["scenario_block", "mode", "map", "instance", "retry_attempt"],
        "source_summaries": [str(path) for path in args.source_summary],
        "source_summary_sha256": {str(path): sha256(path) for path in args.source_summary},
        "executable": str(args.executable),
        "executable_sha256": sha256(args.executable),
        "time_limit_seconds": args.time_limit,
        "seed": args.seed,
        "started_at": now(),
    }
    (args.output / "run-metadata.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")

    try:
        if planned == 0:
            write_csv(summary_path, rows)
            write_status("complete", "complete", "No non-timeout failures required retry.")
            return
        write_status("running", "retry", f"Starting {planned} independent failure retries.")
        for failed in manifest_rows:
            key = (failed["scenario_block"], failed["mode"], failed["map"], failed["instance"], "1")
            if key in completed:
                continue
            mode = MODES[failed["mode"]]
            instance = args.dataset_root / failed["map"] / failed["scenario_type"] / failed["instance"]
            if not instance.exists():
                raise FileNotFoundError(instance)
            run_dir = args.output / "retry" / f"scenario-{failed['scenario_block']}" / failed["mode"] / failed["map"] / failed["scenario_type"]
            run_dir.mkdir(parents=True, exist_ok=True)
            run_stem = f"{instance.stem}-retry01"
            solution = run_dir / f"{run_stem}-solution.yaml"
            diagnostics = run_dir / f"{run_stem}-diagnostics.yaml"
            stdout_path = run_dir / f"{run_stem}-stdout.log"
            stderr_path = run_dir / f"{run_stem}-stderr.log"
            message = f"Retry {failed['mode']}, {failed['map']}, {failed['instance']}"
            write_status("running", "retry", message)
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
                "repetition": failed["repetition"],
                "seed": str(args.seed),
                "agents": failed["agents"],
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
                "map": failed["map"],
                "scenario_type": failed["scenario_type"],
                "mode": failed["mode"],
                "scenario_block": failed["scenario_block"],
                "retry_attempt": "1",
                "original_source": failed["original_source"],
                "original_exit_code": failed["original_exit_code"],
                "original_wall_seconds": failed["original_wall_seconds"],
                "original_out_of_memory": failed["original_out_of_memory"],
                "original_diagnostics_file": failed["original_diagnostics_file"],
            }
            for diag_key, diag_value in diag.items():
                row.setdefault(diag_key, diag_value)
            rows.append(row)
            completed.add(key)
            write_csv(summary_path, rows)
            write_status("running", "retry", f"Completed {message}")
        if len(rows) != planned:
            raise RuntimeError(f"retry expected {planned} rows, got {len(rows)}")
        write_status("complete", "complete", f"All {planned} failure retries completed.")
        print(f"All {planned} failure retries completed.", flush=True)
    except Exception as exc:
        write_status("failed", "failed", str(exc))
        raise


if __name__ == "__main__":
    main()
