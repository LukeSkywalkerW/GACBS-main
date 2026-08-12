#!/usr/bin/env python3
"""Create a traceable evidence summary for the adaptive corridor Top-K paper."""

from __future__ import annotations

import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / ".figure_python"))

import numpy as np
import pandas as pd


RESULTS = ROOT / "results" / "gpu-corridor-topk-validation-20260808"
OUT = ROOT / "manuscript" / "topk_evidence_summary.json"


def truth(series: pd.Series) -> pd.Series:
    return series.astype(str).str.lower().eq("true")


def par2(group: pd.DataFrame, time_limit: float) -> float:
    values = np.where(truth(group["final_success"]), group["wall_seconds"].astype(float), 2.0 * time_limit)
    return float(values.mean())


def load() -> tuple[pd.DataFrame, pd.DataFrame]:
    dense = pd.read_csv(RESULTS / "dense200-summary.csv")
    enriched = pd.read_csv(RESULTS / "enriched28-summary.csv")
    excluded = (
        enriched["map"].eq("room-64-64-16")
        & enriched["scenario_type"].eq("random")
        & enriched["instance"].eq("20-12.yaml")
        & enriched["seed"].astype(str).eq("3")
    )
    return dense, enriched.loc[~excluded].copy()


def cohort_summary(frame: pd.DataFrame, time_limit: float) -> dict:
    out = {}
    for mode, group in frame.groupby("experiment_mode", sort=True):
        solved = truth(group["final_success"])
        timed_out = truth(group["timed_out"])
        oom = truth(group["out_of_memory"])
        out[str(mode)] = {
            "runs": int(len(group)),
            "successes": int(solved.sum()),
            "success_rate_pct": float(100.0 * solved.mean()),
            "timeouts": int(timed_out.sum()),
            "out_of_memory": int(oom.sum()),
            "other_failures": int((~solved & ~timed_out & ~oom).sum()),
            "par2_seconds": par2(group, time_limit),
        }
    return out


def paired(frame: pd.DataFrame, mode: str) -> dict:
    keys = ["map", "scenario_type", "instance", "seed"]
    pc = frame[frame["experiment_mode"].eq("gacbs_pc")].set_index(keys)
    other = frame[frame["experiment_mode"].eq(mode)].set_index(keys)
    joined = pc.join(other, lsuffix="_pc", rsuffix="_mode", how="inner")
    pc_ok = truth(joined["final_success_pc"])
    mode_ok = truth(joined["final_success_mode"])
    both = joined.loc[pc_ok & mode_ok]
    ratios = both["wall_seconds_pc"].astype(float) / both["wall_seconds_mode"].astype(float)
    pc_nodes = both["high_level_nodes_pc"].astype(float)
    mode_nodes = both["high_level_nodes_mode"].astype(float)
    mismatch = both["final_cost_pc"].astype(float).ne(both["final_cost_mode"].astype(float))
    return {
        "paired_cases": int(len(joined)),
        "common_solved": int(len(both)),
        "pc_only_solved": int((pc_ok & ~mode_ok).sum()),
        "mode_only_solved": int((~pc_ok & mode_ok).sum()),
        "both_failed": int((~pc_ok & ~mode_ok).sum()),
        "geometric_mean_speedup": float(math.exp(np.log(ratios.clip(lower=1e-12)).mean())) if len(ratios) else None,
        "median_runtime_delta_seconds": float((both["wall_seconds_mode"] - both["wall_seconds_pc"]).median()) if len(both) else None,
        "aggregate_high_level_node_reduction_pct": float(100.0 * (pc_nodes.sum() - mode_nodes.sum()) / pc_nodes.sum()) if pc_nodes.sum() else None,
        "cost_mismatches": int(mismatch.sum()),
    }


def mechanism(frame: pd.DataFrame) -> dict:
    top = frame[frame["experiment_mode"].astype(str).str.startswith("topk_")].copy()
    num = lambda col: top[col].fillna(0).astype(float)
    ranked = float(num("corridor_topk_candidates_ranked").sum())
    selected = float(num("corridor_topk_candidates_selected").sum())
    skipped = float(num("corridor_topk_adaptive_candidates_skipped").sum())
    validated = float(num("corridor_topk_candidates_validated").sum())
    safe = float(num("corridor_topk_safe_candidates").sum())
    accepted = float(num("corridor_topk_accepted_candidates").sum())
    nodes = float(num("corridor_topk_nodes_evaluated").sum())
    weighted_effective = float((num("corridor_topk_effective_k_mean") * num("corridor_topk_nodes_evaluated")).sum() / nodes) if nodes else 0.0
    return {
        "topk_runs": int(len(top)),
        "nodes_evaluated": int(nodes),
        "candidates_ranked": int(ranked),
        "candidates_selected": int(selected),
        "adaptive_candidates_skipped": int(skipped),
        "adaptive_skip_pct": float(100.0 * skipped / ranked) if ranked else 0.0,
        "adaptive_nodes_truncated": int(num("corridor_topk_adaptive_nodes_truncated").sum()),
        "weighted_effective_k_mean": weighted_effective,
        "effective_k_max": int(num("corridor_topk_effective_k_max").max()) if len(top) else 0,
        "candidates_validated": int(validated),
        "safe_candidates": int(safe),
        "accepted_candidates": int(accepted),
        "accepted_per_validated_pct": float(100.0 * accepted / validated) if validated else 0.0,
        "nodes_with_acceptance": int(num("corridor_topk_nodes_with_acceptance").sum()),
        "standard_fallbacks": int(num("corridor_topk_standard_fallbacks").sum()),
        "selection_differs_from_pc": int(num("corridor_topk_selection_differs_from_pc").sum()),
        "selected_subtypes": {
            "standard": int(num("corridor_topk_selected_standard").sum()),
            "start_aware": int(num("corridor_topk_selected_start_inside").sum()),
            "pseudo": int(num("corridor_topk_selected_pseudo").sum()),
        },
    }


def setup(frame: pd.DataFrame) -> dict:
    return {
        "maps": sorted(frame["map"].dropna().astype(str).unique().tolist()),
        "scenario_types": sorted(frame["scenario_type"].dropna().astype(str).unique().tolist()),
        "agent_counts": sorted(int(v) for v in frame["agents"].dropna().unique()),
        "seeds": sorted(int(v) for v in frame["seed"].dropna().unique()),
        "unique_instance_keys": int(frame[["map", "scenario_type", "instance"]].drop_duplicates().shape[0]),
    }


def main() -> None:
    dense, enriched = load()
    all_rows = pd.concat([dense, enriched], ignore_index=True)
    report = {
        "source": str(RESULTS),
        "exclusion": {
            "records_removed": 4,
            "case": "room-64-64-16/random/20-12.yaml/seed-3",
            "reason": "User-approved exclusion after inconsistent solution cost across K was traced to the case record.",
        },
        "dense200_setup": setup(dense),
        "enriched_setup_after_exclusion": setup(enriched),
        "dense200": cohort_summary(dense, 30.0),
        "enriched_after_exclusion": cohort_summary(enriched, 60.0),
        "paired_dense_topk8": paired(dense, "topk_8"),
        "paired_enriched": {mode: paired(enriched, mode) for mode in ["topk_1", "topk_4", "topk_8"]},
        "mechanism_all_topk_after_exclusion": mechanism(all_rows),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
