#!/usr/bin/env python3
"""Prepare the MovingAI instances used by the GACBS paper protocol.

The official paper uses 25 random scenarios for every map/agent-count pair.
Its Figure 3 includes 40 agents for Paris_1_256, while some derived protocol
tables stop at 37.  The default follows the paper figure; pass
``--paris-max-37`` to reproduce the shorter 650-case table.
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
if str(REPOSITORY_ROOT) not in sys.path:
    sys.path.insert(0, str(REPOSITORY_ROOT))

from tools.convert_movingai_mapf import convert


BASE_SPECS = {
    "maze-32-32-2": (1, 4, 7, 10, 13, 16),
    "Paris_1_256": (1, 4, 7, 10, 13, 16, 19, 22, 25, 28, 31, 34, 37, 40),
    "w_woundedcoast": (1, 4, 7, 10, 13, 16, 19),
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--raw-root",
        type=Path,
        default=Path("dataset_sample/movingai/raw"),
    )
    parser.add_argument(
        "--output-root",
        type=Path,
        default=Path("dataset_sample/movingai/paper_cases_random25"),
    )
    parser.add_argument("--instances", type=int, default=25)
    parser.add_argument(
        "--paris-max-37",
        action="store_true",
        help="omit the 40-agent Paris level to reproduce the 650-case table",
    )
    args = parser.parse_args()

    specs = dict(BASE_SPECS)
    if args.paris_max_37:
        specs["Paris_1_256"] = specs["Paris_1_256"][:-1]

    rows: list[dict[str, object]] = []
    for map_name, agent_counts in specs.items():
        rows.extend(
            convert(
                raw_root=args.raw_root,
                output_root=args.output_root,
                maps=(map_name,),
                scenario_types=("random",),
                agent_counts=agent_counts,
                instances=args.instances,
            )
        )

    expected = sum(len(agent_counts) for agent_counts in specs.values()) * args.instances
    if len(rows) != expected:
        raise RuntimeError(f"Expected {expected} cases, generated {len(rows)}")

    args.output_root.mkdir(parents=True, exist_ok=True)
    manifest_path = args.output_root / "manifest.csv"
    with manifest_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    print(f"prepared {len(rows)} cases in {args.output_root}")
    print(f"manifest: {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
