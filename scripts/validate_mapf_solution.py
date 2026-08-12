#!/usr/bin/env python3
"""Validate GACBS YAML schedules without third-party YAML dependencies."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


PAIR = re.compile(r"\[\s*(-?\d+)\s*,\s*(-?\d+)\s*\]")
STEP = re.compile(r"- x:\s*(-?\d+)")
Y_VALUE = re.compile(r"y:\s*(-?\d+)")
T_VALUE = re.compile(r"t:\s*(-?\d+)")


def parse_case(path: Path):
    dimensions = None
    obstacles = set()
    agents = {}
    section = None
    current_agent = None
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line == "obstacles:":
            section = "obstacles"
            continue
        if line == "agents:":
            section = "agents"
            continue
        if line.startswith("dimensions:"):
            match = PAIR.search(line)
            if match:
                dimensions = tuple(map(int, match.groups()))
            continue
        if section == "obstacles" and line.startswith("- ["):
            match = PAIR.search(line)
            if match:
                obstacles.add(tuple(map(int, match.groups())))
            continue
        if section == "agents" and line.startswith("- name:"):
            current_agent = line.split(":", 1)[1].strip()
            agents[current_agent] = {}
            continue
        if section == "agents" and current_agent and line.startswith(
            ("start:", "goal:")
        ):
            key = line.split(":", 1)[0]
            match = PAIR.search(line)
            if match:
                agents[current_agent][key] = tuple(map(int, match.groups()))
    if dimensions is None or not agents:
        raise ValueError(f"Cannot parse case: {path}")
    return dimensions, obstacles, agents


def parse_solution(path: Path):
    declared_cost = None
    schedule = {}
    current_agent = None
    pending_x = None
    pending_y = None
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line.startswith("cost:") and declared_cost is None:
            declared_cost = int(line.split(":", 1)[1])
            continue
        if line.endswith(":") and line[:-1].startswith("agent"):
            current_agent = line[:-1]
            schedule[current_agent] = []
            continue
        if current_agent is None:
            continue
        match = STEP.fullmatch(line)
        if match:
            pending_x = int(match.group(1))
            pending_y = None
            continue
        match = Y_VALUE.fullmatch(line)
        if match and pending_x is not None:
            pending_y = int(match.group(1))
            continue
        match = T_VALUE.fullmatch(line)
        if match and pending_x is not None and pending_y is not None:
            schedule[current_agent].append(
                (pending_x, pending_y, int(match.group(1)))
            )
            pending_x = None
            pending_y = None
    if declared_cost is None or not schedule:
        raise ValueError(f"Cannot parse solution: {path}")
    return declared_cost, schedule


def validate(case_path: Path, solution_path: Path):
    dimensions, obstacles, agents = parse_case(case_path)
    declared_cost, schedule = parse_solution(solution_path)
    errors = []
    if set(schedule) != set(agents):
        errors.append("schedule agent set differs from case")
    for name, spec in agents.items():
        path = schedule.get(name, [])
        if not path:
            errors.append(f"{name}: empty path")
            continue
        if path[0][:2] != spec["start"]:
            errors.append(f"{name}: wrong start")
        if path[-1][:2] != spec["goal"]:
            errors.append(f"{name}: wrong goal")
        for index, (x, y, time) in enumerate(path):
            if time != index:
                errors.append(f"{name}: non-contiguous time at {time}")
            if not (0 <= x < dimensions[0] and 0 <= y < dimensions[1]):
                errors.append(f"{name}: out of bounds at t={time}")
            if (x, y) in obstacles:
                errors.append(f"{name}: obstacle at t={time}")
            if index:
                px, py, _ = path[index - 1]
                if abs(x - px) + abs(y - py) > 1:
                    errors.append(f"{name}: illegal move at t={time}")

    if schedule:
        makespan = max(len(path) for path in schedule.values()) - 1
        names = sorted(schedule)
        for time in range(makespan + 1):
            occupied = {}
            for name in names:
                path = schedule[name]
                location = path[min(time, len(path) - 1)][:2]
                if location in occupied:
                    errors.append(
                        f"vertex conflict {occupied[location]}/{name} "
                        f"at {location}, t={time}"
                    )
                occupied[location] = name
            if time == 0:
                continue
            for first_index, first in enumerate(names):
                first_path = schedule[first]
                first_prev = first_path[min(time - 1, len(first_path) - 1)][:2]
                first_now = first_path[min(time, len(first_path) - 1)][:2]
                for second in names[first_index + 1 :]:
                    second_path = schedule[second]
                    second_prev = second_path[
                        min(time - 1, len(second_path) - 1)
                    ][:2]
                    second_now = second_path[
                        min(time, len(second_path) - 1)
                    ][:2]
                    if (
                        first_prev == second_now
                        and first_now == second_prev
                        and first_prev != first_now
                    ):
                        errors.append(
                            f"edge conflict {first}/{second} at t={time}"
                        )
    computed_cost = 0
    for name, path in schedule.items():
        goal = agents.get(name, {}).get("goal")
        arrival = len(path) - 1
        if goal is not None:
            for index, step in enumerate(path):
                if step[:2] == goal and all(
                    later[:2] == goal for later in path[index:]
                ):
                    arrival = index
                    break
        computed_cost += arrival
    if computed_cost != declared_cost:
        errors.append(
            f"cost mismatch declared={declared_cost}, computed={computed_cost}"
        )
    return declared_cost, computed_cost, errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("case", type=Path)
    parser.add_argument("solutions", nargs="+", type=Path)
    args = parser.parse_args()
    failed = False
    for solution in args.solutions:
        declared, computed, errors = validate(args.case, solution)
        status = "PASS" if not errors else "FAIL"
        print(
            f"{status} {solution}: declared_cost={declared}, "
            f"computed_cost={computed}"
        )
        for error in errors:
            print(f"  - {error}")
        failed |= bool(errors)
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
