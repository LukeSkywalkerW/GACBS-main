param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$TargetManifest = "",
    [int]$TargetMaxCases = 0,
    [string]$OutputDirectory = "results/gacbs-corridor-ablation",
    [string]$Executable = "build/Release/main.exe",
    [ValidateSet("even", "random")]
    [string]$ScenarioType = "even",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$Repetitions = 1,
    [int[]]$AgentCounts = @(4, 8, 12, 16, 20),
    [int]$InstancesPerAgentCount = 3,
    [string[]]$Maps = @(
        "maze-32-32-2",
        "random-32-32-20",
        "room-64-64-16",
        "warehouse-10-20-10-2-1",
        "den312d"
    ),
    [ValidateSet("gacbs", "gacbs_corridor_screen", "gacbs_corridor")]
    [string[]]$Algorithms = @(
        "gacbs",
        "gacbs_corridor_screen",
        "gacbs_corridor"
    ),
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($Repetitions -le 0 -or $InstancesPerAgentCount -le 0) {
    throw "Repetitions and InstancesPerAgentCount must be positive."
}
if ($TargetMaxCases -lt 0) {
    throw "TargetMaxCases must be zero (all cases) or a positive integer."
}
if ($Maps.Count -eq 0 -or $AgentCounts.Count -eq 0 -or
    $Algorithms.Count -eq 0) {
    throw "Maps, AgentCounts, and Algorithms must all be non-empty."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$screenScript = Join-Path $PSScriptRoot "run_movingai_conflict_screen.ps1"
$targetedScreenScript = Join-Path $PSScriptRoot `
    "run_gacbs_targeted_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

$allRows = @()
foreach ($algorithm in $Algorithms) {
    $algorithmOutputDirectory = Join-Path $OutputDirectory $algorithm
    Write-Host "ablation mode: $algorithm"
    if ([string]::IsNullOrWhiteSpace($TargetManifest)) {
        & $screenScript `
            -DatasetRoot $DatasetRoot `
            -OutputDirectory $algorithmOutputDirectory `
            -Executable $Executable `
            -Algorithm $algorithm `
            -ScenarioType $ScenarioType `
            -Seed $Seed `
            -TimeLimitSeconds $TimeLimitSeconds `
            -Repetitions $Repetitions `
            -AgentCounts $AgentCounts `
            -InstancesPerAgentCount $InstancesPerAgentCount `
            -Maps $Maps `
            -Resume:$Resume
    } else {
        & $targetedScreenScript `
            -DatasetRoot $DatasetRoot `
            -ManifestPath $TargetManifest `
            -OutputDirectory $algorithmOutputDirectory `
            -Executable $Executable `
            -Algorithm $algorithm `
            -Seed $Seed `
            -TimeLimitSeconds $TimeLimitSeconds `
            -Repetitions $Repetitions `
            -MaxCases $TargetMaxCases `
            -Resume:$Resume
    }
    if (-not $?) {
        throw "Ablation batch failed for $algorithm"
    }

    $algorithmSummary = Join-Path $repositoryRoot `
        (Join-Path $algorithmOutputDirectory "summary.csv")
    $allRows += @(Import-Csv -LiteralPath $algorithmSummary)
    $allRows | Export-Csv -LiteralPath (Join-Path $outputPath "summary.csv") `
        -NoTypeInformation -Encoding utf8
}

function Sum-Field($Rows, [string]$Field) {
    return [double](($Rows | Measure-Object -Property $Field -Sum).Sum)
}

function Mean-Field($Rows, [string]$Field) {
    $values = @($Rows | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_.$Field)
    })
    if ($values.Count -eq 0) { return "" }
    return [Math]::Round(
        [double](($values | Measure-Object -Property $Field -Average).Average),
        6)
}

function Ratio([double]$Numerator, [double]$Denominator) {
    if ($Denominator -eq 0) { return "" }
    return [Math]::Round($Numerator / $Denominator, 6)
}

$groupedRows = @(
    $allRows | Group-Object algorithm, map, scenario_type, agents |
        ForEach-Object {
            $rows = @($_.Group)
            $attempts = Sum-Field $rows "corridor_reasoning_attempts"
            $geometric = Sum-Field $rows "corridor_geometric_candidates"
            $safe = Sum-Field $rows "corridor_safe_interval_candidates"
            $accepted = Sum-Field $rows "corridor_accepted"
            $successes = @($rows | Where-Object {
                $_.final_success -eq "true"
            }).Count
            $timeouts = @($rows | Where-Object {
                $_.timed_out -eq "true"
            }).Count
            [PSCustomObject]@{
                algorithm = $rows[0].algorithm
                map = $rows[0].map
                scenario_type = $rows[0].scenario_type
                agents = [int]$rows[0].agents
                runs = $rows.Count
                successes = $successes
                success_rate = Ratio $successes $rows.Count
                timeouts = $timeouts
                timeout_rate = Ratio $timeouts $rows.Count
                mean_wall_seconds = Mean-Field $rows "wall_seconds"
                mean_high_level_splits = Mean-Field $rows `
                    "high_level_splits"
                mean_high_level_nodes = Mean-Field $rows "high_level_nodes"
                corridor_attempts = $attempts
                geometric_candidates = $geometric
                safe_interval_candidates = $safe
                accepted = $accepted
                applied_splits = Sum-Field $rows "corridor_applied_splits"
                materialized_constraints = Sum-Field $rows `
                    "corridor_constraints"
                geometric_per_attempt = Ratio $geometric $attempts
                safe_per_geometric = Ratio $safe $geometric
                accepted_per_safe = Ratio $accepted $safe
                accepted_per_geometric = Ratio $accepted $geometric
            }
        } | Sort-Object algorithm, map, agents
)

$groupedRows | Export-Csv -LiteralPath `
    (Join-Path $outputPath "conversion_by_map_agents.csv") `
    -NoTypeInformation -Encoding utf8

$overallRows = @(
    $allRows | Group-Object algorithm | ForEach-Object {
        $rows = @($_.Group)
        $attempts = Sum-Field $rows "corridor_reasoning_attempts"
        $geometric = Sum-Field $rows "corridor_geometric_candidates"
        $safe = Sum-Field $rows "corridor_safe_interval_candidates"
        $accepted = Sum-Field $rows "corridor_accepted"
        $successes = @($rows | Where-Object {
            $_.final_success -eq "true"
        }).Count
        $timeouts = @($rows | Where-Object {
            $_.timed_out -eq "true"
        }).Count
        [PSCustomObject]@{
            algorithm = $rows[0].algorithm
            runs = $rows.Count
            successes = $successes
            success_rate = Ratio $successes $rows.Count
            timeouts = $timeouts
            timeout_rate = Ratio $timeouts $rows.Count
            mean_wall_seconds = Mean-Field $rows "wall_seconds"
            mean_high_level_splits = Mean-Field $rows "high_level_splits"
            mean_high_level_nodes = Mean-Field $rows "high_level_nodes"
            corridor_attempts = $attempts
            geometric_candidates = $geometric
            safe_interval_candidates = $safe
            accepted = $accepted
            applied_splits = Sum-Field $rows "corridor_applied_splits"
            materialized_constraints = Sum-Field $rows `
                "corridor_constraints"
            geometric_per_attempt = Ratio $geometric $attempts
            safe_per_geometric = Ratio $safe $geometric
            accepted_per_safe = Ratio $accepted $safe
            accepted_per_geometric = Ratio $accepted $geometric
        }
    } | Sort-Object algorithm
)

$overallRows | Export-Csv -LiteralPath `
    (Join-Path $outputPath "conversion_overall.csv") `
    -NoTypeInformation -Encoding utf8

$pairedRows = @(
    $allRows | Group-Object map, scenario_type, instance, repetition, seed |
        ForEach-Object {
            $rows = @($_.Group)
            $baseline = $rows | Where-Object algorithm -eq "gacbs" |
                Select-Object -First 1
            $screen = $rows |
                Where-Object algorithm -eq "gacbs_corridor_screen" |
                Select-Object -First 1
            $full = $rows | Where-Object algorithm -eq "gacbs_corridor" |
                Select-Object -First 1
            if ($null -eq $baseline -or $null -eq $screen -or
                $null -eq $full) {
                return
            }
            $allSolved = $baseline.final_success -eq "true" -and
                $screen.final_success -eq "true" -and
                $full.final_success -eq "true"
            $costAgreement = ""
            if ($allSolved) {
                $costAgreement = (
                    [int]$baseline.final_cost -eq [int]$screen.final_cost -and
                    [int]$baseline.final_cost -eq [int]$full.final_cost)
            }
            [PSCustomObject]@{
                map = $baseline.map
                scenario_type = $baseline.scenario_type
                instance = $baseline.instance
                agents = [int]$baseline.agents
                repetition = [int]$baseline.repetition
                seed = [UInt64]$baseline.seed
                baseline_success = $baseline.final_success
                screen_success = $screen.final_success
                corridor_success = $full.final_success
                all_solved = $allSolved
                cost_agreement_when_solved = $costAgreement
                baseline_cost = $baseline.final_cost
                screen_cost = $screen.final_cost
                corridor_cost = $full.final_cost
                baseline_wall_seconds = $baseline.wall_seconds
                screen_wall_seconds = $screen.wall_seconds
                corridor_wall_seconds = $full.wall_seconds
                screen_vs_baseline_wall_ratio = Ratio `
                    ([double]$screen.wall_seconds) `
                    ([double]$baseline.wall_seconds)
                corridor_vs_baseline_wall_ratio = Ratio `
                    ([double]$full.wall_seconds) `
                    ([double]$baseline.wall_seconds)
                baseline_high_level_splits = $baseline.high_level_splits
                screen_high_level_splits = $screen.high_level_splits
                corridor_high_level_splits = $full.high_level_splits
                corridor_vs_baseline_split_ratio = Ratio `
                    ([double]$full.high_level_splits) `
                    ([double]$baseline.high_level_splits)
                baseline_high_level_nodes = $baseline.high_level_nodes
                screen_high_level_nodes = $screen.high_level_nodes
                corridor_high_level_nodes = $full.high_level_nodes
                corridor_vs_baseline_node_ratio = Ratio `
                    ([double]$full.high_level_nodes) `
                    ([double]$baseline.high_level_nodes)
            }
        } | Sort-Object map, agents, instance, repetition
)

$pairedRows | Export-Csv -LiteralPath `
    (Join-Path $outputPath "paired_comparison.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "wrote raw summary: $(Join-Path $outputPath 'summary.csv')"
Write-Host ("wrote grouped conversion: " +
    "$(Join-Path $outputPath 'conversion_by_map_agents.csv')")
Write-Host ("wrote overall conversion: " +
    "$(Join-Path $outputPath 'conversion_overall.csv')")
Write-Host ("wrote paired comparison: " +
    "$(Join-Path $outputPath 'paired_comparison.csv')")
