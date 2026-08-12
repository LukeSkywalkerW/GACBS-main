#!/usr/bin/env python3
"""Validate and summarize a paper CPUCBS manifest run."""

from __future__ import annotations

import argparse
import csv
import statistics
from collections import defaultdict
from pathlib import Path

from validate_mapf_solution import validate


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def write_rows(
    path: Path, rows: list[dict[str, object]], fieldnames: list[str]
) -> None:
    with path.open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def floats(values) -> list[float]:
    result = []
    for value in values:
        if value is None or str(value).strip() == "":
            continue
        result.append(float(value))
    return result


def mean_or_blank(values) -> str:
    numbers = floats(values)
    return f"{statistics.fmean(numbers):.6f}" if numbers else ""


def median_or_blank(values) -> str:
    numbers = floats(values)
    return f"{statistics.median(numbers):.6f}" if numbers else ""


def summarize(
    rows: list[dict[str, str]], time_limit: float
) -> dict[str, object]:
    successes = [row for row in rows if row["final_success"] == "true"]
    timeouts = [row for row in rows if row["timed_out"] == "true"]
    par2 = [
        float(row["wall_seconds"])
        if row["final_success"] == "true"
        else 2.0 * time_limit
        for row in rows
    ]
    costs = [int(row["final_cost"]) for row in successes]
    return {
        "cases": len(rows),
        "successes": len(successes),
        "timeouts": len(timeouts),
        "other_failures": len(rows) - len(successes) - len(timeouts),
        "success_rate": f"{len(successes) / max(1, len(rows)):.6f}",
        "total_success_cost": sum(costs) if costs else "",
        "mean_success_cost": (
            f"{statistics.fmean(costs):.6f}" if costs else ""
        ),
        "mean_success_solver_runtime_seconds": mean_or_blank(
            row["solver_runtime_seconds"] for row in successes
        ),
        "median_success_solver_runtime_seconds": median_or_blank(
            row["solver_runtime_seconds"] for row in successes
        ),
        "mean_success_wall_seconds": mean_or_blank(
            row["wall_seconds"] for row in successes
        ),
        "par2_seconds": mean_or_blank(par2),
        "total_batch_wall_seconds": (
            f"{sum(float(row['wall_seconds']) for row in rows):.6f}"
        ),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("result_directory", type=Path)
    parser.add_argument(
        "--dataset-root",
        type=Path,
        default=Path("dataset_sample/movingai/paper_cases_random25"),
    )
    args = parser.parse_args()

    result_directory = args.result_directory.resolve()
    dataset_root = args.dataset_root.resolve()
    summary_path = result_directory / "summary.csv"
    rows = read_rows(summary_path)
    if len(rows) != 50:
        raise ValueError(f"Expected 50 completed cases, found {len(rows)}")

    validation_rows: list[dict[str, object]] = []
    for row in rows:
        timed_out = row["timed_out"].lower() == "true"
        solution_path = Path(row["solution_file"])
        case_path = dataset_root / row["instance"]
        passed = False
        declared_cost: int | str = ""
        computed_cost: int | str = ""
        errors: list[str] = []

        if not timed_out and solution_path.is_file():
            try:
                declared_cost, computed_cost, errors = validate(
                    case_path, solution_path
                )
                passed = not errors
            except Exception as error:  # Report malformed output as invalid.
                errors = [f"{type(error).__name__}: {error}"]

        if timed_out:
            row["status"] = "Timeout"
            row["final_success"] = "false"
        elif passed:
            row["status"] = "Optimal"
            row["final_success"] = "true"
            row["final_cost"] = str(declared_cost)
        elif solution_path.is_file():
            row["status"] = "InvalidSolution"
            row["final_success"] = "false"
        else:
            row["status"] = "ProcessFailed"
            row["final_success"] = "false"

        validation_rows.append(
            {
                "case_number": row["case_number"],
                "instance": row["instance"],
                "timed_out": row["timed_out"],
                "solution_present": str(solution_path.is_file()).lower(),
                "validation_passed": str(passed).lower(),
                "declared_cost": declared_cost,
                "computed_cost": computed_cost,
                "errors": " | ".join(errors),
            }
        )

    rows.sort(key=lambda row: int(row["case_number"]))
    write_rows(summary_path, rows, list(rows[0]))
    write_rows(
        result_directory / "validation.csv",
        validation_rows,
        list(validation_rows[0]),
    )

    time_limit = float(rows[0]["time_limit_seconds"])
    overall = {
        "algorithm": "paper_cpucbs",
        "manifest_cases": 675,
        "selected_cases": 50,
        **summarize(rows, time_limit),
    }
    write_rows(
        result_directory / "overall.csv", [overall], list(overall)
    )

    grouped: dict[int, list[dict[str, str]]] = defaultdict(list)
    for row in rows:
        grouped[int(row["agents"])].append(row)
    by_agents = []
    for agent_count in sorted(grouped):
        by_agents.append(
            {
                "agents": agent_count,
                **summarize(grouped[agent_count], time_limit),
            }
        )
    write_rows(
        result_directory / "by_agents.csv",
        by_agents,
        list(by_agents[0]),
    )

    validation_passes = sum(
        row["validation_passed"] == "true" for row in validation_rows
    )
    print(
        f"finalized {len(rows)} cases: "
        f"{overall['successes']} successes, "
        f"{overall['timeouts']} timeouts, "
        f"{overall['other_failures']} other failures, "
        f"{validation_passes} validated solutions"
    )


if __name__ == "__main__":
    main()
