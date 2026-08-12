#!/usr/bin/env python3
"""Compare fixed local/cloud snapshots for the corridor500 five-mode experiment."""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path

import numpy as np
import pandas as pd


KEY = ["map", "agents", "instance", "scenario_block", "mode", "repetition", "seed"]
CASE_KEY = ["map", "agents", "instance", "scenario_block", "repetition", "seed"]
MODES = ["gacbs", "gacbs_pc", "fixed_k1", "fixed_k8", "adaptive_k8"]


def as_bool(series: pd.Series) -> pd.Series:
    return series.astype(str).str.strip().str.lower().eq("true")


def load_summary(path: Path, platform: str, source: str) -> pd.DataFrame:
    frame = pd.read_csv(path, low_memory=False)
    for col in KEY:
        if col not in frame.columns:
            raise ValueError(f"{path}: missing key column {col}")
    frame["platform"] = platform
    frame["source"] = source
    frame["success"] = as_bool(frame["final_success"])
    frame["timeout"] = as_bool(frame["timed_out"])
    frame["wall_seconds"] = pd.to_numeric(frame["wall_seconds"], errors="coerce")
    frame["final_cost"] = pd.to_numeric(frame["final_cost"], errors="coerce")
    frame["exit_code"] = pd.to_numeric(frame["exit_code"], errors="coerce")
    frame["failed"] = ~frame["success"] & ~frame["timeout"]
    frame["par2"] = np.where(frame["success"], frame["wall_seconds"], 120.0)
    return frame


def mode_summary(frame: pd.DataFrame) -> pd.DataFrame:
    rows = []
    for (platform, mode), g in frame.groupby(["platform", "mode"], dropna=False):
        succ = g[g["success"]]
        rows.append(
            {
                "platform": platform,
                "mode": mode,
                "completed": len(g),
                "success": int(g["success"].sum()),
                "timeout": int(g["timeout"].sum()),
                "failed": int(g["failed"].sum()),
                "success_rate": float(g["success"].mean()),
                "successful_wall_mean": float(succ["wall_seconds"].mean()) if len(succ) else math.nan,
                "successful_wall_median": float(succ["wall_seconds"].median()) if len(succ) else math.nan,
                "par2_mean": float(g["par2"].mean()),
            }
        )
    result = pd.DataFrame(rows)
    result["mode"] = pd.Categorical(result["mode"], MODES, ordered=True)
    return result.sort_values(["platform", "mode"]).reset_index(drop=True)


def map_agent_summary(frame: pd.DataFrame) -> pd.DataFrame:
    rows = []
    for keys, g in frame.groupby(["platform", "map", "agents", "mode"], dropna=False):
        succ = g[g["success"]]
        rows.append(
            {
                "platform": keys[0],
                "map": keys[1],
                "agents": keys[2],
                "mode": keys[3],
                "completed": len(g),
                "success": int(g["success"].sum()),
                "timeout": int(g["timeout"].sum()),
                "failed": int(g["failed"].sum()),
                "success_rate": float(g["success"].mean()),
                "successful_wall_mean": float(succ["wall_seconds"].mean()) if len(succ) else math.nan,
                "par2_mean": float(g["par2"].mean()),
            }
        )
    return pd.DataFrame(rows).sort_values(["platform", "map", "agents", "mode"]).reset_index(drop=True)


def binomial_two_sided(wins: int, losses: int) -> float:
    n = wins + losses
    if n == 0:
        return 1.0
    k = min(wins, losses)
    tail = sum(math.comb(n, i) for i in range(k + 1)) / (2**n)
    return min(1.0, 2 * tail)


def paired_mode_comparisons(frame: pd.DataFrame) -> pd.DataFrame:
    rows = []
    comparisons = [
        ("gacbs_pc", "gacbs", "PC vs GACBS"),
        ("fixed_k1", "gacbs_pc", "Corridor fixed-k1 vs PC"),
        ("fixed_k8", "gacbs_pc", "Corridor fixed-k8 vs PC"),
        ("adaptive_k8", "gacbs_pc", "Corridor adaptive-k8 vs PC"),
        ("adaptive_k8", "gacbs", "PC+adaptive corridor vs GACBS"),
    ]
    for platform, pf in frame.groupby("platform"):
        slim = pf[CASE_KEY + ["mode", "success", "wall_seconds", "par2", "final_cost"]]
        for test, base, label in comparisons:
            a = slim[slim["mode"] == test].rename(
                columns={"success": "test_success", "wall_seconds": "test_wall", "par2": "test_par2", "final_cost": "test_cost"}
            )
            b = slim[slim["mode"] == base].rename(
                columns={"success": "base_success", "wall_seconds": "base_wall", "par2": "base_par2", "final_cost": "base_cost"}
            )
            p = a.merge(b, on=CASE_KEY, how="inner", suffixes=("_test", "_base"))
            both = p[p["test_success"] & p["base_success"]].copy()
            test_only = int((p["test_success"] & ~p["base_success"]).sum())
            base_only = int((~p["test_success"] & p["base_success"]).sum())
            ratio = both["base_wall"] / both["test_wall"] if len(both) else pd.Series(dtype=float)
            cost_equal = (both["test_cost"] == both["base_cost"]) & both["test_cost"].notna() & both["base_cost"].notna()
            rows.append(
                {
                    "platform": platform,
                    "comparison": label,
                    "test_mode": test,
                    "baseline_mode": base,
                    "paired_cases": len(p),
                    "test_success": int(p["test_success"].sum()),
                    "baseline_success": int(p["base_success"].sum()),
                    "test_only_success": test_only,
                    "baseline_only_success": base_only,
                    "discordant_exact_p": binomial_two_sided(test_only, base_only),
                    "both_success": len(both),
                    "median_speedup_test_over_baseline": float(ratio.median()) if len(ratio) else math.nan,
                    "geomean_speedup_test_over_baseline": float(np.exp(np.log(ratio).mean())) if len(ratio) and (ratio > 0).all() else math.nan,
                    "mean_par2_test": float(p["test_par2"].mean()) if len(p) else math.nan,
                    "mean_par2_baseline": float(p["base_par2"].mean()) if len(p) else math.nan,
                    "par2_change_percent": float((p["test_par2"].mean() / p["base_par2"].mean() - 1) * 100) if len(p) and p["base_par2"].mean() else math.nan,
                    "both_success_cost_equal": int(cost_equal.sum()),
                    "both_success_cost_compared": int(cost_equal.notna().sum()) if len(both) else 0,
                }
            )
    return pd.DataFrame(rows)


def complete_case_frame(frame: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Keep only source cases having exactly one record for every requested mode."""
    counts = frame.groupby(CASE_KEY)["mode"].agg(lambda s: len(set(s))).reset_index(name="mode_count")
    complete = counts[counts["mode_count"] == len(MODES)][CASE_KEY]
    filtered = frame.merge(complete, on=CASE_KEY, how="inner")
    return filtered, complete


def cross_platform_common(local: pd.DataFrame, cloud: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    cols = KEY + ["success", "timeout", "failed", "wall_seconds", "par2", "final_cost", "exit_code", "source"]
    merged = local[cols].merge(cloud[cols], on=KEY, how="inner", suffixes=("_local", "_cloud"))
    rows = []
    for mode, g in merged.groupby("mode"):
        both = g[g["success_local"] & g["success_cloud"]].copy()
        ratio = both["wall_seconds_local"] / both["wall_seconds_cloud"] if len(both) else pd.Series(dtype=float)
        cost_comp = both[both["final_cost_local"].notna() & both["final_cost_cloud"].notna()]
        rows.append(
            {
                "mode": mode,
                "strict_common_runs": len(g),
                "local_success": int(g["success_local"].sum()),
                "cloud_success": int(g["success_cloud"].sum()),
                "local_timeout": int(g["timeout_local"].sum()),
                "cloud_timeout": int(g["timeout_cloud"].sum()),
                "local_failed": int(g["failed_local"].sum()),
                "cloud_failed": int(g["failed_cloud"].sum()),
                "both_success": len(both),
                "local_only_success": int((g["success_local"] & ~g["success_cloud"]).sum()),
                "cloud_only_success": int((~g["success_local"] & g["success_cloud"]).sum()),
                "cloud_speedup_geomean": float(np.exp(np.log(ratio).mean())) if len(ratio) and (ratio > 0).all() else math.nan,
                "cloud_speedup_median": float(ratio.median()) if len(ratio) else math.nan,
                "cost_equal": int((cost_comp["final_cost_local"] == cost_comp["final_cost_cloud"]).sum()),
                "cost_compared": len(cost_comp),
            }
        )
    return merged, pd.DataFrame(rows).sort_values("mode").reset_index(drop=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--local", type=Path, required=True)
    parser.add_argument("--cloud-original", type=Path, required=True)
    parser.add_argument("--cloud-supplement", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)

    local = load_summary(args.local, "local", "local_snapshot")
    original = load_summary(args.cloud_original, "cloud", "original2000")
    supplement = load_summary(args.cloud_supplement, "cloud", "supplement_snapshot")
    cloud = pd.concat([original, supplement], ignore_index=True, sort=False)

    local_duplicate_count = int(local.duplicated(KEY, keep=False).sum())
    duplicate_count = int(cloud.duplicated(KEY, keep=False).sum())
    if local_duplicate_count or duplicate_count:
        raise ValueError(
            f"duplicate strict-key rows: local={local_duplicate_count}, cloud={duplicate_count}"
        )

    local_balanced, local_complete_cases = complete_case_frame(local)
    cloud_balanced, cloud_complete_cases = complete_case_frame(cloud)
    common_cases = local_complete_cases.merge(cloud_complete_cases, on=CASE_KEY, how="inner")
    local_common = local_balanced.merge(common_cases, on=CASE_KEY, how="inner")
    cloud_common = cloud_balanced.merge(common_cases, on=CASE_KEY, how="inner")

    combined_balanced = pd.concat([local_balanced, cloud_balanced], ignore_index=True, sort=False)
    common, cross = cross_platform_common(local_common, cloud_common)
    modes = mode_summary(combined_balanced)
    map_agents = map_agent_summary(combined_balanced)
    paired = paired_mode_comparisons(combined_balanced)
    paired_common = paired_mode_comparisons(
        pd.concat([local_common, cloud_common], ignore_index=True, sort=False)
    )

    cost_mismatch = common[
        common["success_local"]
        & common["success_cloud"]
        & common["final_cost_local"].notna()
        & common["final_cost_cloud"].notna()
        & (common["final_cost_local"] != common["final_cost_cloud"])
    ].copy()

    common.to_csv(args.output / "strict_common_runs_balanced.csv", index=False)
    cross.to_csv(args.output / "cross_platform_mode_summary_balanced.csv", index=False)
    modes.to_csv(args.output / "platform_mode_summary_balanced.csv", index=False)
    map_agents.to_csv(args.output / "map_agent_mode_summary_balanced.csv", index=False)
    paired.to_csv(args.output / "within_platform_pairwise_balanced.csv", index=False)
    paired_common.to_csv(args.output / "within_platform_pairwise_strict_common.csv", index=False)
    cost_mismatch.to_csv(args.output / "cross_platform_cost_mismatches.csv", index=False)

    summary = {
        "snapshot": {
            "local_rows": len(local),
            "cloud_original_rows": len(original),
            "cloud_supplement_rows": len(supplement),
            "cloud_combined_rows": len(cloud),
            "local_complete_five_mode_cases": len(local_complete_cases),
            "cloud_complete_five_mode_cases": len(cloud_complete_cases),
            "strict_common_complete_cases": len(common_cases),
            "strict_common_balanced_rows": len(common),
            "local_duplicate_strict_keys": local_duplicate_count,
            "cloud_duplicate_strict_keys": duplicate_count,
        },
        "strict_common_unique_cases": int(common[CASE_KEY].drop_duplicates().shape[0]),
        "strict_common_modes": sorted(common["mode"].dropna().unique().tolist()),
        "cross_platform_both_success_cost_mismatches": len(cost_mismatch),
        "notes": [
            "PAR-2 uses 120 seconds for every non-success under the 60-second limit.",
            "Cross-platform wall time is descriptive because OS, GPU and compiled binaries differ.",
            "The five-mode batch contains no CPUCBS or MixCBS, so it cannot directly reproduce the original GACBS-vs-CPU baselines.",
            "fixed_k1/fixed_k8/adaptive_k8 are evaluated incrementally against gacbs_pc; this batch does not isolate a corridor-only mode without PC.",
        ],
    }
    (args.output / "comparison_summary.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(summary, indent=2, ensure_ascii=False))
    print("\nMODE SUMMARY\n", modes.to_string(index=False))
    print("\nCROSS PLATFORM\n", cross.to_string(index=False))
    print("\nPAIRED\n", paired.to_string(index=False))
    print("\nPAIRED STRICT COMMON\n", paired_common.to_string(index=False))


if __name__ == "__main__":
    main()
