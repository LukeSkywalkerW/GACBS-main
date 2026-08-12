#!/usr/bin/env python3
"""Summarize the completed 675-instance, five-mode GACBS experiment.

The script uses only the Python standard library so that it can be rerun in the
same lightweight environment as the experiment monitor.  It writes traceable
CSV/JSON artifacts next to the source ``summary.csv``.
"""

from __future__ import annotations

import csv
import json
import math
import random
from collections import defaultdict
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results" / "gacbs-paper675-five-mode-20260808-60s-seed1"
SOURCE = RESULTS / "summary.csv"
MAP_DIR = ROOT / "dataset_sample" / "movingai" / "raw"
TIME_LIMIT_SECONDS = 60.0
MODES = ["gacbs", "gacbs_pc", "fixed_k1", "fixed_k8", "adaptive_k8"]
KEY_FIELDS = ["map", "scenario_type", "instance", "seed"]


def truth(value: object) -> bool:
    return str(value).strip().lower() == "true"


def number(row: dict[str, str], field: str, default: float = 0.0) -> float:
    value = row.get(field, "")
    if value in (None, ""):
        return default
    return float(value)


def wilson(successes: int, total: int, z: float = 1.959963984540054) -> tuple[float, float]:
    if total == 0:
        return (float("nan"), float("nan"))
    p = successes / total
    denominator = 1.0 + z * z / total
    centre = (p + z * z / (2.0 * total)) / denominator
    half = z * math.sqrt(p * (1.0 - p) / total + z * z / (4.0 * total * total)) / denominator
    return (centre - half, centre + half)


def exact_mcnemar_p(reference_only: int, comparison_only: int) -> float:
    discordant = reference_only + comparison_only
    if discordant == 0:
        return 1.0
    tail = sum(math.comb(discordant, i) for i in range(min(reference_only, comparison_only) + 1))
    return min(1.0, 2.0 * tail / (2.0**discordant))


def holm_adjust(p_values: list[float]) -> list[float]:
    order = sorted(range(len(p_values)), key=p_values.__getitem__)
    adjusted = [1.0] * len(p_values)
    running = 0.0
    count = len(p_values)
    for rank, index in enumerate(order):
        candidate = min(1.0, (count - rank) * p_values[index])
        running = max(running, candidate)
        adjusted[index] = running
    return adjusted


def percentile(sorted_values: list[float], probability: float) -> float:
    if not sorted_values:
        return float("nan")
    position = (len(sorted_values) - 1) * probability
    lower = math.floor(position)
    upper = math.ceil(position)
    if lower == upper:
        return sorted_values[lower]
    fraction = position - lower
    return sorted_values[lower] * (1.0 - fraction) + sorted_values[upper] * fraction


def geometric_speedup_with_bootstrap(
    reference_times: list[float], comparison_times: list[float], draws: int = 5000
) -> tuple[float, float, float]:
    logs = [math.log(reference / comparison) for reference, comparison in zip(reference_times, comparison_times)]
    estimate = math.exp(sum(logs) / len(logs))
    rng = random.Random(20260809)
    boot = []
    for _ in range(draws):
        sample_mean = sum(logs[rng.randrange(len(logs))] for _ in logs) / len(logs)
        boot.append(math.exp(sample_mean))
    boot.sort()
    return estimate, percentile(boot, 0.025), percentile(boot, 0.975)


def write_csv(path: Path, rows: list[dict[str, object]]) -> None:
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    with path.open("w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def map_topology(map_name: str) -> dict[str, object]:
    lines = (MAP_DIR / f"{map_name}.map").read_text(encoding="utf-8").splitlines()
    height = int(lines[1].split()[1])
    width = int(lines[2].split()[1])
    grid = lines[4 : 4 + height]
    free = {
        (row_index, column_index)
        for row_index, line in enumerate(grid)
        for column_index, character in enumerate(line)
        if character not in "@OTW"
    }
    degree_counts = {degree: 0 for degree in range(5)}
    straight_degree_two = 0
    turn_degree_two = 0
    for row_index, column_index in free:
        neighbours = [
            (row_index - 1, column_index) in free,
            (row_index + 1, column_index) in free,
            (row_index, column_index - 1) in free,
            (row_index, column_index + 1) in free,
        ]
        degree = sum(neighbours)
        degree_counts[degree] += 1
        if degree == 2:
            if (neighbours[0] and neighbours[1]) or (neighbours[2] and neighbours[3]):
                straight_degree_two += 1
            else:
                turn_degree_two += 1
    free_count = len(free)
    return {
        "map": map_name,
        "width": width,
        "height": height,
        "free_cells": free_count,
        "free_cell_pct": 100.0 * free_count / (width * height),
        "degree_le_2_pct": 100.0
        * sum(degree_counts[degree] for degree in range(3))
        / free_count,
        "straight_degree_2_pct": 100.0 * straight_degree_two / free_count,
        "turn_degree_2_pct": 100.0 * turn_degree_two / free_count,
        "degree_3_pct": 100.0 * degree_counts[3] / free_count,
        "degree_4_pct": 100.0 * degree_counts[4] / free_count,
        "interpretation": "four-neighbour static topology proxy; not the runtime corridor detector",
    }


def main() -> None:
    with SOURCE.open(newline="", encoding="utf-8-sig") as handle:
        rows = list(csv.DictReader(handle))

    by_mode: dict[str, list[dict[str, str]]] = defaultdict(list)
    blocks: dict[tuple[str, ...], list[dict[str, str]]] = defaultdict(list)
    indexed: dict[str, dict[tuple[str, ...], dict[str, str]]] = defaultdict(dict)
    for row in rows:
        mode = row["mode"]
        key = tuple(row[field] for field in KEY_FIELDS)
        by_mode[mode].append(row)
        blocks[key].append(row)
        indexed[mode][key] = row

    mismatch_rows: list[dict[str, object]] = []
    mismatch_keys: set[tuple[str, ...]] = set()
    for key, group in blocks.items():
        successful = [row for row in group if truth(row["final_success"])]
        costs = {row["final_cost"] for row in successful if row["final_cost"] != ""}
        if len(costs) > 1:
            mismatch_keys.add(key)
            mismatch_rows.append(
                {
                    **dict(zip(KEY_FIELDS, key)),
                    "costs": ";".join(sorted(costs, key=float)),
                    "mode_costs": ";".join(
                        f"{row['mode']}={row['final_cost']}" for row in sorted(successful, key=lambda item: MODES.index(item["mode"]))
                    ),
                    "policy": "retained_in_raw_counts; excluded_from_paired_runtime_and_node_inference",
                }
            )

    mode_summary: list[dict[str, object]] = []
    for mode in MODES:
        group = by_mode[mode]
        solved = [row for row in group if truth(row["final_success"])]
        timeouts = sum(truth(row["timed_out"]) for row in group)
        oom = sum(truth(row["out_of_memory"]) for row in group)
        lower, upper = wilson(len(solved), len(group))
        par2_values = [number(row, "wall_seconds") if truth(row["final_success"]) else 2.0 * TIME_LIMIT_SECONDS for row in group]
        mode_summary.append(
            {
                "mode": mode,
                "runs": len(group),
                "successes": len(solved),
                "success_rate_pct": 100.0 * len(solved) / len(group),
                "success_rate_wilson95_low_pct": 100.0 * lower,
                "success_rate_wilson95_high_pct": 100.0 * upper,
                "timeouts": timeouts,
                "out_of_memory": oom,
                "other_failures": len(group) - len(solved) - timeouts - oom,
                "mean_par2_seconds": sum(par2_values) / len(par2_values),
                "median_success_runtime_seconds": percentile(sorted(number(row, "wall_seconds") for row in solved), 0.5),
                "mean_success_runtime_seconds": sum(number(row, "wall_seconds") for row in solved) / len(solved),
            }
        )

    comparison_modes = ["gacbs", "fixed_k1", "fixed_k8", "adaptive_k8"]
    paired_summary: list[dict[str, object]] = []
    raw_ps: list[float] = []
    reference = "gacbs_pc"
    keys = sorted(indexed[reference])
    reference_par2 = {
        key: number(indexed[reference][key], "wall_seconds")
        if truth(indexed[reference][key]["final_success"])
        else 2.0 * TIME_LIMIT_SECONDS
        for key in keys
    }
    for mode in comparison_modes:
        ref_only = 0
        mode_only = 0
        both_solved = 0
        both_failed = 0
        ref_times: list[float] = []
        mode_times: list[float] = []
        ref_nodes: list[float] = []
        mode_nodes: list[float] = []
        comparison_par2: list[float] = []
        excluded_common_solved = 0
        for key in keys:
            ref_row = indexed[reference][key]
            mode_row = indexed[mode][key]
            ref_ok = truth(ref_row["final_success"])
            mode_ok = truth(mode_row["final_success"])
            if ref_ok and not mode_ok:
                ref_only += 1
            elif mode_ok and not ref_ok:
                mode_only += 1
            elif ref_ok and mode_ok:
                both_solved += 1
                if key in mismatch_keys:
                    excluded_common_solved += 1
                else:
                    ref_times.append(number(ref_row, "wall_seconds"))
                    mode_times.append(number(mode_row, "wall_seconds"))
                    ref_nodes.append(number(ref_row, "high_level_nodes"))
                    mode_nodes.append(number(mode_row, "high_level_nodes"))
            else:
                both_failed += 1
            comparison_par2.append(
                number(mode_row, "wall_seconds") if mode_ok else 2.0 * TIME_LIMIT_SECONDS
            )
        p_value = exact_mcnemar_p(ref_only, mode_only)
        raw_ps.append(p_value)
        speedup, speedup_low, speedup_high = geometric_speedup_with_bootstrap(ref_times, mode_times)
        ref_node_total = sum(ref_nodes)
        mode_node_total = sum(mode_nodes)
        ref_par2_mean = sum(reference_par2.values()) / len(keys)
        mode_par2_mean = sum(comparison_par2) / len(comparison_par2)
        paired_summary.append(
            {
                "reference": reference,
                "comparison": mode,
                "paired_cases": len(keys),
                "reference_only_solved": ref_only,
                "comparison_only_solved": mode_only,
                "both_solved": both_solved,
                "both_failed": both_failed,
                "success_rate_difference_percentage_points": 100.0 * (mode_only - ref_only) / len(keys),
                "mcnemar_exact_p_raw": p_value,
                "mcnemar_exact_p_holm": None,
                "paired_runtime_cases_after_cost_exclusion": len(ref_times),
                "cost_mismatch_common_solved_excluded": excluded_common_solved,
                "geometric_mean_speedup_vs_reference": speedup,
                "geometric_mean_speedup_bootstrap95_low": speedup_low,
                "geometric_mean_speedup_bootstrap95_high": speedup_high,
                "aggregate_high_level_node_reduction_pct": 100.0 * (ref_node_total - mode_node_total) / ref_node_total if ref_node_total else None,
                "reference_mean_par2_seconds": ref_par2_mean,
                "comparison_mean_par2_seconds": mode_par2_mean,
                "par2_reduction_pct": 100.0 * (ref_par2_mean - mode_par2_mean) / ref_par2_mean,
            }
        )
    for row, adjusted in zip(paired_summary, holm_adjust(raw_ps)):
        row["mcnemar_exact_p_holm"] = adjusted

    corridor_pair_summary: list[dict[str, object]] = []
    corridor_pair_ps: list[float] = []
    for corridor_reference, mode in [("fixed_k1", "adaptive_k8"), ("fixed_k8", "adaptive_k8")]:
        ref_only = mode_only = both_solved = both_failed = 0
        ref_times: list[float] = []
        mode_times: list[float] = []
        ref_nodes: list[float] = []
        mode_nodes: list[float] = []
        ref_par2_values: list[float] = []
        mode_par2_values: list[float] = []
        for key in keys:
            ref_row = indexed[corridor_reference][key]
            mode_row = indexed[mode][key]
            ref_ok = truth(ref_row["final_success"])
            mode_ok = truth(mode_row["final_success"])
            if ref_ok and not mode_ok:
                ref_only += 1
            elif mode_ok and not ref_ok:
                mode_only += 1
            elif ref_ok and mode_ok:
                both_solved += 1
                if key not in mismatch_keys:
                    ref_times.append(number(ref_row, "wall_seconds"))
                    mode_times.append(number(mode_row, "wall_seconds"))
                    ref_nodes.append(number(ref_row, "high_level_nodes"))
                    mode_nodes.append(number(mode_row, "high_level_nodes"))
            else:
                both_failed += 1
            ref_par2_values.append(number(ref_row, "wall_seconds") if ref_ok else 2.0 * TIME_LIMIT_SECONDS)
            mode_par2_values.append(number(mode_row, "wall_seconds") if mode_ok else 2.0 * TIME_LIMIT_SECONDS)
        p_value = exact_mcnemar_p(ref_only, mode_only)
        corridor_pair_ps.append(p_value)
        speedup, speedup_low, speedup_high = geometric_speedup_with_bootstrap(ref_times, mode_times)
        ref_par2_mean = sum(ref_par2_values) / len(ref_par2_values)
        mode_par2_mean = sum(mode_par2_values) / len(mode_par2_values)
        corridor_pair_summary.append(
            {
                "reference": corridor_reference,
                "comparison": mode,
                "paired_cases": len(keys),
                "reference_only_solved": ref_only,
                "comparison_only_solved": mode_only,
                "both_solved": both_solved,
                "both_failed": both_failed,
                "success_rate_difference_percentage_points": 100.0 * (mode_only - ref_only) / len(keys),
                "mcnemar_exact_p_raw": p_value,
                "mcnemar_exact_p_holm": None,
                "paired_runtime_cases_after_cost_exclusion": len(ref_times),
                "geometric_mean_speedup_vs_reference": speedup,
                "geometric_mean_speedup_bootstrap95_low": speedup_low,
                "geometric_mean_speedup_bootstrap95_high": speedup_high,
                "aggregate_high_level_node_reduction_pct": 100.0 * (sum(ref_nodes) - sum(mode_nodes)) / sum(ref_nodes) if sum(ref_nodes) else None,
                "reference_mean_par2_seconds": ref_par2_mean,
                "comparison_mean_par2_seconds": mode_par2_mean,
                "par2_reduction_pct": 100.0 * (ref_par2_mean - mode_par2_mean) / ref_par2_mean,
            }
        )
    for row, adjusted in zip(corridor_pair_summary, holm_adjust(corridor_pair_ps)):
        row["mcnemar_exact_p_holm"] = adjusted

    map_success: list[dict[str, object]] = []
    for map_name in sorted({row["map"] for row in rows}):
        for mode in MODES:
            group = [row for row in by_mode[mode] if row["map"] == map_name]
            successes = sum(truth(row["final_success"]) for row in group)
            map_success.append(
                {
                    "map": map_name,
                    "mode": mode,
                    "runs": len(group),
                    "successes": successes,
                    "success_rate_pct": 100.0 * successes / len(group),
                }
            )

    agent_success: list[dict[str, object]] = []
    agents = sorted({int(float(row["agents"])) for row in rows})
    for agent_count in agents:
        for mode in MODES:
            group = [row for row in by_mode[mode] if int(float(row["agents"])) == agent_count]
            if not group:
                continue
            successes = sum(truth(row["final_success"]) for row in group)
            agent_success.append(
                {
                    "agents": agent_count,
                    "mode": mode,
                    "runs": len(group),
                    "successes": successes,
                    "success_rate_pct": 100.0 * successes / len(group),
                }
            )

    map_agent_summary: list[dict[str, object]] = []
    for map_name in sorted({row["map"] for row in rows}):
        map_agents = sorted(
            {int(float(row["agents"])) for row in rows if row["map"] == map_name}
        )
        for agent_count in map_agents:
            for mode in MODES:
                group = [
                    row
                    for row in by_mode[mode]
                    if row["map"] == map_name
                    and int(float(row["agents"])) == agent_count
                ]
                successes = sum(truth(row["final_success"]) for row in group)
                par2_values = [
                    number(row, "wall_seconds")
                    if truth(row["final_success"])
                    else 2.0 * TIME_LIMIT_SECONDS
                    for row in group
                ]
                acceptance_nodes = sum(
                    number(row, "corridor_topk_nodes_with_acceptance") for row in group
                )
                map_agent_summary.append(
                    {
                        "map": map_name,
                        "agents": agent_count,
                        "mode": mode,
                        "runs": len(group),
                        "successes": successes,
                        "success_rate_pct": 100.0 * successes / len(group),
                        "timeouts": sum(truth(row["timed_out"]) for row in group),
                        "mean_par2_seconds": sum(par2_values) / len(par2_values),
                        "median_success_runtime_seconds": percentile(
                            sorted(
                                number(row, "wall_seconds")
                                for row in group
                                if truth(row["final_success"])
                            ),
                            0.5,
                        ),
                        "high_level_nodes_success_total": int(
                            sum(
                                number(row, "high_level_nodes")
                                for row in group
                                if truth(row["final_success"])
                            )
                        ),
                        "corridor_nodes_evaluated": int(
                            sum(number(row, "corridor_topk_nodes_evaluated") for row in group)
                        ),
                        "corridor_candidates_validated": int(
                            sum(number(row, "corridor_topk_candidates_validated") for row in group)
                        ),
                        "corridor_candidates_accepted": int(
                            sum(number(row, "corridor_topk_accepted_candidates") for row in group)
                        ),
                        "corridor_nodes_with_acceptance": int(acceptance_nodes),
                        "runs_with_corridor_acceptance": sum(
                            number(row, "corridor_topk_nodes_with_acceptance") > 0
                            for row in group
                        ),
                        "selection_differs_from_pc": int(
                            sum(number(row, "corridor_topk_selection_differs_from_pc") for row in group)
                        ),
                    }
                )

    mechanism_summary: list[dict[str, object]] = []
    for mode in ["fixed_k1", "fixed_k8", "adaptive_k8"]:
        group = by_mode[mode]
        nodes = sum(number(row, "corridor_topk_nodes_evaluated") for row in group)
        ranked = sum(number(row, "corridor_topk_candidates_ranked") for row in group)
        selected = sum(number(row, "corridor_topk_candidates_selected") for row in group)
        validated = sum(number(row, "corridor_topk_candidates_validated") for row in group)
        safe = sum(number(row, "corridor_topk_safe_candidates") for row in group)
        accepted = sum(number(row, "corridor_topk_accepted_candidates") for row in group)
        skipped = sum(number(row, "corridor_topk_adaptive_candidates_skipped") for row in group)
        weighted_k_numerator = sum(
            number(row, "corridor_topk_effective_k_mean") * number(row, "corridor_topk_nodes_evaluated")
            for row in group
        )
        mechanism_summary.append(
            {
                "mode": mode,
                "nodes_evaluated": int(nodes),
                "candidates_ranked": int(ranked),
                "candidates_selected": int(selected),
                "adaptive_candidates_skipped": int(skipped),
                "weighted_effective_k_mean": weighted_k_numerator / nodes if nodes else 0.0,
                "candidates_validated": int(validated),
                "safe_candidates": int(safe),
                "accepted_candidates": int(accepted),
                "accepted_per_validated_pct": 100.0 * accepted / validated if validated else 0.0,
                "nodes_with_acceptance": int(sum(number(row, "corridor_topk_nodes_with_acceptance") for row in group)),
                "standard_fallbacks": int(sum(number(row, "corridor_topk_standard_fallbacks") for row in group)),
                "selection_differs_from_pc": int(sum(number(row, "corridor_topk_selection_differs_from_pc") for row in group)),
                "selected_standard": int(sum(number(row, "corridor_topk_selected_standard") for row in group)),
                "selected_start_inside": int(sum(number(row, "corridor_topk_selected_start_inside") for row in group)),
                "selected_pseudo": int(sum(number(row, "corridor_topk_selected_pseudo") for row in group)),
            }
        )

    topology_summary = [
        map_topology(map_name) for map_name in sorted({row["map"] for row in rows})
    ]

    report = {
        "source": str(SOURCE),
        "design": {
            "unique_instance_blocks": len(blocks),
            "modes": MODES,
            "runs": len(rows),
            "time_limit_seconds": TIME_LIMIT_SECONDS,
            "maps": sorted({row["map"] for row in rows}),
            "scenario_types": sorted({row["scenario_type"] for row in rows}),
            "agent_counts": agents,
            "seeds": sorted({row["seed"] for row in rows}),
            "independent_unit": "map-scenario_type-instance-seed block",
        },
        "cost_mismatch_policy": {
            "count": len(mismatch_rows),
            "raw_success_counts_retained": True,
            "paired_runtime_and_node_inference_excluded": True,
        },
        "mode_summary": mode_summary,
        "paired_vs_gacbs_pc": paired_summary,
        "paired_adaptive_vs_fixed": corridor_pair_summary,
        "map_success": map_success,
        "agent_success": agent_success,
        "map_agent_summary": map_agent_summary,
        "corridor_mechanism": mechanism_summary,
        "map_topology_proxy": topology_summary,
        "cost_mismatches": mismatch_rows,
    }

    write_csv(RESULTS / "paper675-mode-summary.csv", mode_summary)
    write_csv(RESULTS / "paper675-paired-vs-gacbs-pc.csv", paired_summary)
    write_csv(RESULTS / "paper675-paired-adaptive-vs-fixed.csv", corridor_pair_summary)
    write_csv(RESULTS / "paper675-map-success.csv", map_success)
    write_csv(RESULTS / "paper675-agent-success.csv", agent_success)
    write_csv(RESULTS / "paper675-map-agent-summary.csv", map_agent_summary)
    write_csv(RESULTS / "paper675-corridor-mechanism.csv", mechanism_summary)
    write_csv(RESULTS / "paper675-map-topology.csv", topology_summary)
    write_csv(RESULTS / "paper675-cost-mismatches.csv", mismatch_rows)
    (RESULTS / "paper675-analysis.json").write_text(
        json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8"
    )
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
