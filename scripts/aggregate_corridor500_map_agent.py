#!/usr/bin/env python3
"""Aggregate corridor500 results by platform, map, agent level, and mode."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
import pandas as pd


KEY = ["map", "agents", "instance", "scenario_block", "mode", "repetition", "seed"]
MODES = ["gacbs", "gacbs_pc", "fixed_k1", "fixed_k8", "adaptive_k8"]


def truth(s: pd.Series) -> pd.Series:
    return s.astype(str).str.strip().str.lower().eq("true")


def load(path: Path, platform: str, source: str) -> pd.DataFrame:
    d = pd.read_csv(path, low_memory=False)
    d = d.copy()
    d["platform"] = platform
    d["source"] = source
    d["success"] = truth(d["final_success"])
    d["timeout"] = truth(d["timed_out"])
    d["failed"] = ~d["success"] & ~d["timeout"]
    for col in ["wall_seconds", "final_cost", "high_level_nodes", "high_level_splits"]:
        if col not in d.columns:
            d[col] = np.nan
        d[col] = pd.to_numeric(d[col], errors="coerce")
    d["par2"] = np.where(d["success"], d["wall_seconds"], 120.0)
    return d


def finite_mean(s: pd.Series) -> float:
    x = pd.to_numeric(s, errors="coerce").dropna()
    return float(x.mean()) if len(x) else np.nan


def finite_median(s: pd.Series) -> float:
    x = pd.to_numeric(s, errors="coerce").dropna()
    return float(x.median()) if len(x) else np.nan


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--local", type=Path, required=True)
    p.add_argument("--cloud-original", type=Path, required=True)
    p.add_argument("--cloud-supplement", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    a.output.mkdir(parents=True, exist_ok=True)

    local = load(a.local, "local", "local_snapshot")
    cloud_orig = load(a.cloud_original, "cloud", "original2000")
    cloud_supp = load(a.cloud_supplement, "cloud", "supplement_snapshot")
    cloud = pd.concat([cloud_orig, cloud_supp], ignore_index=True, sort=False)

    dup_local = int(local.duplicated(KEY, keep=False).sum())
    dup_cloud = int(cloud.duplicated(KEY, keep=False).sum())
    if dup_local or dup_cloud:
        raise ValueError(f"duplicate strict keys local={dup_local}, cloud={dup_cloud}")

    data = pd.concat([local, cloud], ignore_index=True, sort=False)
    rows = []
    for keys, g in data.groupby(["platform", "map", "agents", "mode"], dropna=False):
        succ = g[g["success"]]
        ct_all = g["high_level_nodes"].dropna()
        ct_succ = succ["high_level_nodes"].dropna()
        split_succ = succ["high_level_splits"].dropna()
        rows.append({
            "platform": keys[0],
            "map": keys[1],
            "agents": int(keys[2]),
            "mode": keys[3],
            "expected": 25,
            "completed": len(g),
            "missing": max(0, 25 - len(g)),
            "success": int(g["success"].sum()),
            "timeout": int(g["timeout"].sum()),
            "failed": int(g["failed"].sum()),
            "success_rate_completed": float(g["success"].mean()),
            "success_rate_expected25": float(g["success"].sum() / 25),
            "successful_wall_mean": finite_mean(succ["wall_seconds"]),
            "successful_wall_median": finite_median(succ["wall_seconds"]),
            "par2_mean_completed": finite_mean(g["par2"]),
            "successful_cost_mean": finite_mean(succ["final_cost"]),
            "ct_nodes_observed_all": len(ct_all),
            "ct_nodes_mean_all": finite_mean(ct_all),
            "ct_nodes_median_all": finite_median(ct_all),
            "ct_nodes_observed_success": len(ct_succ),
            "ct_nodes_mean_success": finite_mean(ct_succ),
            "ct_nodes_median_success": finite_median(ct_succ),
            "ct_splits_mean_success": finite_mean(split_succ),
        })

    agg = pd.DataFrame(rows)
    agg["mode"] = pd.Categorical(agg["mode"], MODES, ordered=True)
    agg = agg.sort_values(["platform", "map", "agents", "mode"]).reset_index(drop=True)
    agg.to_csv(a.output / "map_agent_mode_statistics.csv", index=False)

    def pivot(metric: str, file_name: str) -> None:
        pvt = agg.pivot_table(
            index=["platform", "map", "agents"], columns="mode", values=metric, aggfunc="first", observed=False
        ).reset_index()
        pvt.to_csv(a.output / file_name, index=False)

    pivot("completed", "completed_pivot.csv")
    pivot("success", "success_count_pivot.csv")
    pivot("success_rate_expected25", "success_rate_pivot.csv")
    pivot("par2_mean_completed", "par2_pivot.csv")
    pivot("ct_nodes_mean_success", "ct_nodes_success_mean_pivot.csv")
    pivot("ct_nodes_mean_all", "ct_nodes_all_mean_pivot.csv")

    completeness = agg.groupby(["platform", "map", "agents"], as_index=False).agg(
        completed_runs=("completed", "sum"),
        expected_runs=("expected", "sum"),
        success=("success", "sum"),
        timeout=("timeout", "sum"),
        failed=("failed", "sum"),
    )
    completeness["completion_rate"] = completeness["completed_runs"] / completeness["expected_runs"]
    completeness.to_csv(a.output / "cell_completeness.csv", index=False)

    meta = {
        "local_rows": len(local),
        "cloud_original_rows": len(cloud_orig),
        "cloud_supplement_rows": len(cloud_supp),
        "cloud_combined_rows": len(cloud),
        "local_duplicate_keys": dup_local,
        "cloud_duplicate_keys": dup_cloud,
        "ct_node_field": "high_level_nodes",
        "ct_split_field": "high_level_splits",
        "par2_rule": "120 seconds for every non-success under a 60-second limit",
    }
    (a.output / "snapshot_metadata.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps(meta, ensure_ascii=False, indent=2))
    print(agg.to_string(index=False))


if __name__ == "__main__":
    main()
