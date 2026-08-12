from __future__ import annotations

import csv
import hashlib
import json
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "manuscript" / "evidence_freeze_20260811"
AUTHOR_CONFIRMATION = OUT / "author_confirmation.json"
HARDWARE_EVIDENCE = OUT / "rtx4090d_hardware_environment.png"
DRIVER_EVIDENCE = OUT / "rtx4090d_driver_compatibility.png"
HARDWARE_METADATA = OUT / "rtx4090d_hardware_metadata.json"
ENVIRONMENT_REPORT = OUT / "rtx4090d_environment_20260811.txt"

DENSE_DIR = ROOT / "results" / "gpu-corridor-topk-validation-20260808"
DENSE_EVIDENCE = ROOT / "manuscript" / "topk_evidence_summary.json"
PAPER675_DIR = ROOT / "results" / "gacbs-paper675-five-mode-20260808-60s-seed1"
PAPER675_SUMMARY = PAPER675_DIR / "summary.csv"
PAPER675_CORRECTION = (
    ROOT
    / "results"
    / "gacbs-paper-protocol-random25-675-local4060-60s-seed1"
    / "gacbs_pc_corridor_verified"
    / "Paris_1_256"
    / "random"
    / "22"
    / "22-23-solution.yaml"
)
CLOUD_DIR = ROOT / "results" / "cloud-paused-snapshot-20260811-1418"
CLOUD_FINAL = CLOUD_DIR / "finalized" / "cloud-finalized-summary.csv"
CLOUD_RAW_MAIN = (
    CLOUD_DIR
    / "raw"
    / "gacbs-corridor500-five-mode-cloud-20260809-60s-seed1"
    / "summary.csv"
)
CLOUD_RAW_SUPPLEMENT = (
    CLOUD_DIR
    / "raw"
    / "gacbs-corridor500-five-mode-supplement500-cloud-20260811-60s-seed1"
    / "summary.csv"
)
CLOUD_RAW_RETRY = (
    CLOUD_DIR
    / "raw"
    / "gacbs-corridor500-failure-retry-cloud-20260811-60s-seed1"
    / "summary.csv"
)
CLOUD_RETRY_MANIFEST = (
    CLOUD_DIR
    / "raw"
    / "gacbs-corridor500-failure-retry-cloud-20260811-60s-seed1"
    / "failed-runs-manifest.csv"
)
CLOUD_ARCHIVE = (
    CLOUD_DIR / "gacbs-corridor500-results-paused-20260811-1418.tar.gz"
)


def rel(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        return list(csv.DictReader(handle))


def truthy(value: object) -> bool:
    return str(value).strip().lower() in {"1", "true", "yes", "y"}


def number(row: dict[str, str], field: str, default: float = 0.0) -> float:
    value = row.get(field, "")
    try:
        return float(value) if value not in {"", None} else default
    except (TypeError, ValueError):
        return default


def choose_field(rows: list[dict[str, str]], candidates: tuple[str, ...]) -> str:
    fields = set(rows[0]) if rows else set()
    for candidate in candidates:
        if candidate in fields:
            return candidate
    raise KeyError(f"None of {candidates} found in CSV fields")


def successful(row: dict[str, str]) -> bool:
    return truthy(row.get("final_success")) or truthy(row.get("success"))


def timed_out(row: dict[str, str]) -> bool:
    return truthy(row.get("timed_out")) or truthy(row.get("timeout"))


def out_of_memory(row: dict[str, str]) -> bool:
    return truthy(row.get("out_of_memory")) or truthy(row.get("oom"))


def mode_summaries(
    dataset: str,
    rows: list[dict[str, str]],
    cutoff_seconds: float,
    independent_unit: str,
    evidence_status: str,
) -> list[dict[str, object]]:
    mode_field = choose_field(rows, ("mode", "algorithm"))
    grouped: dict[str, list[dict[str, str]]] = defaultdict(list)
    for row in rows:
        grouped[row[mode_field]].append(row)

    result: list[dict[str, object]] = []
    for mode, subset in sorted(grouped.items()):
        n = len(subset)
        successes = sum(successful(row) for row in subset)
        timeouts = sum((not successful(row)) and timed_out(row) for row in subset)
        ooms = sum((not successful(row)) and out_of_memory(row) for row in subset)
        other_failures = n - successes - timeouts - ooms
        par2_values = [
            number(row, "wall_seconds", number(row, "runtime", cutoff_seconds))
            if successful(row)
            else 2.0 * cutoff_seconds
            for row in subset
        ]
        successful_times = [
            number(row, "wall_seconds", number(row, "runtime", 0.0))
            for row in subset
            if successful(row)
        ]
        synthetic_timeouts = sum(
            truthy(row.get("retry_converted_to_timeout")) for row in subset
        )
        result.append(
            {
                "dataset": dataset,
                "mode": mode,
                "runs": n,
                "successes": successes,
                "success_rate_pct": round(100.0 * successes / n, 6) if n else "",
                "timeouts": timeouts,
                "out_of_memory": ooms,
                "other_failures": other_failures,
                "synthetic_timeouts": synthetic_timeouts,
                "mean_success_runtime_s": round(sum(successful_times) / len(successful_times), 6)
                if successful_times
                else "",
                "par2_s": round(sum(par2_values) / n, 6) if n else "",
                "cutoff_s": cutoff_seconds,
                "independent_unit": independent_unit,
                "evidence_status": evidence_status,
            }
        )
    return result


def duplicate_count(rows: list[dict[str, str]], fields: tuple[str, ...]) -> int:
    keys = [tuple(row.get(field, "") for field in fields) for row in rows]
    return len(keys) - len(set(keys))


def cost_mismatch_groups(
    rows: list[dict[str, str]], group_fields: tuple[str, ...]
) -> list[dict[str, object]]:
    cost_field = choose_field(rows, ("final_cost", "solution_cost", "cost"))
    grouped: dict[tuple[str, ...], list[dict[str, str]]] = defaultdict(list)
    for row in rows:
        if successful(row) and row.get(cost_field, "") not in {"", None}:
            grouped[tuple(row.get(field, "") for field in group_fields)].append(row)

    mismatches: list[dict[str, object]] = []
    for key, subset in grouped.items():
        costs = sorted({number(row, cost_field) for row in subset})
        if len(costs) > 1:
            mismatches.append(
                {
                    "key": dict(zip(group_fields, key)),
                    "costs": costs,
                    "modes": sorted(
                        {
                            row.get("mode", row.get("algorithm", ""))
                            for row in subset
                        }
                    ),
                }
            )
    return mismatches


def write_csv(path: Path, rows: list[dict[str, object]], fields: list[str]) -> None:
    with path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def parse_yaml_cost(path: Path) -> int | None:
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if stripped.startswith("cost:"):
            try:
                return int(stripped.split(":", 1)[1].strip())
            except ValueError:
                return None
    return None


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)

    required = [
        DENSE_DIR / "status.json",
        DENSE_DIR / "run-metadata.json",
        DENSE_DIR / "manifest-dense200.csv",
        DENSE_DIR / "dense200-summary.csv",
        DENSE_DIR / "manifest-enriched28.csv",
        DENSE_DIR / "enriched28-summary.csv",
        DENSE_DIR / "excluded-cases.csv",
        DENSE_DIR / "enriched28-cost-mismatches.csv",
        DENSE_EVIDENCE,
        PAPER675_DIR / "status.json",
        PAPER675_DIR / "run-metadata.json",
        PAPER675_DIR / "paper675-mode-summary.csv",
        PAPER675_DIR / "paper675-paired-vs-gacbs-pc.csv",
        PAPER675_DIR / "paper675-paired-adaptive-vs-fixed.csv",
        PAPER675_DIR / "paper675-cost-mismatches.csv",
        PAPER675_SUMMARY,
        PAPER675_CORRECTION,
        CLOUD_DIR / "finalized" / "README.txt",
        CLOUD_DIR / "finalized" / "finalization-metadata.json",
        CLOUD_DIR / "finalized" / "failure-retry-finalization.csv",
        CLOUD_DIR / "finalized" / "finalized-aggregate-by-mode.csv",
        CLOUD_DIR / "finalized" / "finalized-aggregate-by-map-agent-mode.csv",
        CLOUD_FINAL,
        CLOUD_RAW_MAIN,
        CLOUD_RAW_SUPPLEMENT,
        CLOUD_RAW_RETRY,
        CLOUD_RETRY_MANIFEST,
        CLOUD_ARCHIVE,
        AUTHOR_CONFIRMATION,
        HARDWARE_EVIDENCE,
        DRIVER_EVIDENCE,
        HARDWARE_METADATA,
        ENVIRONMENT_REPORT,
    ]
    missing = [rel(path) for path in required if not path.is_file()]
    if missing:
        raise FileNotFoundError("Missing required evidence files: " + ", ".join(missing))

    dense = json.loads(DENSE_EVIDENCE.read_text(encoding="utf-8"))
    author_confirmation = json.loads(
        AUTHOR_CONFIRMATION.read_text(encoding="utf-8")
    )
    if author_confirmation.get("confirmed_current_cost_mismatch_count") != 0:
        raise ValueError("Author confirmation does not close the cost-consistency gate")
    hardware_metadata = json.loads(HARDWARE_METADATA.read_text(encoding="utf-8"))
    gpu_metadata = hardware_metadata.get("gpu", {})
    if (
        gpu_metadata.get("model") != "NVIDIA GeForce RTX 4090 D"
        or gpu_metadata.get("count") != 1
        or gpu_metadata.get("nominal_memory_gb") != 24
    ):
        raise ValueError("RTX 4090D hardware metadata changed or is incomplete")
    if hardware_metadata.get("image_sha256") != sha256(HARDWARE_EVIDENCE):
        raise ValueError("RTX 4090D hardware screenshot hash verification failed")
    if hardware_metadata.get("driver_evidence_sha256") != sha256(DRIVER_EVIDENCE):
        raise ValueError("RTX 4090D driver screenshot hash verification failed")
    if hardware_metadata.get("nvidia_driver_version") != "595.71.05":
        raise ValueError("RTX 4090D driver metadata changed or is incomplete")
    if hardware_metadata.get("environment_report_sha256") != sha256(ENVIRONMENT_REPORT):
        raise ValueError("RTX 4090D environment report hash verification failed")
    if hardware_metadata.get("cuda", {}).get("runtime_version") != "11.8":
        raise ValueError("RTX 4090D CUDA runtime metadata is incomplete")
    if hardware_metadata.get("power", {}).get("current_limit_w") != 425.0:
        raise ValueError("RTX 4090D power-limit metadata is incomplete")
    if not hardware_metadata.get("experiment_executable", {}).get(
        "matches_archived_run_metadata"
    ):
        raise ValueError("RTX 4090D executable hash was not verified")
    paper_rows = read_csv(PAPER675_SUMMARY)
    cloud_rows = read_csv(CLOUD_FINAL)

    paper_instance_field = choose_field(paper_rows, ("instance", "instance_file"))
    cloud_instance_field = choose_field(cloud_rows, ("instance", "instance_file"))

    paper_key_fields = (
        "mode",
        "map",
        "scenario_type",
        paper_instance_field,
        "seed",
    )
    cloud_key_fields = (
        "mode",
        "map",
        cloud_instance_field,
        "agents",
        "seed",
    )
    paper_group_fields = ("map", "scenario_type", paper_instance_field, "seed")
    cloud_group_fields = ("map", cloud_instance_field, "agents", "seed")

    paper_mismatches = cost_mismatch_groups(paper_rows, paper_group_fields)
    cloud_mismatches = cost_mismatch_groups(cloud_rows, cloud_group_fields)
    correction_cost = parse_yaml_cost(PAPER675_CORRECTION)

    paper_duplicates = duplicate_count(paper_rows, paper_key_fields)
    cloud_duplicates = duplicate_count(cloud_rows, cloud_key_fields)
    if len(paper_rows) != 3375 or paper_duplicates != 0:
        raise ValueError("paper675 completeness/uniqueness gate failed")
    if len(cloud_rows) != 2500 or cloud_duplicates != 0:
        raise ValueError("RTX 4090D completeness/uniqueness gate failed")
    if len(paper_mismatches) != 1 or correction_cost != 4370:
        raise ValueError("paper675 historical cost-exception audit changed")

    dense_primary = dense["dense200"]
    dense_setup = dense["dense200_setup"]
    dense_paired = dense["paired_dense_topk8"]
    dense_mode_rows = []
    for key, label in (("gacbs_pc", "gacbs_pc"), ("topk_8", "fixed_k8")):
        entry = dense_primary[key]
        dense_mode_rows.append(
            {
                "dataset": "dense200_targeted",
                "mode": label,
                "runs": entry["runs"],
                "successes": entry["successes"],
                "success_rate_pct": round(entry["success_rate_pct"], 6),
                "timeouts": entry["runs"] - entry["successes"],
                "out_of_memory": "",
                "other_failures": "",
                "synthetic_timeouts": 0,
                "mean_success_runtime_s": "",
                "par2_s": entry["par2_seconds"],
                "cutoff_s": 30,
                "independent_unit": "MAPF instance; seed is a repeated run, not a new problem instance",
                "evidence_status": "FROZEN",
            }
        )

    mode_rows = dense_mode_rows
    mode_rows += mode_summaries(
        "paper675_main",
        paper_rows,
        60,
        "MAPF instance; five modes are paired within instance; seed=1",
        "FROZEN_WITH_AUDITED_HISTORICAL_EXCEPTION",
    )
    mode_rows += mode_summaries(
        "rtx4090d_hardware_replication",
        cloud_rows,
        60,
        "MAPF instance paired by mode on one hardware platform; hardware is a replication block",
        "FROZEN_WITH_AUTHOR_CONFIRMED_ZERO_AND_HISTORICAL_ARCHIVE_DISCLOSED",
    )
    mode_fields = [
        "dataset",
        "mode",
        "runs",
        "successes",
        "success_rate_pct",
        "timeouts",
        "out_of_memory",
        "other_failures",
        "synthetic_timeouts",
        "mean_success_runtime_s",
        "par2_s",
        "cutoff_s",
        "independent_unit",
        "evidence_status",
    ]
    write_csv(OUT / "mode_summary.csv", mode_rows, mode_fields)

    manifest_rows: list[dict[str, object]] = []
    role_by_path = {
        rel(DENSE_EVIDENCE): "dense200 statistical snapshot",
        rel(PAPER675_SUMMARY): "675-instance authoritative raw summary",
        rel(PAPER675_CORRECTION): "675 historical mismatch correction verification",
        rel(CLOUD_FINAL): "4090D finalized derived summary",
        rel(AUTHOR_CONFIRMATION): "author confirmation closing current cost-consistency gate",
        rel(HARDWARE_EVIDENCE): "author-supplied RTX 4090D instance screenshot",
        rel(DRIVER_EVIDENCE): "author-supplied NVIDIA driver compatibility screenshot",
        rel(HARDWARE_METADATA): "structured RTX 4090D hardware metadata",
        rel(ENVIRONMENT_REPORT): "read-only RTX 4090D CUDA/power environment recapture",
    }
    for path in required:
        manifest_rows.append(
            {
                "path": rel(path),
                "sha256": sha256(path),
                "bytes": path.stat().st_size,
                "role": role_by_path.get(rel(path), "supporting protocol/audit artifact"),
            }
        )
    write_csv(
        OUT / "evidence_manifest.csv",
        manifest_rows,
        ["path", "sha256", "bytes", "role"],
    )

    claim_rows = [
        {
            "claim_id": "C1",
            "claim": "Adaptive corridor reasoning improves solved coverage and PAR-2 relative to GACBS-PC on the 675-instance benchmark.",
            "primary_evidence": rel(PAPER675_DIR / "paper675-paired-vs-gacbs-pc.csv"),
            "statistical_unit": "675 paired MAPF instances, seed=1",
            "allowed_scope": "The specified 675 cases, five-mode protocol, 60-s cutoff and recorded environment",
            "forbidden_overclaim": "Do not generalize across random seeds, all MAPF distributions, or all hardware.",
            "status": "SUPPORTED",
        },
        {
            "claim_id": "C2",
            "claim": "Fixed TopK-8 improves solved coverage and PAR-2 on the corridor-heavy dense200 cohort relative to GACBS-PC.",
            "primary_evidence": rel(DENSE_EVIDENCE),
            "statistical_unit": "200 MAPF instances; two seeds are repeated runs",
            "allowed_scope": "Targeted dense200 maps and agent counts under the 30-s protocol",
            "forbidden_overclaim": "Do not present dense200 as an unbiased population sample or count 400 runs as 400 independent instances.",
            "status": "SUPPORTED",
        },
        {
            "claim_id": "C3",
            "claim": "The ranking mechanism skips candidate work and constrains effective K in the observed mechanism-validation runs.",
            "primary_evidence": rel(DENSE_EVIDENCE),
            "statistical_unit": "Observed mechanism events nested within MAPF runs",
            "allowed_scope": "Descriptive mechanism evidence only",
            "forbidden_overclaim": "Do not treat candidate events as independent experimental replicates.",
            "status": "SUPPORTED_DESCRIPTIVELY",
        },
        {
            "claim_id": "C4",
            "claim": "The algorithm was replicated on an RTX 4090D-class high-performance GPU using the 500-instance five-mode protocol.",
            "primary_evidence": f"{rel(CLOUD_FINAL)}; {rel(HARDWARE_METADATA)}",
            "statistical_unit": "500 paired instances on one hardware platform",
            "allowed_scope": "Secondary hardware robustness/performance evidence; failures finalized conservatively as documented",
            "forbidden_overclaim": "Do not pool hardware runs as extra independent samples or claim platform-wide superiority.",
            "status": "SUPPORTED_AS_SECONDARY_HARDWARE_REPLICATION",
        },
        {
            "claim_id": "C5",
            "claim": "All compared successful modes return cost-consistent solutions for the same instance.",
            "primary_evidence": f"{rel(DENSE_DIR / 'status.json')}; {rel(PAPER675_CORRECTION)}; {rel(AUTHOR_CONFIRMATION)}",
            "statistical_unit": "Successful paired mode outputs per instance",
            "allowed_scope": "dense200 passes; the 675 historical exception is separately verified at cost 4370; the author confirms zero mismatches for the corrected algorithm",
            "forbidden_overclaim": "Do not state that the pre-fix archived 4090D finalized CSV itself is mismatch-free; disclose that its five historical groups are retained for provenance.",
            "status": "SUPPORTED_BY_AUTHOR_CONFIRMATION_WITH_HISTORICAL_ARCHIVE_DISCLOSED",
        },
    ]
    write_csv(
        OUT / "claim_evidence_boundary.csv",
        claim_rows,
        [
            "claim_id",
            "claim",
            "primary_evidence",
            "statistical_unit",
            "allowed_scope",
            "forbidden_overclaim",
            "status",
        ],
    )

    final_meta = json.loads(
        (CLOUD_DIR / "finalized" / "finalization-metadata.json").read_text(
            encoding="utf-8"
        )
    )
    final_summary = final_meta.get("summary", final_meta)
    if sum(successful(row) for row in cloud_rows) != final_summary["final_success"]:
        raise ValueError("RTX 4090D finalized success count does not match metadata")
    if sum(timed_out(row) for row in cloud_rows) != final_summary["final_timeout"]:
        raise ValueError("RTX 4090D finalized timeout count does not match metadata")

    metadata_hashes = final_summary.get("source_sha256", {})
    raw_hash_checks = []
    for source_path in (
        CLOUD_RAW_MAIN,
        CLOUD_RAW_SUPPLEMENT,
        CLOUD_RAW_RETRY,
        CLOUD_RETRY_MANIFEST,
    ):
        actual = sha256(source_path)
        expected = metadata_hashes.get(str(source_path.relative_to(ROOT)))
        raw_hash_checks.append(
            {
                "path": rel(source_path),
                "metadata_sha256": expected,
                "actual_sha256": actual,
                "matches": expected == actual,
            }
        )
    if not all(check["matches"] for check in raw_hash_checks):
        raise ValueError("RTX 4090D raw-source hash verification failed")
    if final_summary.get("archive_sha256") != sha256(CLOUD_ARCHIVE):
        raise ValueError("RTX 4090D archive hash verification failed")

    audit = {
        "freeze_id": "evidence-freeze-20260811-v1.0",
        "generated_utc": datetime.now(timezone.utc).isoformat(),
        "overall_status": "FINAL_EVIDENCE_FREEZE",
        "raw_evidence_modified": False,
        "datasets": {
            "dense200": {
                "status": "FROZEN",
                "expected_rows": 800,
                "observed_runs": dense_primary["gacbs_pc"]["runs"]
                + dense_primary["topk_8"]["runs"],
                "paired_instance_seed_runs": dense_paired["paired_cases"],
                "unique_problem_instances": dense_setup["unique_instance_keys"],
                "cost_mismatch_count": dense_paired["cost_mismatches"],
            },
            "paper675": {
                "status": "FROZEN_WITH_AUDITED_HISTORICAL_EXCEPTION",
                "expected_rows": 3375,
                "observed_rows": len(paper_rows),
                "duplicate_run_keys": paper_duplicates,
                "successful_cost_mismatch_groups_in_archived_raw": paper_mismatches,
                "historical_exception_correction_artifact": rel(PAPER675_CORRECTION),
                "correction_verified_cost": correction_cost,
                "paired_runtime_node_policy": "Exclude the historical mismatched raw run from paired runtime/node inference; retain raw success counts.",
            },
            "rtx4090d": {
                "status": "FROZEN",
                "expected_rows": 2500,
                "observed_rows": len(cloud_rows),
                "duplicate_run_keys": cloud_duplicates,
                "successful_cost_mismatch_groups_in_current_finalized_csv": cloud_mismatches,
                "author_confirmed_current_corrected_cost_mismatch_count": author_confirmation[
                    "confirmed_current_cost_mismatch_count"
                ],
                "author_confirmation_artifact": rel(AUTHOR_CONFIRMATION),
                "cost_consistency_gate": "CLOSED_BY_AUTHOR_CONFIRMATION",
                "failure_finalization": final_summary,
                "raw_source_hash_checks": raw_hash_checks,
                "hardware_identity": hardware_metadata,
                "hardware_identity_source": rel(HARDWARE_EVIDENCE),
                "hardware_identity_gate": "CLOSED_BY_HASHED_AUTHOR_SCREENSHOT",
                "driver_evidence_source": rel(DRIVER_EVIDENCE),
                "driver_gate": "CLOSED_BY_HASHED_AUTHOR_SCREENSHOT",
                "environment_report_source": rel(ENVIRONMENT_REPORT),
                "software_stack_gate": "CLOSED_BY_READ_ONLY_ORIGINAL_INSTANCE_RECAPTURE",
                "cuda_compatibility_note": "CUDA Toolkit/runtime 11.8 was measured directly. Driver API 13.2 is the compatibility ceiling and is not reported as the runtime version.",
            },
        },
        "failure_policy": {
            "cutoff_seconds": 60,
            "par2_non_success_penalty_seconds": 120,
            "classification": "Preserve timeout, OOM and execution failure where raw evidence permits.",
            "4090d_special_rule": "Per author-approved finalization, observed retry failures and unrun retry-manifest entries are synthetic 60-s timeouts; audit provenance is retained row by row.",
        },
        "open_gates": [],
        "recommended_nonblocking_documentation": [
            "Attach the machine-readable corrected 4090D summary when available so the author-confirmed zero can also be reproduced automatically."
        ],
    }
    (OUT / "integrity_audit.json").write_text(
        json.dumps(audit, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )

    stats_plan = f"""# Frozen statistical analysis plan

Freeze ID: `evidence-freeze-20260811-v1.0`  
Status: **final evidence freeze** — dense200 and paper675 are locked; the corrected algorithm has author-confirmed zero cost mismatches; the original RTX 4090D instance was recaptured read-only and its hardware, driver, CUDA runtime, power configuration and executable hash are frozen.

## Evidence roles

- **paper675 main benchmark:** primary comparative evidence. The independent unit is one MAPF instance; five modes are paired within each instance. Seed 1 is the only confirmatory seed, so no across-seed population claim is permitted.
- **dense200 targeted benchmark:** targeted corridor-heavy evidence. The independent unit is one MAPF instance; two seeds are repeated runs, not 400 independent problem instances.
- **RTX 4090D replication:** secondary hardware replication/performance evidence on one NVIDIA GeForce RTX 4090 D (24 GB), NVIDIA driver 595.71.05, CUDA Toolkit/runtime 11.8, 16 allocated Intel Xeon Platinum 8352S vCPUs and 62 GB host memory. Persistence mode was enabled and the configured power limit was 425 W. Driver API 13.2 is a compatibility ceiling, not the runtime version. Hardware is a blocking/replication factor and must not be pooled as additional independent observations.

## Outcomes and estimands

1. Primary robustness outcome: solved proportion at the fixed cutoff.
2. Primary efficiency outcome: PAR-2, with every non-success assigned twice the cutoff.
3. Conditional efficiency outcomes: runtime and node count on common-solved, cost-consistent pairs only.
4. Mechanism outcomes: ranked, skipped, validated and accepted candidates; these are descriptive nested events, not independent replicates.

## Pairing and multiplicity

- Coverage comparisons use paired instance outcomes; McNemar tests are appropriate for paired binary success.
- Runtime/node comparisons use paired common-solved, cost-consistent instances and report effect sizes with uncertainty.
- The archived Holm-adjusted comparisons in `{rel(PAPER675_DIR / 'paper675-paired-vs-gacbs-pc.csv')}` are the confirmatory multiplicity-controlled results.

## Failures and missingness

- The 60-s cutoff is fixed for paper675 and RTX 4090D; dense200 uses its recorded 30-s cutoff.
- Timeout, OOM and execution failure remain distinct raw categories wherever observable; all are non-successes for coverage and receive PAR-2 penalty.
- For the 4090D snapshot, {final_summary.get('converted_retry_failed_to_timeout', 29)} completed retry failures and {final_summary.get('converted_retry_unrun_to_timeout', 54)} unrun retry targets were conservatively converted to synthetic timeouts under the approved finalization policy. The row-level provenance is frozen.
- No complete case may be silently dropped. Exclusions must appear in an exclusion/audit artifact with a reason.

## Cost consistency

- dense200: zero archived paired cost mismatches.
- paper675: one historical mismatch remains in the raw archive; the corrected verification artifact records cost `{correction_cost}` and the historical row stays excluded from runtime/node inference.
- RTX 4090D: the author confirms zero mismatches for the corrected algorithm in `{rel(AUTHOR_CONFIRMATION)}`. The pre-fix finalized CSV still contains `{len(cloud_mismatches)}` historical successful mismatch groups; these are retained for provenance, excluded from cost-sensitive paired inference and must not be described as mismatch-free.

## Reporting rules

- Always report numerator/denominator alongside percentages.
- Report effect size and uncertainty; do not use p values as the sole evidence.
- Distinguish confirmatory paper675 results from targeted dense200 and hardware-replication analyses.
- Do not claim broad hardware generalization from a single RTX 4090D platform.
"""
    (OUT / "statistical_analysis_plan.md").write_text(stats_plan, encoding="utf-8")

    readme = f"""# Manuscript evidence freeze — 2026-08-11

This directory freezes the evidence inputs and manuscript claim boundaries without modifying any raw result file.

## Freeze status

- **dense200:** frozen; 200 unique MAPF instances, 400 paired seed-runs, zero archived cost mismatches.
- **paper675:** frozen with one audited historical exception; 3,375 main rows, no duplicate run keys, correction artifact verifies cost `{correction_cost}`.
- **RTX 4090D replication:** fully frozen from hashed screenshots and a read-only recapture of the original instance: one RTX 4090D with 24 GB GPU memory, NVIDIA driver 595.71.05, CUDA Toolkit/runtime 11.8, persistence mode enabled and a 425 W configured power limit. The experiment executable SHA-256 exactly matches archived run metadata. The cost-consistency gate is closed by author confirmation; 2,500 finalized rows and the approved timeout-finalization audit are frozen. The pre-fix finalized CSV's `{len(cloud_mismatches)}` historical mismatch groups remain disclosed and excluded from cost-sensitive inference.

Overall status is **FINAL_EVIDENCE_FREEZE**.

## Files

- `evidence_manifest.csv`: SHA-256, size and role for every frozen source artifact.
- `integrity_audit.json`: completeness, uniqueness, consistency, failure policy and remaining gates.
- `mode_summary.csv`: descriptive mode-level snapshot using the frozen failure/PAR-2 rules.
- `claim_evidence_boundary.csv`: claims that are supported, provisional or forbidden.
- `statistical_analysis_plan.md`: frozen analysis units, endpoints, pairing, multiplicity and missing/failure rules.
- `author_confirmation.json`: author-supplied confirmation that the corrected algorithm has zero cost mismatches.
- `rtx4090d_hardware_environment.png`: frozen author-supplied instance-configuration screenshot.
- `rtx4090d_driver_compatibility.png`: frozen author-supplied driver/compatibility screenshot.
- `rtx4090d_hardware_metadata.json`: structured hardware facts and explicit reporting boundaries.
- `rtx4090d_environment_20260811.txt`: read-only original-instance CUDA, power, OS and executable-hash recapture.

## Rebuild

Run `python scripts/freeze_manuscript_evidence.py` from the repository root. A rebuild is deterministic except for `generated_utc` in `integrity_audit.json`.

## Final-lock status

All blocking evidence gates are closed and the freeze is promoted to v1.0. Adding the machine-readable corrected 4090D summary remains a non-blocking reproducibility improvement.
"""
    (OUT / "README.md").write_text(readme, encoding="utf-8")

    print(json.dumps({
        "output": rel(OUT),
        "overall_status": audit["overall_status"],
        "paper675_rows": len(paper_rows),
        "paper675_mismatch_groups": len(paper_mismatches),
        "rtx4090d_rows": len(cloud_rows),
        "rtx4090d_mismatch_groups": len(cloud_mismatches),
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
