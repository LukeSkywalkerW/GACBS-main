#!/usr/bin/env python3
import argparse, csv, json, os
from pathlib import Path

p = argparse.ArgumentParser()
p.add_argument("directory", type=Path)
p.add_argument("--base-count", type=int, default=0)
a = p.parse_args()
status_path = a.directory / "status.json"
summary_path = a.directory / "summary.csv"
status = json.loads(status_path.read_text(encoding="utf-8")) if status_path.exists() else {}
rows = []
if summary_path.exists():
    with summary_path.open(encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            rows.append(row)

def truth(v): return str(v).strip().lower() == "true"
walls = []
success = timeout = failed = 0
for row in rows:
    ok, to = truth(row.get("final_success")), truth(row.get("timed_out"))
    success += ok
    timeout += to
    failed += not ok and not to
    try: walls.append(float(row.get("wall_seconds", "")))
    except Exception: pass

out = {
    "directory": str(a.directory),
    "status": status,
    "rows": len(rows),
    "combined_rows": a.base_count + len(rows),
    "success": success,
    "timeout": timeout,
    "failed": failed,
    "wall_sample_count": len(walls),
    "wall_mean": sum(walls) / len(walls) if walls else None,
    "wall_sum": sum(walls),
    "status_mtime": status_path.stat().st_mtime if status_path.exists() else None,
    "summary_mtime": summary_path.stat().st_mtime if summary_path.exists() else None,
}
print(json.dumps(out, ensure_ascii=False))
