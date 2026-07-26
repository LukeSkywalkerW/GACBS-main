This repository is the implementation of the paper "GPU-Accelerated Conflict-Based Search for Multi-Agent Embodied Intelligence"

The dependency includes:
- yaml-cpp
- CUDA
- Boost
- PkgConfig
- `D:/projects/libMultiRobotPlanning-main` for the libMultiRobotPlanning baselines
- `D:/projects/CBSH2-RTC-main` for the CBSH2-RTC baselines

## Dataset
The full dataset can be downloaded [here](https://hkustconnect-my.sharepoint.com/:f:/g/personal/mtangag_connect_ust_hk/Eh7x34sU879InscggwkgVgsBEaqy8tkuhqILlcao9_HM7A?e=8KdjAc)

A small dataset is given in ./dataset_sample
## Compile
To build the project, using the following instructions
```shell
mkdir build
cd build
cmake -DGRID_DIM=<gridDim>  -DBLOCK_DIM=<blockDim> ..
make
```
We needs to specifiy the gridDim and the blockDim, use the following instructions in place of the third instruction
```
cmake -DGRID_DIM=8  -DBLOCK_DIM=512 ..
```

## Execute
The executable is generated in `./build/main`

To run the executable, the input file path and the output file path should be given.

**Go to the root directory of the repository.**

Use the following instruction to run the executable.
```
./build/main -i <input_file> -o <output_file>
```
For example
```
./build/main -i dataset_sample/room-64-64-8/10-0.yaml -o output.yaml
```

On Windows, the helper script configures, builds, and runs a sample:
```powershell
.\deploy_local.ps1 -Fresh -Algorithm gacbs
```

The executable supports these algorithms:
- `gacbs`: GPU-accelerated CBS from this project.
- `cbs`: libMultiRobotPlanning Conflict-Based Search baseline.
- `ecbs`: libMultiRobotPlanning Enhanced CBS baseline.
- `cbs_ta`: libMultiRobotPlanning CBS with optimal task assignment.
- `ecbs_ta`: libMultiRobotPlanning ECBS with optimal task assignment.
- `sipp`: prioritized planning using SIPP.
- `simple_cbs`: the small in-repository CPU CBS adapter.
- `cbsh2`: CBSH2-RTC from `D:/projects/CBSH2-RTC-main` with the original default RTC settings.
- `cbsh2_sipp`: CBSH2-RTC with SIPP as its low-level single-agent solver.
- `cbsh2_basic`: the basic CBS configuration from the CBSH2-RTC codebase.

Examples:
```powershell
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-cbs.yaml -a cbs
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-ecbs.yaml -a ecbs -w 1.5
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-sipp.yaml -a sipp
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-cbsh2.yaml -a cbsh2
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-cbsh2-sipp.yaml -a cbsh2_sipp
```

### GACBS baseline diagnostics

To collect the first-stage, non-invasive GACBS diagnostics without changing
the normal solution YAML schema, pass a separate output path:

```powershell
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output.yaml -a gacbs --gacbs-seed 1 --gacbs-time-limit 60 --gacbs-diagnostics gacbs-diagnostics.yaml
```

The diagnostics file records high-level CT expansion, conflict and split
counts, low-level replanning outcomes, and cumulative constraint-pool usage.
It is also written when planning is unsuccessful.
`replan_node_pool_entries_*` measures allocated low-level node-pool entries,
not the strict number of node expansions; constraint-pool counts likewise
include entries copied from parent CT nodes.

The `state_audit` section is a post-search, read-only audit of every
materialized CT node. It groups nodes with a dual 64-bit constraint fingerprint
and then compares every candidate pair atom by atom, so a hash match alone is
never reported as a duplicate. The audit does not prune or alter the returned
solution; use normal runs without `--gacbs-diagnostics` for timing benchmarks.

`--gacbs-seed` controls the GPU low-level-search seed (default `1`) and records
it in the diagnostics. GPU block scheduling can still make two runs with the
same seed follow different but valid search trajectories, so paper experiments
should use repeated runs and report aggregate statistics. `--gacbs-time-limit`
is a soft limit checked at host/GPU batch boundaries; a diagnostic output
records both the configured limit and a timeout outcome. It is not a
pre-emptive watchdog for a single long GPU kernel.

To audit every bundled room-map case with uniform seed and timeout, run:

```powershell
.\scripts\run_gacbs_audit_batch.ps1 -TimeLimitSeconds 60 -Seed 1 -Repetitions 3
```

For a longer run on only the difficult bundled instances, select agent counts
explicitly:

```powershell
.\scripts\run_gacbs_audit_batch.ps1 -TimeLimitSeconds 180 -Seed 1 -AgentCounts 13,16,19,22,25,28
```

CBSH2-RTC options can be overridden at runtime:
```powershell
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-cbsh2-cg.yaml -a cbsh2 --cbsh2-heuristics CG
.\build\Release\main.exe -i dataset_sample\room-64-64-8\10-0.yaml -o output-cbsh2-basic-like.yaml -a cbsh2 --cbsh2-heuristics Zero --cbsh2-rectangle None --cbsh2-corridor None --cbsh2-target-reasoning false --cbsh2-bypass false
.\deploy_local.ps1 -Algorithm cbsh2 -ExtraArgs "--cbsh2-heuristics","DG","--cbsh2-rectangle","RM"
```

Supported CBSH2-RTC option values:
- `--cbsh2-heuristics`: `Zero`, `CG`, `DG`, `WDG`
- `--cbsh2-rectangle`: `None`, `R`, `RM`, `GR`, `Disjoint`
- `--cbsh2-corridor`: `None`, `C`, `PC`, `STC`, `GC`, `Disjoint`
- Boolean switches: `--cbsh2-sipp`, `--cbsh2-prioritize-conflicts`, `--cbsh2-bypass`, `--cbsh2-disjoint-splitting`, `--cbsh2-mutex-reasoning`, `--cbsh2-target-reasoning`

For `cbs_ta` and `ecbs_ta`, an input agent can provide `potentialGoals`.
If only `goal` is present, that single goal is used as the only potential goal.

In the file name "x-y.yaml", 'x' is the agent number and y is the instance id.
