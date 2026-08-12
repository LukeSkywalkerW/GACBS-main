#!/usr/bin/env python3
"""Convert Moving AI MAPF map/scenario files into this project's YAML inputs.

The converter deliberately supports only uniform-cost, four-neighbour terrain:
``.`` and ``G`` are passable, while ``@``, ``O`` and ``T`` are obstacles.
It refuses maps that contain ``S`` or ``W`` because their directed terrain
semantics cannot be represented faithfully by the current GACBS environment.
"""

from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Sequence


DEFAULT_MAPS = (
    "maze-32-32-2",
    "random-32-32-20",
    "room-64-64-16",
    "warehouse-10-20-10-2-1",
    "den312d",
)
PASSABLE = {".", "G"}
BLOCKED = {"@", "O", "T"}
UNSUPPORTED = {"S", "W"}


@dataclass(frozen=True)
class MapData:
    name: str
    width: int
    height: int
    obstacles: tuple[tuple[int, int], ...]


@dataclass(frozen=True)
class ScenarioTask:
    map_name: str
    width: int
    height: int
    start: tuple[int, int]
    goal: tuple[int, int]


def parse_map(path: Path) -> MapData:
    lines = path.read_text(encoding="utf-8").splitlines()
    if len(lines) < 5 or lines[0].strip() != "type octile" or lines[3].strip() != "map":
        raise ValueError(f"{path}: expected a Moving AI octile map header")
    try:
        height = int(lines[1].split(maxsplit=1)[1])
        width = int(lines[2].split(maxsplit=1)[1])
    except (IndexError, ValueError) as exc:
        raise ValueError(f"{path}: invalid width or height header") from exc

    grid = lines[4:]
    if len(grid) != height:
        raise ValueError(f"{path}: expected {height} grid rows, found {len(grid)}")

    obstacles: list[tuple[int, int]] = []
    for y, row in enumerate(grid):
        if len(row) != width:
            raise ValueError(f"{path}: row {y} has width {len(row)}, expected {width}")
        for x, terrain in enumerate(row):
            if terrain in PASSABLE:
                continue
            if terrain in BLOCKED:
                obstacles.append((x, y))
                continue
            if terrain in UNSUPPORTED:
                raise ValueError(
                    f"{path}: terrain {terrain!r} at ({x}, {y}) has directed Moving AI "
                    "semantics that this uniform-cost grid environment cannot preserve"
                )
            raise ValueError(f"{path}: unknown terrain {terrain!r} at ({x}, {y})")
    return MapData(path.stem, width, height, tuple(obstacles))


def parse_scenario(path: Path) -> list[ScenarioTask]:
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or not lines[0].strip().startswith("version"):
        raise ValueError(f"{path}: expected a Moving AI scenario version header")

    tasks: list[ScenarioTask] = []
    for line_number, line in enumerate(lines[1:], start=2):
        if not line.strip():
            continue
        fields = line.split()
        if len(fields) != 9:
            raise ValueError(f"{path}:{line_number}: expected 9 scenario fields")
        try:
            tasks.append(
                ScenarioTask(
                    map_name=Path(fields[1]).name,
                    width=int(fields[2]),
                    height=int(fields[3]),
                    start=(int(fields[4]), int(fields[5])),
                    goal=(int(fields[6]), int(fields[7])),
                )
            )
        except ValueError as exc:
            raise ValueError(f"{path}:{line_number}: invalid integer coordinate") from exc
    if not tasks:
        raise ValueError(f"{path}: no tasks found")
    return tasks


def validate_tasks(
    map_data: MapData, tasks: Sequence[ScenarioTask], scenario_path: Path
) -> None:
    obstacle_set = set(map_data.obstacles)
    starts: set[tuple[int, int]] = set()
    goals: set[tuple[int, int]] = set()
    for index, task in enumerate(tasks):
        if (
            task.map_name != f"{map_data.name}.map"
            or task.width != map_data.width
            or task.height != map_data.height
        ):
            raise ValueError(
                f"{scenario_path}: task {index} does not match {map_data.name} "
                "and its dimensions"
            )
        for kind, point in (("start", task.start), ("goal", task.goal)):
            x, y = point
            if not (0 <= x < map_data.width and 0 <= y < map_data.height):
                raise ValueError(f"{scenario_path}: task {index} {kind} {point} is out of bounds")
            if point in obstacle_set:
                raise ValueError(f"{scenario_path}: task {index} {kind} {point} is blocked")
        if task.start in starts:
            raise ValueError(f"{scenario_path}: task {index} repeats a start location")
        if task.goal in goals:
            raise ValueError(f"{scenario_path}: task {index} repeats a goal location")
        starts.add(task.start)
        goals.add(task.goal)


def yaml_lines(
    map_data: MapData,
    tasks: Sequence[ScenarioTask],
    scenario_type: str,
    scenario_id: int,
    raw_root: Path,
    scenario_path: Path,
) -> Iterable[str]:
    source_path = scenario_path.relative_to(raw_root).as_posix()
    yield "benchmark:"
    yield "  source: Moving AI MAPF benchmark"
    yield f"  map: {map_data.name}"
    yield f"  scenario_type: {scenario_type}"
    yield f"  scenario_id: {scenario_id}"
    yield f"  scenario_file: {source_path}"
    yield f"  agent_count: {len(tasks)}"
    yield "map:"
    yield f"  dimensions: [{map_data.width}, {map_data.height}]"
    yield "  obstacles:"
    for x, y in map_data.obstacles:
        yield f"    - [{x}, {y}]"
    yield "agents:"
    for agent_id, task in enumerate(tasks):
        sx, sy = task.start
        gx, gy = task.goal
        yield f"  - name: agent{agent_id}"
        yield f"    start: [{sx}, {sy}]"
        yield f"    goal: [{gx}, {gy}]"


def convert(
    raw_root: Path,
    output_root: Path,
    maps: Sequence[str],
    scenario_types: Sequence[str],
    agent_counts: Sequence[int],
    instances: int,
) -> list[dict[str, object]]:
    if instances <= 0:
        raise ValueError("--instances must be positive")
    if any(count <= 0 for count in agent_counts):
        raise ValueError("--agent-counts must contain positive values")
    if len(set(agent_counts)) != len(agent_counts):
        raise ValueError("--agent-counts must not contain duplicates")

    manifest: list[dict[str, object]] = []
    for map_name in maps:
        map_data = parse_map(raw_root / f"{map_name}.map")
        for scenario_type in scenario_types:
            if scenario_type not in {"even", "random"}:
                raise ValueError(f"unsupported scenario type: {scenario_type}")
            for scenario_id in range(1, instances + 1):
                scenario_path = raw_root / f"scen-{scenario_type}" / (
                    f"{map_name}-{scenario_type}-{scenario_id}.scen"
                )
                tasks = parse_scenario(scenario_path)
                for agent_count in agent_counts:
                    if len(tasks) < agent_count:
                        raise ValueError(
                            f"{scenario_path}: only {len(tasks)} tasks, cannot create "
                            f"a {agent_count}-agent instance"
                        )
                    selected = tasks[:agent_count]
                    validate_tasks(map_data, selected, scenario_path)
                    destination = (
                        output_root
                        / map_name
                        / scenario_type
                        / f"{agent_count}-{scenario_id:02d}.yaml"
                    )
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    destination.write_text(
                        "\n".join(
                            yaml_lines(
                                map_data,
                                selected,
                                scenario_type,
                                scenario_id,
                                raw_root,
                                scenario_path,
                            )
                        )
                        + "\n",
                        encoding="utf-8",
                    )
                    manifest.append(
                        {
                            "map": map_name,
                            "scenario_type": scenario_type,
                            "scenario_id": scenario_id,
                            "agents": agent_count,
                            "instance": destination.relative_to(output_root).as_posix(),
                            "source_scenario": scenario_path.relative_to(raw_root).as_posix(),
                        }
                    )
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--raw-root",
        type=Path,
        default=Path("dataset_sample/movingai/raw"),
        help="directory containing downloaded Moving AI .map and scen-* directories",
    )
    parser.add_argument(
        "--output-root",
        type=Path,
        default=Path("dataset_sample/movingai/cases"),
        help="directory where project YAML inputs are written",
    )
    parser.add_argument("--maps", nargs="+", default=DEFAULT_MAPS)
    parser.add_argument("--scenario-types", nargs="+", default=("even", "random"))
    parser.add_argument(
        "--agent-counts",
        nargs="+",
        type=int,
        default=(4, 8, 12, 16, 20),
        help="agent scales to create from each official scenario",
    )
    parser.add_argument(
        "--instances",
        type=int,
        default=25,
        help="number of official scenarios per map and type (1 through 25)",
    )
    parser.add_argument(
        "--merge-manifest",
        action="store_true",
        help="merge generated rows into an existing manifest instead of replacing it",
    )
    args = parser.parse_args()

    manifest = convert(
        args.raw_root,
        args.output_root,
        args.maps,
        args.scenario_types,
        args.agent_counts,
        args.instances,
    )
    args.output_root.mkdir(parents=True, exist_ok=True)
    manifest_path = args.output_root / "manifest.csv"
    if args.merge_manifest and manifest_path.exists():
        with manifest_path.open(newline="", encoding="utf-8") as handle:
            existing = list(csv.DictReader(handle))
        by_instance = {str(row["instance"]): row for row in existing}
        for row in manifest:
            by_instance[str(row["instance"])] = row
        manifest = sorted(
            by_instance.values(),
            key=lambda row: (
                str(row["map"]),
                str(row["scenario_type"]),
                int(row["agents"]),
                int(row["scenario_id"]),
            ),
        )
    with manifest_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(manifest[0]))
        writer.writeheader()
        writer.writerows(manifest)
    print(f"wrote {len(manifest)} instances and {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
