#!/usr/bin/env python3
"""Create an auditable finalized view of a paused cloud experiment.

Raw result directories are read-only inputs.  Failed retry attempts and
manifest entries that were never retried are classified as synthetic
timeouts, while an observed retry success replaces the original failure.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path


KEY_FIELDS = ("scenario_block", "mode", "map", "instance", "repetition", "seed")
EXTRA_FIELDS = (
    "finalization_policy",
    "finalization_source",
    "retry_attempted",
    "retry_completed",
    "retry_outcome_raw",
    "retry_converted_to_timeout",
    "retry_wall_seconds",
    "retry_exit_code",
    "retry_final_success",
    "retry_timed_out",
    "retry_out_of_memory",
    "retry_diagnostics_file",
    "original_final_success",
    "original_timed_out",
    "original_exit_code",
    "original_wall_seconds",
    "original_out_of_memory",
    "original_diagnostics_file",
)


def truth(value: object) -> bool:
    return str(value).strip().lower() in {"true", "1", "yes"}


def read_csv(path: Path) -> tuple[list[str], list[dict[str, str]]]:
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        return list(reader.fieldnames or []), list(reader)


def write_csv(path: Path, fields: list[str], rows: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def key(row: dict[str, str]) -> tuple[str, ...]:
    return tuple(str(row.get(field, "")).strip() for field in KEY_FIELDS)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def outcome(row: dict[str, str]) -> str:
    if truth(row.get("final_success")):
        return "success"
    if truth(row.get("timed_out")):
        return "timeout"
    return "failed"


def numeric(value: object, default: float = 0.0) -> float:
    try:
        return float(str(value).strip())
    except (TypeError, ValueError):
        return default


def retry_audit_fields() -> list[str]:
    return [
        *KEY_FIELDS,
        "agents",
        "original_source",
        "original_outcome",
        "original_exit_code",
        "original_wall_seconds",
        "original_out_of_memory",
        "retry_completed",
        "retry_outcome_raw",
        "retry_exit_code",
        "retry_wall_seconds",
        "retry_out_of_memory",
        "retry_final_cost",
        "final_outcome",
        "converted_to_timeout",
        "finalization_source",
        "reason",
    ]


def aggregate(rows: list[dict[str, object]], group_fields: tuple[str, ...], time_limit: float) -> list[dict[str, object]]:
    groups: dict[tuple[str, ...], list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        groups[tuple(str(row.get(f, "")) for f in group_fields)].append(row)
    output: list[dict[str, object]] = []
    for group_key in sorted(groups):
        current = groups[group_key]
        success = [r for r in current if truth(r.get("final_success"))]
        timeout = [r for r in current if truth(r.get("timed_out"))]
        failed = [r for r in current if not truth(r.get("final_success")) and not truth(r.get("timed_out"))]
        success_times = [numeric(r.get("wall_seconds")) for r in success]
        par2_values = [numeric(r.get("wall_seconds")) if truth(r.get("final_success")) else 2 * time_limit for r in current]
        record: dict[str, object] = {field: value for field, value in zip(group_fields, group_key)}
        record.update(
            completed=len(current),
            success=len(success),
            timeout=len(timeout),
            failed=len(failed),
            success_rate=len(success) / len(current) if current else 0.0,
            successful_wall_seconds_mean=(sum(success_times) / len(success_times) if success_times else ""),
            par2_mean=(sum(par2_values) / len(par2_values) if par2_values else ""),
        )
        output.append(record)
    return output


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-root", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--time-limit", type=float, default=60.0)
    args = parser.parse_args()

    original_dir = args.raw_root / "gacbs-corridor500-five-mode-cloud-20260809-60s-seed1"
    supplement_dir = args.raw_root / "gacbs-corridor500-five-mode-supplement500-cloud-20260811-60s-seed1"
    retry_dir = args.raw_root / "gacbs-corridor500-failure-retry-cloud-20260811-60s-seed1"
    original_csv = original_dir / "summary.csv"
    supplement_csv = supplement_dir / "summary.csv"
    retry_csv = retry_dir / "summary.csv"
    manifest_csv = retry_dir / "failed-runs-manifest.csv"

    original_fields, original_rows = read_csv(original_csv)
    supplement_fields, supplement_rows = read_csv(supplement_csv)
    retry_fields, retry_rows = read_csv(retry_csv)
    _, manifest_rows = read_csv(manifest_csv)
    if original_fields != supplement_fields:
        raise RuntimeError("Original and supplement summary schemas differ")
    base_rows = original_rows + supplement_rows
    if len(original_rows) != 2000 or len(supplement_rows) != 500 or len(base_rows) != 2500:
        raise RuntimeError(f"Expected 2000+500 base rows, got {len(original_rows)}+{len(supplement_rows)}")

    base_by_key = {key(row): row for row in base_rows}
    if len(base_by_key) != 2500:
        raise RuntimeError("Base result keys are not unique")
    base_failures = {k: row for k, row in base_by_key.items() if outcome(row) == "failed"}
    manifest_by_key = {key(row): row for row in manifest_rows}
    retry_by_key = {key(row): row for row in retry_rows}
    if len(base_failures) != 93 or len(manifest_by_key) != 93:
        raise RuntimeError(f"Expected 93 base failures and manifest rows, got {len(base_failures)} and {len(manifest_by_key)}")
    if set(base_failures) != set(manifest_by_key):
        raise RuntimeError("Failure manifest does not exactly match the 93 base failures")
    if len(retry_by_key) != len(retry_rows) or not set(retry_by_key).issubset(manifest_by_key):
        raise RuntimeError("Retry rows are duplicated or contain keys outside the manifest")

    final_rows: list[dict[str, object]] = []
    audit_rows: list[dict[str, object]] = []
    counts = defaultdict(int)
    common_retry_fields = set(original_fields).intersection(retry_fields)
    for source_row in base_rows:
        current_key = key(source_row)
        final_row: dict[str, object] = dict(source_row)
        final_row.update({field: "" for field in EXTRA_FIELDS})
        final_row.update(
            finalization_policy="paused_retry_failures_and_unrun_as_timeout",
            finalization_source="source_main",
            retry_attempted="false",
            retry_completed="false",
            retry_converted_to_timeout="false",
            original_final_success=source_row.get("final_success", ""),
            original_timed_out=source_row.get("timed_out", ""),
            original_exit_code=source_row.get("exit_code", ""),
            original_wall_seconds=source_row.get("wall_seconds", ""),
            original_out_of_memory=source_row.get("out_of_memory", ""),
            original_diagnostics_file=source_row.get("diagnostics_file", ""),
        )
        if current_key not in base_failures:
            counts[f"source_{outcome(source_row)}"] += 1
            final_rows.append(final_row)
            continue

        retry = retry_by_key.get(current_key)
        retry_raw_outcome = outcome(retry) if retry else "not_run"
        final_source = ""
        converted = False
        reason = ""
        if retry and retry_raw_outcome == "success":
            for field in common_retry_fields:
                value = retry.get(field, "")
                if value != "":
                    final_row[field] = value
            final_source = "retry_success"
            reason = "Observed retry success replaces the original non-timeout failure."
        elif retry and retry_raw_outcome == "timeout":
            for field in common_retry_fields:
                value = retry.get(field, "")
                if value != "":
                    final_row[field] = value
            final_source = "retry_timeout"
            reason = "Observed retry timeout is retained as a timeout."
        else:
            converted = True
            final_source = "retry_failed_as_timeout" if retry else "retry_unrun_as_timeout"
            final_row.update(
                final_success="false",
                timed_out="true",
                exit_code="124",
                wall_seconds=f"{args.time_limit:.6f}",
                out_of_memory="false",
                out_of_memory_source="none",
                out_of_memory_stage="none",
                final_cost="-1",
                final_makespan="-1",
                termination="timeout_by_finalization",
            )
            reason = (
                "Retry completed without success or timeout; classified as a synthetic timeout by user policy."
                if retry
                else "Retry was not run before the cloud pause; classified as a synthetic timeout by user policy."
            )
        final_row.update(
            finalization_source=final_source,
            retry_attempted="true" if retry else "false",
            retry_completed="true" if retry else "false",
            retry_outcome_raw=retry_raw_outcome,
            retry_converted_to_timeout=str(converted).lower(),
            retry_wall_seconds=(retry.get("wall_seconds", "") if retry else ""),
            retry_exit_code=(retry.get("exit_code", "") if retry else ""),
            retry_final_success=(retry.get("final_success", "") if retry else ""),
            retry_timed_out=(retry.get("timed_out", "") if retry else ""),
            retry_out_of_memory=(retry.get("out_of_memory", "") if retry else ""),
            retry_diagnostics_file=(retry.get("diagnostics_file", "") if retry else ""),
        )
        counts[final_source] += 1
        audit_rows.append(
            {
                **{field: source_row.get(field, "") for field in KEY_FIELDS},
                "agents": source_row.get("agents", ""),
                "original_source": manifest_by_key[current_key].get("original_source", ""),
                "original_outcome": outcome(source_row),
                "original_exit_code": source_row.get("exit_code", ""),
                "original_wall_seconds": source_row.get("wall_seconds", ""),
                "original_out_of_memory": source_row.get("out_of_memory", ""),
                "retry_completed": "true" if retry else "false",
                "retry_outcome_raw": retry_raw_outcome,
                "retry_exit_code": retry.get("exit_code", "") if retry else "",
                "retry_wall_seconds": retry.get("wall_seconds", "") if retry else "",
                "retry_out_of_memory": retry.get("out_of_memory", "") if retry else "",
                "retry_final_cost": retry.get("final_cost", "") if retry else "",
                "final_outcome": outcome(final_row),
                "converted_to_timeout": str(converted).lower(),
                "finalization_source": final_source,
                "reason": reason,
            }
        )
        final_rows.append(final_row)

    final_success = sum(outcome(row) == "success" for row in final_rows)
    final_timeout = sum(outcome(row) == "timeout" for row in final_rows)
    final_failed = sum(outcome(row) == "failed" for row in final_rows)
    if (len(final_rows), len(audit_rows), final_success, final_timeout, final_failed) != (2500, 93, 608, 1892, 0):
        raise RuntimeError(
            "Unexpected finalized counts: "
            f"rows={len(final_rows)} audit={len(audit_rows)} success={final_success} "
            f"timeout={final_timeout} failed={final_failed}"
        )

    args.output.mkdir(parents=True, exist_ok=True)
    final_fields = original_fields + [field for field in EXTRA_FIELDS if field not in original_fields]
    write_csv(args.output / "cloud-finalized-summary.csv", final_fields, final_rows)
    write_csv(args.output / "failure-retry-finalization.csv", retry_audit_fields(), audit_rows)

    mode_rows = aggregate(final_rows, ("mode",), args.time_limit)
    map_agent_mode_rows = aggregate(final_rows, ("map", "agents", "mode"), args.time_limit)
    aggregate_fields = [
        "mode", "completed", "success", "timeout", "failed", "success_rate",
        "successful_wall_seconds_mean", "par2_mean",
    ]
    write_csv(args.output / "finalized-aggregate-by-mode.csv", aggregate_fields, mode_rows)
    map_fields = [
        "map", "agents", "mode", "completed", "success", "timeout", "failed",
        "success_rate", "successful_wall_seconds_mean", "par2_mean",
    ]
    write_csv(args.output / "finalized-aggregate-by-map-agent-mode.csv", map_fields, map_agent_mode_rows)

    metadata = {
        "created_at": datetime.now(timezone.utc).astimezone().isoformat(),
        "policy": "Observed retry successes replace original failures. Observed retry timeouts remain timeouts. Retry failures and unrun manifest entries are synthetic timeouts at the 60-second limit.",
        "raw_inputs_are_unchanged": True,
        "base_rows": len(base_rows),
        "base_success": sum(outcome(row) == "success" for row in base_rows),
        "base_timeout": sum(outcome(row) == "timeout" for row in base_rows),
        "base_failure": len(base_failures),
        "retry_planned": len(manifest_rows),
        "retry_completed": len(retry_rows),
        "retry_success": sum(outcome(row) == "success" for row in retry_rows),
        "retry_timeout": sum(outcome(row) == "timeout" for row in retry_rows),
        "retry_failed": sum(outcome(row) == "failed" for row in retry_rows),
        "retry_unrun": len(manifest_rows) - len(retry_rows),
        "converted_retry_failed_to_timeout": counts["retry_failed_as_timeout"],
        "converted_retry_unrun_to_timeout": counts["retry_unrun_as_timeout"],
        "final_rows": len(final_rows),
        "final_success": final_success,
        "final_timeout": final_timeout,
        "final_failed": final_failed,
        "time_limit_seconds": args.time_limit,
        "source_sha256": {
            str(original_csv): sha256(original_csv),
            str(supplement_csv): sha256(supplement_csv),
            str(retry_csv): sha256(retry_csv),
            str(manifest_csv): sha256(manifest_csv),
        },
        "archive": str(args.archive) if args.archive else "",
        "archive_sha256": sha256(args.archive) if args.archive and args.archive.exists() else "",
    }
    (args.output / "finalization-metadata.json").write_text(
        json.dumps(metadata, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    readme = """GACBS cloud paused result snapshot\n\nRaw data are preserved under ../raw and are not edited.\ncloud-finalized-summary.csv is a policy-derived 2500-row view.\nObserved retry success is retained. Observed retry timeout is retained.\nA retry that failed again, and a manifest entry not retried before pause, is saved as a synthetic 60-second timeout.\nfailure-retry-finalization.csv records all 93 original failures and the exact conversion reason.\nSynthetic timeout rows are not measured 60-second executions; use the audit table when reporting methodology.\n"""
    (args.output / "README.txt").write_text(readme, encoding="utf-8")
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
