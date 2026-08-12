#!/usr/bin/env python3
"""Run reproducible GACBS/CBS comparisons on a Linux CUDA host.

The runner consumes a CSV manifest used by the local experiments.
Each completed case is immediately recorded, so rerunning with --resume skips
only cases already present in the per-mode summary.
"""

from __future__ import annotations

import argparse
import csv
import re
import subprocess
import time
from pathlib import Path


FIELDS = [
    "map", "scenario_type", "agents", "instance", "algorithm",
    "time_limit_seconds", "status", "final_success", "timed_out",
    "final_cost", "solver_runtime_seconds", "wall_seconds", "exit_code",
    "solution_file", "diagnostics_file", "stdout_file", "stderr_file",
]


def diag_value(text: str, key: str) -> str:
    match = re.search(rf"(?m)^\s*{re.escape(key)}:\s*([^\s#]+)", text)
    return match.group(1).strip('"') if match else ""


def solution_cost(text: str) -> str:
    match = re.search(r"(?m)^\s*cost:\s*([0-9]+(?:\.[0-9]+)?)\s*$", text)
    return match.group(1) if match else ""


def save_rows(path: Path, rows: list[dict[str, str]]) -> None:
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)


def run_mode(args: argparse.Namespace, cases: list[dict[str, str]], mode: str) -> None:
    mode_dir = args.output / mode
    mode_dir.mkdir(parents=True, exist_ok=True)
    summary = mode_dir / "summary.csv"
    rows: list[dict[str, str]] = []
    if args.resume and summary.exists():
        with summary.open(newline="", encoding="utf-8") as handle:
            rows = list(csv.DictReader(handle))
    completed = {(r["map"], r["scenario_type"], r["agents"], r["instance"])
                 for r in rows}

    for index, case in enumerate(cases, start=1):
        key = (case["map"], case["scenario_type"], case["agents"], case["instance"])
        if key in completed:
            continue
        instance_path = Path(case["instance"])
        input_file = (
            args.dataset / instance_path
            if len(instance_path.parts) > 1
            else args.dataset / case["map"] / case["scenario_type"] / instance_path
        )
        case_dir = mode_dir / case["map"] / case["scenario_type"] / case["agents"]
        case_dir.mkdir(parents=True, exist_ok=True)
        stem = Path(case["instance"]).stem
        solution = case_dir / f"{stem}-solution.yaml"
        diagnostics = case_dir / f"{stem}-diagnostics.yaml"
        stdout = case_dir / f"{stem}-stdout.log"
        stderr = case_dir / f"{stem}-stderr.log"
        command = [
            str(args.executable), "--input", str(input_file), "--output", str(solution),
            "--algorithm", mode,
        ]
        cpu_modes = {"cbs", "cpu_cbs", "simple_cbs"}
        if mode not in cpu_modes:
            command.extend([
                "--gacbs-seed", str(args.seed),
                "--gacbs-time-limit", str(args.time_limit),
                "--gacbs-corridor-top-k", str(args.corridor_top_k),
                "--gacbs-diagnostics", str(diagnostics),
            ])
        print(f"[{mode}] {index}/{len(cases)}: {input_file.relative_to(args.root)}", flush=True)
        started = time.monotonic()
        external_timeout = False
        try:
            process_timeout = (
                args.time_limit
                if mode in cpu_modes
                else args.time_limit + args.grace_seconds
            )
            result = subprocess.run(command, cwd=args.root, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    timeout=process_timeout)
            exit_code = result.returncode
            out_text, err_text = result.stdout, result.stderr
        except subprocess.TimeoutExpired as exc:
            external_timeout, exit_code = True, -9
            out_text = (exc.stdout or "") if isinstance(exc.stdout, str) else ""
            err_text = (exc.stderr or "") if isinstance(exc.stderr, str) else ""
        wall_seconds = time.monotonic() - started
        stdout.write_text(out_text, encoding="utf-8")
        stderr.write_text(err_text, encoding="utf-8")
        diag_text = diagnostics.read_text(encoding="utf-8") if diagnostics.exists() else ""
        solution_text = solution.read_text(encoding="utf-8") if solution.exists() else ""
        gpu_success = diag_value(diag_text, "final_success").lower() == "true"
        cpu_cost = solution_cost(solution_text) if mode in cpu_modes else ""
        final_success = gpu_success or (
            mode in cpu_modes
            and not external_timeout
            and exit_code == 0
            and bool(cpu_cost)
        )
        timed_out = external_timeout or diag_value(diag_text, "timed_out").lower() == "true"
        status = "Optimal" if final_success else ("Timeout" if timed_out else "Failed")
        rows.append({
            "map": case["map"], "scenario_type": case["scenario_type"],
            "agents": case["agents"], "instance": case["instance"], "algorithm": mode,
            "time_limit_seconds": str(args.time_limit), "status": status,
            "final_success": str(final_success).lower(), "timed_out": str(timed_out).lower(),
            "final_cost": diag_value(diag_text, "final_cost") or cpu_cost,
            "solver_runtime_seconds": diag_value(diag_text, "end_to_end"),
            "wall_seconds": f"{wall_seconds:.6f}", "exit_code": str(exit_code),
            "solution_file": str(solution), "diagnostics_file": str(diagnostics),
            "stdout_file": str(stdout), "stderr_file": str(stderr),
        })
        save_rows(summary, rows)

    successes = [r for r in rows if r["final_success"] == "true"]
    timeouts = [r for r in rows if r["timed_out"] == "true"]
    par2 = sum(float(r["wall_seconds"]) if r["final_success"] == "true"
               else 2.0 * args.time_limit for r in rows) / len(rows)
    mean_success = (sum(float(r["wall_seconds"]) for r in successes) / len(successes)
                    if successes else 0.0)
    with (mode_dir / "overall.csv").open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=["algorithm", "cases", "successes", "timeouts",
                                                     "success_rate", "timeout_rate", "par2_seconds",
                                                     "mean_success_wall_seconds"])
        writer.writeheader()
        writer.writerow({"algorithm": mode, "cases": len(rows), "successes": len(successes),
                         "timeouts": len(timeouts), "success_rate": len(successes) / len(rows),
                         "timeout_rate": len(timeouts) / len(rows), "par2_seconds": par2,
                         "mean_success_wall_seconds": mean_success})


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument(
        "--dataset",
        type=Path,
        help="input YAML root; defaults to <root>/dataset_sample/movingai/cases",
    )
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--executable", type=Path, required=True)
    parser.add_argument("--time-limit", type=int, default=60)
    parser.add_argument("--grace-seconds", type=int, default=15)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--corridor-top-k", type=int, default=4)
    parser.add_argument("--expected-cases", type=int)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--modes", nargs="+", default=["gacbs", "gacbs_pc", "gacbs_pc_corridor_verified"])
    args = parser.parse_args()
    args.root = args.root.resolve()
    args.dataset = (
        args.dataset.resolve()
        if args.dataset is not None
        else args.root / "dataset_sample" / "movingai" / "cases"
    )
    args.output = args.output.resolve()
    with args.manifest.open(newline="", encoding="utf-8-sig") as handle:
        cases = list(csv.DictReader(handle))
    if args.expected_cases is not None and len(cases) != args.expected_cases:
        raise RuntimeError(f"Expected {args.expected_cases} cases, got {len(cases)}")
    for mode in args.modes:
        run_mode(args, cases, mode)
    print(f"Comparison complete: {len(cases)} cases, modes={','.join(args.modes)}", flush=True)


if __name__ == "__main__":
    main()
