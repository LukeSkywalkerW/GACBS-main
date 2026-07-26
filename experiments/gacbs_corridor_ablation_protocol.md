# GACBS-Corridor screening and ablation protocol

## Research questions

1. How often does a selected GACBS conflict pass each stage of the corridor
   reasoning funnel?
2. How does GPU corridor screening alone affect runtime?
3. When corridor macro constraints are applied, do they reduce high-level
   splits and nodes without changing the optimal cost?
4. Which map families and agent counts contain enough accepted corridor
   conflicts for the main evaluation?

## Ablation modes

| Mode | GPU corridor detection and validation | Corridor macro constraints |
|---|---:|---:|
| `gacbs` | off | off |
| `gacbs_corridor_screen` | on | off |
| `gacbs_corridor` | on | on |

The screen-only mode always falls back to the original vertex or edge split.
It therefore measures screening overhead and potential corridor exposure
without changing the search using corridor constraints. Repeated candidates
are expected in this mode because the corresponding symmetry is not pruned.

## Funnel definitions

- **Attempt**: one selected ordinary GACBS conflict inspected by the corridor
  detector.
- **Geometric candidate**: both agents completely traverse the same maximal
  degree-2 corridor in opposite directions.
- **Safe-interval candidate**: earliest-arrival and bypass probes establish
  finite, nonnegative range bounds.
- **Accepted candidate**: the two generated ranges also exclude both current
  paths, so the split is safe and applicable.

Report:

1. geometric candidates / attempts;
2. safe-interval candidates / geometric candidates;
3. accepted candidates / safe-interval candidates;
4. accepted candidates / geometric candidates.

The full `gacbs_corridor` mode is the primary source for solver-integrated
conversion rates. The screen-only mode is a diagnostic upper-exposure
ablation because it can revisit the same unresolved corridor symmetry.

## Phase A: screening matrix

- Maps: `maze-32-32-2`, `random-32-32-20`, `room-64-64-16`,
  `warehouse-10-20-10-2-1`, and `den312d`.
- Scenario distribution: `even`.
- Agent counts: 4, 8, 12, 16, and 20.
- Instances: first two official instances per map and agent count.
- Repetitions: one, fixed seed 1.
- Limit: 30 seconds per run.
- Total: 5 maps x 5 agent counts x 2 instances x 3 modes = 150 runs.

Phase A identifies map/count regions with nonzero accepted candidates. It is
not the final runtime evaluation.

## Phase B: confirmatory evaluation

Select the productive regions found in Phase A, then use both `even` and
`random` scenarios, at least 10 instances per map/count, three seeds, and a
longer time limit. Runtime conclusions must be based on normal runs or on
equally instrumented modes. Report paired medians and bootstrap confidence
intervals in addition to means.

Before the full confirmatory matrix, the 15 Phase A positive instances are
stored in `experiments/gacbs_corridor_positive_phase_a.csv`. Run the
three-mode, 60-second targeted validation with:

```powershell
.\scripts\run_gacbs_corridor_ablation.ps1 `
  -TargetManifest experiments/gacbs_corridor_positive_phase_a.csv `
  -OutputDirectory results/gacbs-corridor-positive-60s-seed1 `
  -TimeLimitSeconds 60 `
  -Seed 1
```

This produces 15 cases x 3 modes = 45 runs. It is a mechanism-focused
positive subset and must not replace the unbiased benchmark when reporting
overall success rates.

## Correctness and performance checks

- On every instance solved by all three modes, require identical optimal cost.
- Report success and timeout rates.
- Compare wall time, high-level splits, high-level nodes, and materialized
  corridor constraints on paired instances.
- Preserve raw diagnostic YAML files so every aggregate number can be audited.

## Reproduction

```powershell
.\scripts\run_gacbs_corridor_ablation.ps1 `
  -OutputDirectory results/gacbs-corridor-ablation-even-screen-seed1 `
  -ScenarioType even `
  -Seed 1 `
  -TimeLimitSeconds 30 `
  -Repetitions 1 `
  -AgentCounts 4,8,12,16,20 `
  -InstancesPerAgentCount 2
```

The output directory contains:

- `summary.csv`: one row per run;
- `conversion_by_map_agents.csv`: funnel and performance grouped by
  algorithm, map, and agent count;
- `conversion_overall.csv`: overall funnel and performance by algorithm;
- `paired_comparison.csv`: per-instance cost agreement and paired ratios.
