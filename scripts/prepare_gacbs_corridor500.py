#!/usr/bin/env python3
"""Prepare the 500 corridor-heavy MovingAI instances for the extension study."""

from __future__ import annotations

import csv
import sys
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
if str(REPOSITORY_ROOT) not in sys.path:
    sys.path.insert(0, str(REPOSITORY_ROOT))

from tools.convert_movingai_mapf import convert


RAW_ROOT = Path("dataset_sample/movingai/corridor_reasoning_paper")
OUTPUT_ROOT = Path("dataset_sample/movingai/corridor500_random25")
SPECS = {
    "random-32-32-20": (30, 40, 50, 60, 70),
    "warehouse-10-20-10-2-1": (50, 70, 90, 110, 130),
    "room-64-64-8": (15, 20, 25, 30, 35),
    "maze-128-128-1": (6, 9, 12, 15, 18),
}
INSTANCES = 25


def main() -> int:
    rows: list[dict[str, object]] = []
    for map_name, agent_counts in SPECS.items():
        rows.extend(
            convert(
                raw_root=RAW_ROOT,
                output_root=OUTPUT_ROOT,
                maps=(map_name,),
                scenario_types=("random",),
                agent_counts=agent_counts,
                instances=INSTANCES,
            )
        )

    expected = len(SPECS) * 5 * INSTANCES
    if len(rows) != expected:
        raise RuntimeError(f"Expected {expected} cases, generated {len(rows)}")

    keys = {
        (str(row["map"]), int(row["agents"]), int(row["scenario_id"]))
        for row in rows
    }
    if len(keys) != expected:
        raise RuntimeError("Manifest contains duplicate map/agents/scenario keys")

    OUTPUT_ROOT.mkdir(parents=True, exist_ok=True)
    manifest_path = OUTPUT_ROOT / "manifest.csv"
    with manifest_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    print(f"prepared {len(rows)} cases in {OUTPUT_ROOT}")
    print(f"manifest: {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
