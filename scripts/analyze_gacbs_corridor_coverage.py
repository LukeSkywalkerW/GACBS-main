#!/usr/bin/env python3
"""Quantify static corridor structure and observed corridor-reasoning exposure.

The static metrics use the 4-neighbour graph of each MovingAI map.  A straight
degree-2 cell has exactly two opposite traversable neighbours.  Contiguous
horizontal or vertical runs of at least two such cells are counted as narrow
corridor runs.  Dynamic metrics are summed from an existing diagnostics tree.
"""

from __future__ import annotations

import argparse
import csv
import re
from collections import defaultdict
from pathlib import Path


MAPS = (
    "maze-32-32-2",
    "Paris_1_256",
    "w_woundedcoast",
)
BLOCKED = {"@", "O", "T", "W"}
DIRECTIONS = ((-1, 0), (1, 0), (0, -1), (0, 1))
DIAGNOSTIC_KEYS = (
    "corridor_reasoning_attempts",
    "corridor_reasoning_geometric_candidates",
    "corridor_reasoning_safe_interval_candidates",
    "corridor_reasoning_accepted",
    "corridor_conflicts",
    "corridor_constraints_materialized",
)


def read_map(path: Path) -> list[str]:
    lines = path.read_text(encoding="utf-8").splitlines()
    marker = lines.index("map")
    grid = lines[marker + 1 :]
    if not grid or len({len(row) for row in grid}) != 1:
        raise ValueError(f"Invalid MovingAI map grid: {path}")
    return grid


def is_open(grid: list[str], row: int, col: int) -> bool:
    return (
        0 <= row < len(grid)
        and 0 <= col < len(grid[0])
        and grid[row][col] not in BLOCKED
    )


def static_metrics(map_name: str, grid: list[str]) -> dict[str, object]:
    cells: set[tuple[int, int]] = set()
    straight_h: set[tuple[int, int]] = set()
    straight_v: set[tuple[int, int]] = set()
    degree_counts: defaultdict[int, int] = defaultdict(int)

    for row in range(len(grid)):
        for col in range(len(grid[0])):
            if not is_open(grid, row, col):
                continue
            cells.add((row, col))
            neighbours = [
                (row + dr, col + dc)
                for dr, dc in DIRECTIONS
                if is_open(grid, row + dr, col + dc)
            ]
            degree_counts[len(neighbours)] += 1
            if len(neighbours) == 2:
                delta = {
                    (nrow - row, ncol - col) for nrow, ncol in neighbours
                }
                if delta == {(0, -1), (0, 1)}:
                    straight_h.add((row, col))
                elif delta == {(-1, 0), (1, 0)}:
                    straight_v.add((row, col))

    runs: list[int] = []
    run_cells: set[tuple[int, int]] = set()
    for row in range(len(grid)):
        col = 0
        while col < len(grid[0]):
            start = col
            while col < len(grid[0]) and (row, col) in straight_h:
                col += 1
            length = col - start
            if length >= 2:
                runs.append(length)
                run_cells.update((row, c) for c in range(start, col))
            if length == 0:
                col += 1
    for col in range(len(grid[0])):
        row = 0
        while row < len(grid):
            start = row
            while row < len(grid) and (row, col) in straight_v:
                row += 1
            length = row - start
            if length >= 2:
                runs.append(length)
                run_cells.update((r, col) for r in range(start, row))
            if length == 0:
                row += 1

    straight = straight_h | straight_v
    traversable = len(cells)
    return {
        "map": map_name,
        "height": len(grid),
        "width": len(grid[0]),
        "traversable_cells": traversable,
        "degree_1_cells": degree_counts[1],
        "degree_2_cells": degree_counts[2],
        "straight_degree_2_cells": len(straight),
        "straight_degree_2_fraction": round(len(straight) / traversable, 6),
        "corridor_run_count_len_ge_2": len(runs),
        "corridor_run_cells": len(run_cells),
        "corridor_run_cell_fraction": round(len(run_cells) / traversable, 6),
        "corridor_run_mean_length": round(sum(runs) / len(runs), 6)
        if runs
        else 0.0,
        "corridor_run_max_length": max(runs, default=0),
    }


def read_scalar(text: str, key: str) -> int:
    match = re.search(rf"(?m)^\s*{re.escape(key)}:\s*(-?\d+)\s*$", text)
    return int(match.group(1)) if match else 0


def dynamic_metrics(root: Path) -> list[dict[str, object]]:
    totals: dict[str, defaultdict[str, int]] = {
        map_name: defaultdict(int) for map_name in MAPS
    }
    for path in root.rglob("*-diagnostics.yaml"):
        relative = path.relative_to(root)
        if not relative.parts or relative.parts[0] not in totals:
            continue
        map_name = relative.parts[0]
        text = path.read_text(encoding="utf-8", errors="replace")
        totals[map_name]["runs"] += 1
        values = {key: read_scalar(text, key) for key in DIAGNOSTIC_KEYS}
        for key, value in values.items():
            totals[map_name][key] += value
        if values["corridor_reasoning_attempts"] > 0:
            totals[map_name]["runs_with_attempts"] += 1
        if values["corridor_reasoning_accepted"] > 0:
            totals[map_name]["runs_with_acceptance"] += 1

    rows: list[dict[str, object]] = []
    for map_name in MAPS:
        row: dict[str, object] = {"map": map_name, **totals[map_name]}
        runs = int(row.get("runs", 0))
        row["run_attempt_exposure_fraction"] = round(
            int(row.get("runs_with_attempts", 0)) / runs, 6
        ) if runs else 0.0
        row["run_acceptance_exposure_fraction"] = round(
            int(row.get("runs_with_acceptance", 0)) / runs, 6
        ) if runs else 0.0
        attempts = int(row.get("corridor_reasoning_attempts", 0))
        accepted = int(row.get("corridor_reasoning_accepted", 0))
        row["accepted_per_attempt"] = round(accepted / attempts, 6) if attempts else 0.0
        rows.append(row)
    return rows


def write_csv(path: Path, rows: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fieldnames: list[str] = []
    for row in rows:
        for key in row:
            if key not in fieldnames:
                fieldnames.append(key)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--map-root", default="dataset_sample/movingai/raw", type=Path
    )
    parser.add_argument(
        "--diagnostics-root",
        default=(
            "results/gacbs-paper-protocol-random25-675-local4060-60s-seed1/"
            "gacbs_pc_corridor_verified"
        ),
        type=Path,
    )
    parser.add_argument(
        "--output-root",
        default="results/gacbs-paper675-corridor-coverage-audit",
        type=Path,
    )
    args = parser.parse_args()

    static_rows = [
        static_metrics(map_name, read_map(args.map_root / f"{map_name}.map"))
        for map_name in MAPS
    ]
    dynamic_rows = dynamic_metrics(args.diagnostics_root)
    write_csv(args.output_root / "static-corridor-map-metrics.csv", static_rows)
    write_csv(args.output_root / "observed-corridor-exposure.csv", dynamic_rows)
    for row in static_rows:
        print(row)
    for row in dynamic_rows:
        print(row)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
