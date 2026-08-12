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

### Moving AI benchmark suite

`dataset_sample/movingai/raw` contains the official Moving AI MAPF files for
five complementary map types: `maze-32-32-2`, `random-32-32-20`,
`room-64-64-16`, `warehouse-10-20-10-2-1`, and `den312d`.  Both `even` and
`random` task distributions are included.  `dataset_sample/movingai/cases`
contains 1,250 ready-to-run YAML instances: 25 official scenarios for every
map/type pair and 4, 8, 12, 16, and 20 agents per scenario.

The generated YAML retains source map, scenario type, source scenario file,
and scenario ID in a `benchmark` section.  It uses exactly the official start
and goal coordinates and preserves all standard obstacles.  The selected maps
contain only uniform-cost passable terrain and obstacles, matching this
project's four-neighbour grid environment.  The Moving AI benchmark's `even`
and `random` labels describe how start-goal tasks were generated, rather than
different map formats; use `even` as the main balanced suite and `random` as a
stress suite.

To regenerate the local suite after downloading or changing the raw files:

```powershell
python .\tools\convert_movingai_mapf.py
```

To run one comparable 20-agent suite with the existing GACBS audit script:

```powershell
.\scripts\run_gacbs_audit_batch.ps1 -DatasetRoot dataset_sample/movingai/cases/maze-32-32-2/even -AgentCounts 20 -TimeLimitSeconds 60 -Repetitions 3 -OutputDirectory results/movingai-maze-even-20
```

For the first cross-map conflict-impact screen (five maps, `even` scenarios,
8/12/16 agents and four official instances per scale), run:

```powershell
.\scripts\run_movingai_conflict_screen.ps1 -TimeLimitSeconds 60
```

It writes one recoverable sub-batch per map plus an aggregate `summary.csv`.
Pass `-Resume` to continue an interrupted screen. The existing batch script
also accepts `-MaxInstancesPerAgentCount` when a balanced subset is needed.

Source: [Moving AI MAPF benchmark](https://movingai.com/benchmarks/mapf/index.html)
and its [map/scenario format documentation](https://movingai.com/benchmarks/formats.html).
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
- `gacbs_pc_screen`: enumerates all standard vertex/edge conflict candidates
  into a GPU-resident pool and exports diagnostics, while retaining the
  original GACBS selected conflict and split.
- `gacbs_pc`: classifies the GPU-resident candidates with bounded same-cost
  probes and replaces the original conflict with the best candidate under
  cardinal, semi-cardinal, non-cardinal, time, type, and agent-ID order.
- `gacbs_corridor`: GACBS with GPU-native standard corridor reasoning.
- `gacbs_corridor_screen`: runs the same GPU corridor detection and
  safe-interval validation but deliberately keeps the original vertex/edge
  split. It is an ablation mode for measuring screening overhead.
- `cbs`: libMultiRobotPlanning Conflict-Based Search baseline.
- `ecbs`: libMultiRobotPlanning Enhanced CBS baseline.
- `cbs_ta`: libMultiRobotPlanning CBS with optimal task assignment.
- `ecbs_ta`: libMultiRobotPlanning ECBS with optimal task assignment.
- `sipp`: prioritized planning using SIPP.
- `cpu_cbs`: serial standard CBS following Algorithm 1 of the GACBS paper. It
  uses the repository's public MAPF types and a time-space A* low-level search,
  without GACBS's GPU/parallel scheduling.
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
The `termination` section distinguishes a soft `timed_out` result from
`out_of_memory`. For the latter, `out_of_memory_source` identifies either a
CUDA runtime allocation failure or an exhausted fixed algorithm pool, and
`out_of_memory_stage` identifies the affected GACBS stage. The batch summary
exports the same three fields so such runs are not mistaken for timeouts.
`replan_node_pool_entries_*` measures allocated low-level node-pool entries,
not the strict number of node expansions; constraint-pool counts likewise
include entries copied from parent CT nodes.

The `state_audit` section is a post-search, read-only audit of every
materialized CT node. It groups nodes with a dual 64-bit constraint fingerprint
and then compares every candidate pair atom by atom, so a hash match alone is
never reported as a duplicate. The audit does not prune or alter the returned
solution; use normal runs without `--gacbs-diagnostics` for timing benchmarks.

### GPU conflict candidate screening

`gacbs_pc_screen` is the non-invasive first stage of GACBS-PC. For every
conflict-bearing CT node, one GPU block is assigned to each unordered agent
pair and its threads scan the node's path horizon. Every vertex or edge
conflict is appended with an atomic index to a reusable, GPU-resident pool
with capacity 65,536. Counters continue past capacity, so `overflow_nodes` and
`dropped_candidates` report any candidates that could not be retained.

The screening kernel reads the path set and the already selected conflict, but
does not write the selected conflict, high-level heap, constraints, random
state, or child nodes. Therefore the original GACBS conflict remains the only
split input. The `conflict_candidate_enumeration` diagnostics section reports
candidate totals and type counts, per-node count buckets, overflow, and the
fraction of original selected conflicts recovered by enumeration. A
`selected_candidate_coverage` of `1` is the key consistency check.
Because atomic append order is scheduling-dependent, scientific position
statistics use a deterministic key `(2*time + type, agent1, agent2)` rather
than the raw storage slot. Diagnostics report the selected conflict's global
rank, its rank inside the earliest-priority tie, and the size of that tie.

The shadow-PC stage materializes two GPU-resident
`ConflictProbeTask` descriptors per retained candidate, one for each CBS
branch. Each descriptor carries the parent constraint ranges, the inline
vertex/edge constraint in the correct agent direction, and the current path
cost as an admissible same-cost bound. A GPU validation pass checks these
fields before execution.

An independent GPU bounded-reachability scheduler then executes the probes in
batches. Each block owns one task and two private map-sized frontier layers,
while map, path, and constraint data are shared read-only with GACBS. It checks
the same vertex, edge, corridor, goal-wait, and inline conflict constraints as
the low-level search, but never writes an agent path or HL node. The two branch
results classify every retained candidate as cardinal, semi-cardinal, or
non-cardinal. This remains shadow mode: the original GACBS conflict is still
the only formal split input.

The production `gacbs_pc` mode uses the same enumeration and probe pipeline,
then performs a GPU reduction with deterministic priority
`cardinal > semi-cardinal > non-cardinal`, followed by earlier time, vertex
before edge, and agent IDs. When the best candidate is already the original
conflict, its original agent order is preserved to avoid changing child
scheduling. If the candidate pool overflows or any probe is invalid, the
original conflict remains the safe fallback.

```powershell
.\build\Release\main.exe `
  --input .\dataset_sample\movingai\cases\random-32-32-20\even\16-02.yaml `
  --output .\pc-screen-solution.yaml `
  --algorithm gacbs_pc_screen `
  --gacbs-seed 1 `
  --gacbs-time-limit 60 `
  --gacbs-diagnostics .\pc-screen-diagnostics.yaml
```

Enable actual conflict prioritization by changing the algorithm to
`gacbs_pc`.

Run the synthetic multi-candidate regression with:

```powershell
.\scripts\test_gacbs_pc_screen.ps1
```

Every GACBS run now builds a static corridor-topology index once from the map
and keeps it resident on the GPU. `static_map` reports the number of maximal
degree-two corridors, their covered interior cells, and their maximum length.
The index remains diagnostic-only for the original `gacbs` baseline and is
consumed by `gacbs_corridor`.

GACBS also has a GPU-resident corridor range-constraint pool. A macro
constraint stores a corridor ID, one entrance cell, and an inclusive forbidden
time interval. The low-level GPU search checks these ranges at the start,
during expansion, and before accepting a goal that would wait forever.
`resource_usage.corridor_constraint_self_test_passed` validates the primitive
when diagnostics are enabled. The original `gacbs` entry does not generate
these constraints and remains the experimental baseline.

`gacbs_corridor` conservatively upgrades a selected standard conflict only
when both paths completely traverse the same maximal degree-two corridor in
opposite directions. Two GPU blocks compute each agent's earliest arrival at
the opposite endpoint, then repeat the reachability calculation with one
corridor edge blocked. The resulting arrival and bypass times define the two
standard disjunctive range constraints. If traversal or timing checks fail,
the solver uses the original vertex/edge split. Accepted intervals are written
to `corridor_reasoning_samples` in the diagnostics YAML. A bypass arrival of
`-1` means that no bypass reached the endpoint within the comparison horizon;
the range bound is then determined by the other agent's arrival plus the
corridor length.

`gacbs_pc_corridor_topk` exposes the candidate-count policy explicitly:

```powershell
.\build_pc_corridor\Release\main.exe `
  --input .\dataset_sample\corridor\adaptive-topk-four-pairs-8.yaml `
  --output .\topk-solution.yaml `
  --algorithm gacbs_pc_corridor_topk `
  --gacbs-corridor-top-k 8 `
  --gacbs-corridor-topk-policy fixed `
  --gacbs-diagnostics .\topk-diagnostics.yaml
```

`fixed` validates every ranked candidate up to the requested K and never
applies the adaptive budget or marginal-gain cutoffs. `adaptive` first ranks
the same bounded candidate set, then may reduce the effective K using those
cutoffs. The diagnostics report the policy, ranked and selected counts, and
separate budget and marginal truncation counts. Supplying the policy option to
an algorithm other than `gacbs_pc_corridor_topk` is rejected.

For `gacbs`, `baseline_path_verified` is true only when all PC, corridor, and
Top-K feature flags are disabled and their measured run-time activity is zero.
This is a feature-isolation audit of the project baseline; it does not claim
binary identity with an external upstream build.

The staged fixed/adaptive experiment is run with:

```powershell
.\scripts\run_gacbs_fixed_adaptive_study.ps1 -Resume
```

It performs a synthetic semantic preflight, then 200 pilot runs
(20 stratified dense200 instances x 2 seeds x 5 modes). Only after the pilot
passes cost-consistency, baseline-isolation, strict-fixed, policy-label, and
failure/OOM gates does it launch the 1,200 new dense200 runs for `gacbs`,
fixed K=1, and fixed K=8.

For multi-map funnel screening and ablation, run:

```powershell
.\scripts\run_gacbs_corridor_ablation.ps1 `
  -OutputDirectory results/gacbs-corridor-ablation-even-screen-seed1 `
  -TimeLimitSeconds 30 `
  -AgentCounts 4,8,12,16,20 `
  -InstancesPerAgentCount 2
```

The aggregate output reports the conversion from selected-conflict attempts
to geometric candidates, safe-interval candidates, and finally accepted
corridor splits. The complete experimental protocol is in
`experiments/gacbs_corridor_ablation_protocol.md`.

To rerun only the 15 Phase A instances that produced accepted corridor
constraints:

```powershell
.\scripts\run_gacbs_corridor_ablation.ps1 `
  -TargetManifest experiments/gacbs_corridor_positive_phase_a.csv `
  -OutputDirectory results/gacbs-corridor-positive-60s-seed1 `
  -TimeLimitSeconds 60
```

```powershell
.\build\Release\main.exe `
  --input .\dataset_sample\corridor\corridor-swap-2.yaml `
  --output .\corridor-solution.yaml `
  --algorithm gacbs_corridor `
  --gacbs-seed 1 `
  --gacbs-time-limit 60 `
  --gacbs-diagnostics .\corridor-diagnostics.yaml
```

`conflict_impact_audit` is a read-only, online diagnostic of every selected
first conflict whose two child replans complete.  A conflict is **cardinal** if
both child replans increase the parent sum of costs or are infeasible,
**semi-cardinal** if exactly one does, and **non-cardinal** otherwise. It
records the classifications separately for vertex, edge, and corridor
conflicts, along with incomplete pairs caused by early termination. It reuses
the child
replanning already required by CBS; it does not add low-level searches or alter
high-level ordering. As with `state_audit`, collect it with
`--gacbs-diagnostics` and use normal runs for timing benchmarks.
For each completed pair, `conflict_impact_samples.records` also exports the
parent cost, conflict time/type, both child outcomes, and the resulting
cardinal/semi-cardinal/non-cardinal label. These samples are diagnostic-only
training and validation data for the later high-level-pruning policy.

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
