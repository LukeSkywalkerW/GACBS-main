#!/usr/bin/env python3
"""Reproduce the reporting convention of the original GACBS paper.

The original paper reports, for each map and agent count, (1) success rate
over 25 random instances and (2) successful average running time (SART) on
the subset solved by every algorithm participating in a comparison.  This
script applies that convention to the completed five-mode experiment and
also emits pairwise GACBS-PC-versus-corridor SART tables.
"""

from __future__ import annotations

import csv
import json
import re
from collections import defaultdict
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results" / "gacbs-paper675-five-mode-20260808-60s-seed1"
SOURCE = RESULTS / "summary.csv"
MODES = ["gacbs", "gacbs_pc", "fixed_k1", "fixed_k8", "adaptive_k8"]
LABELS = {
    "gacbs": "GACBS",
    "gacbs_pc": "GACBS-PC",
    "fixed_k1": "Fixed-K1",
    "fixed_k8": "Fixed-K8",
    "adaptive_k8": "Adaptive-K8",
}
MAP_ORDER = {"maze-32-32-2": 0, "Paris_1_256": 1, "w_woundedcoast": 2}
KEY_FIELDS = ["map", "scenario_type", "agents", "instance", "seed"]
RUNTIME_PATTERN = re.compile(r"(?m)^\s{2}runtime:\s*([0-9.eE+-]+)\s*$")


def truth(value: object) -> bool:
    return str(value).strip().lower() == "true"


def write_csv(path: Path, rows: list[dict[str, object]]) -> None:
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    with path.open("w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def key_of(row: dict[str, str]) -> tuple[str, ...]:
    return tuple(row[field] for field in KEY_FIELDS)


def internal_runtime(row: dict[str, str]) -> float:
    diagnostics = Path(row["diagnostics_file"])
    solution = diagnostics.with_name(
        diagnostics.name.replace("-diagnostics.yaml", "-solution.yaml")
    )
    match = RUNTIME_PATTERN.search(solution.read_text(encoding="utf-8"))
    if not match:
        raise ValueError(f"Missing internal runtime in {solution}")
    return float(match.group(1))


def main() -> None:
    with SOURCE.open(newline="", encoding="utf-8-sig") as handle:
        rows = list(csv.DictReader(handle))

    indexed: dict[str, dict[tuple[str, ...], dict[str, str]]] = defaultdict(dict)
    group_keys: dict[tuple[str, str, int], list[tuple[str, ...]]] = defaultdict(list)
    successful: dict[str, set[tuple[str, ...]]] = defaultdict(set)
    runtimes: dict[str, dict[tuple[str, ...], float]] = defaultdict(dict)
    blocks: dict[tuple[str, ...], list[dict[str, str]]] = defaultdict(list)

    for row in rows:
        mode = row["mode"]
        key = key_of(row)
        indexed[mode][key] = row
        blocks[key].append(row)
        if mode == MODES[0]:
            group_keys[(row["map"], row["scenario_type"], int(row["agents"]))].append(key)
        if truth(row["final_success"]) and not truth(row["out_of_memory"]):
            successful[mode].add(key)
            runtimes[mode][key] = internal_runtime(row)

    mismatch_keys: set[tuple[str, ...]] = set()
    mismatch_rows: list[dict[str, object]] = []
    for key, group in blocks.items():
        solved = [row for row in group if truth(row["final_success"])]
        costs = {row["final_cost"] for row in solved if row["final_cost"] != ""}
        if len(costs) > 1:
            mismatch_keys.add(key)
            mismatch_rows.append(
                {
                    **dict(zip(KEY_FIELDS, key)),
                    "mode_costs": ";".join(
                        f"{row['mode']}={row['final_cost']}"
                        for row in sorted(solved, key=lambda item: MODES.index(item["mode"]))
                    ),
                    "sart_policy": "excluded from common-solved SART; retained in raw success rate",
                }
            )

    ordered_groups = sorted(
        group_keys,
        key=lambda group: (MAP_ORDER[group[0]], group[2], group[1]),
    )
    success_rows: list[dict[str, object]] = []
    five_way_sart_rows: list[dict[str, object]] = []
    pairwise_rows: list[dict[str, object]] = []
    combined_rows: list[dict[str, object]] = []

    for map_name, scenario_type, agents in ordered_groups:
        keys = group_keys[(map_name, scenario_type, agents)]
        common_raw = set(keys).intersection(*(successful[mode] for mode in MODES))
        common = sorted(common_raw - mismatch_keys)
        combined: dict[str, object] = {
            "map": map_name,
            "scenario_type": scenario_type,
            "agents": agents,
            "instances_per_mode": len(keys),
            "five_way_common_success_raw": len(common_raw),
            "five_way_common_cost_consistent_used_for_sart": len(common),
        }
        five_way_sart: dict[str, float | None] = {}
        for mode in MODES:
            count = sum(key in successful[mode] for key in keys)
            rate = 100.0 * count / len(keys)
            times = [runtimes[mode][key] for key in common]
            sart = sum(times) / len(times) if times else None
            five_way_sart[mode] = sart
            success_rows.append(
                {
                    "map": map_name,
                    "scenario_type": scenario_type,
                    "agents": agents,
                    "algorithm": LABELS[mode],
                    "successful_instances": count,
                    "total_instances": len(keys),
                    "success_rate_percent": round(rate, 3),
                }
            )
            five_way_sart_rows.append(
                {
                    "map": map_name,
                    "scenario_type": scenario_type,
                    "agents": agents,
                    "common_successful_instances": len(common),
                    "algorithm": LABELS[mode],
                    "sart_internal_seconds": round(sart, 6) if sart is not None else "",
                }
            )
            combined[f"{mode}_successful_instances"] = count
            combined[f"{mode}_success_rate_percent"] = round(rate, 3)
            combined[f"{mode}_five_way_sart_seconds"] = (
                round(sart, 6) if sart is not None else ""
            )

        baseline_sart = five_way_sart["gacbs"]
        pc_sart = five_way_sart["gacbs_pc"]
        for mode in MODES:
            sart = five_way_sart[mode]
            combined[f"gacbs_over_{mode}_five_way_speedup"] = (
                round(baseline_sart / sart, 6)
                if baseline_sart is not None and sart not in (None, 0)
                else ""
            )
            combined[f"gacbs_pc_over_{mode}_five_way_speedup"] = (
                round(pc_sart / sart, 6)
                if pc_sart is not None and sart not in (None, 0)
                else ""
            )

        for comparison in ["fixed_k1", "fixed_k8", "adaptive_k8"]:
            pair_raw = set(keys) & successful["gacbs_pc"] & successful[comparison]
            pair = sorted(pair_raw - mismatch_keys)
            pc_pair_sart = (
                sum(runtimes["gacbs_pc"][key] for key in pair) / len(pair)
                if pair
                else None
            )
            comparison_sart = (
                sum(runtimes[comparison][key] for key in pair) / len(pair)
                if pair
                else None
            )
            pairwise_rows.append(
                {
                    "map": map_name,
                    "scenario_type": scenario_type,
                    "agents": agents,
                    "reference": LABELS["gacbs_pc"],
                    "comparison": LABELS[comparison],
                    "pairwise_common_success_raw": len(pair_raw),
                    "pairwise_common_cost_consistent_used_for_sart": len(pair),
                    "reference_sart_internal_seconds": round(pc_pair_sart, 6)
                    if pc_pair_sart is not None
                    else "",
                    "comparison_sart_internal_seconds": round(comparison_sart, 6)
                    if comparison_sart is not None
                    else "",
                    "speedup_reference_over_comparison": round(
                        pc_pair_sart / comparison_sart, 6
                    )
                    if pc_pair_sart is not None and comparison_sart not in (None, 0)
                    else "",
                }
            )
        combined_rows.append(combined)

    all_keys = set(indexed[MODES[0]])
    overall_common_raw = all_keys.intersection(*(successful[mode] for mode in MODES))
    overall_common = sorted(overall_common_raw - mismatch_keys)
    overall_rows: list[dict[str, object]] = []
    for mode in MODES:
        times = [runtimes[mode][key] for key in overall_common]
        sart = sum(times) / len(times) if times else None
        overall_rows.append(
            {
                "algorithm": LABELS[mode],
                "cases": len(indexed[mode]),
                "successful_instances": len(successful[mode]),
                "success_rate_percent": round(
                    100.0 * len(successful[mode]) / len(indexed[mode]), 3
                ),
                "five_way_common_success_raw": len(overall_common_raw),
                "five_way_common_cost_consistent_used_for_sart": len(overall_common),
                "five_way_sart_internal_seconds": round(sart, 6)
                if sart is not None
                else "",
            }
        )

    map_overall_rows: list[dict[str, object]] = []
    for map_name in sorted(MAP_ORDER, key=MAP_ORDER.__getitem__):
        map_keys = {key for key in all_keys if key[0] == map_name}
        map_common_raw = map_keys.intersection(*(successful[mode] for mode in MODES))
        map_common = sorted(map_common_raw - mismatch_keys)
        for mode in MODES:
            times = [runtimes[mode][key] for key in map_common]
            sart = sum(times) / len(times) if times else None
            map_success_count = sum(key in successful[mode] for key in map_keys)
            map_overall_rows.append(
                {
                    "map": map_name,
                    "algorithm": LABELS[mode],
                    "cases": len(map_keys),
                    "successful_instances": map_success_count,
                    "success_rate_percent": round(
                        100.0 * map_success_count / len(map_keys), 3
                    ),
                    "five_way_common_success_raw": len(map_common_raw),
                    "five_way_common_cost_consistent_used_for_sart": len(map_common),
                    "five_way_sart_internal_seconds": round(sart, 6)
                    if sart is not None
                    else "",
                }
            )

    metadata = {
        "source": str(SOURCE),
        "paper": {
            "title": "GPU-accelerated Conflict-based Search for Multi-agent Embodied Intelligence",
            "doi": "10.1007/s11633-025-1568-y",
            "reporting_convention": {
                "success": "solved within 60 seconds without memory overflow",
                "success_rate": "successful instances / 25 random instances for each map-agent cell",
                "sart": "arithmetic mean internal solver runtime on instances solved by every participating algorithm",
            },
        },
        "adaptation_to_current_study": {
            "five_way_primary_comparison": MODES,
            "pairwise_ablation_reference": "gacbs_pc",
            "cost_mismatch_policy": "raw success retained; mismatched common case excluded from SART",
            "runtime_source": "statistics.runtime in successful solution YAML, not process wall time",
        },
        "overall_five_way_common_raw": len(overall_common_raw),
        "overall_five_way_common_used_for_sart": len(overall_common),
        "cost_mismatch_cases": len(mismatch_rows),
    }

    write_csv(RESULTS / "original-style-success-rate.csv", success_rows)
    write_csv(RESULTS / "original-style-sart-five-way.csv", five_way_sart_rows)
    write_csv(RESULTS / "original-style-sart-pairwise-pc.csv", pairwise_rows)
    write_csv(RESULTS / "original-style-by-map-agents.csv", combined_rows)
    write_csv(RESULTS / "original-style-overall.csv", overall_rows)
    write_csv(RESULTS / "original-style-by-map-overall.csv", map_overall_rows)
    write_csv(RESULTS / "original-style-cost-audit.csv", mismatch_rows)
    (RESULTS / "original-style-metadata.json").write_text(
        json.dumps(metadata, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
