param(
    [string]$DatasetRoot = "dataset_sample/room-64-64-8",
    [string]$OutputDirectory = "results/gacbs-audit",
    [string]$Executable = "build/Release/main.exe",
    [ValidateSet("gacbs", "gacbs_pc_screen", "gacbs_pc",
        "gacbs_corridor_screen", "gacbs_corridor",
        "gacbs_pc_corridor", "gacbs_pc_corridor_joint",
        "gacbs_corridor_verified", "gacbs_pc_corridor_verified",
        "gacbs_pc_corridor_topk")]
    [string]$Algorithm = "gacbs",
    [ValidateRange(1, 16)]
    [int]$CorridorTopK = 4,
    [ValidateSet("fixed", "adaptive")]
    [string]$CorridorTopKPolicy = "adaptive",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$Repetitions = 1,
    [int[]]$AgentCounts = @(),
    [string[]]$InstanceNames = @(),
    [int]$MaxInstances = 0,
    [int]$MaxInstancesPerAgentCount = 0,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($MaxInstances -lt 0) {
    throw "MaxInstances must be zero (all cases) or a positive integer."
}
if ($MaxInstancesPerAgentCount -lt 0) {
    throw "MaxInstancesPerAgentCount must be zero (all cases) or a positive integer."
}
if ($MaxInstances -gt 0 -and $MaxInstancesPerAgentCount -gt 0) {
    throw "Use either MaxInstances or MaxInstancesPerAgentCount, not both."
}
if ($Repetitions -le 0) {
    throw "Repetitions must be a positive integer."
}
if (@($AgentCounts | Where-Object { $_ -le 0 }).Count -gt 0) {
    throw "AgentCounts must contain positive agent counts only."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$datasetPath = Join-Path $repositoryRoot $DatasetRoot
$outputPath = Join-Path $repositoryRoot $OutputDirectory
$executablePath = Join-Path $repositoryRoot $Executable
if (-not (Test-Path -LiteralPath $datasetPath -PathType Container)) {
    throw "Dataset directory not found: $datasetPath"
}
if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
    throw "Executable not found: $executablePath"
}

New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$summaryPath = Join-Path $outputPath "summary.csv"
$rows = @()
if ($Resume -and (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    $rows = @(Import-Csv -LiteralPath $summaryPath)
}
$instances = Get-ChildItem -LiteralPath $datasetPath -Filter *.yaml -File |
    Sort-Object Name
if ($AgentCounts.Count -gt 0) {
    $instances = $instances | Where-Object {
        $agentCount = [int](([IO.Path]::GetFileNameWithoutExtension($_.Name) -split '-')[0])
        $AgentCounts -contains $agentCount
    }
}
if ($InstanceNames.Count -gt 0) {
    $requestedNames = @{}
    foreach ($name in $InstanceNames) {
        $requestedNames[$name.ToLowerInvariant()] = $true
    }
    $instances = $instances | Where-Object {
        $requestedNames.ContainsKey($_.Name.ToLowerInvariant())
    }
}
if ($MaxInstances -gt 0) {
    $instances = $instances | Select-Object -First $MaxInstances
}
if ($MaxInstancesPerAgentCount -gt 0) {
    $instances = @(
        $instances | Group-Object {
            [int](([IO.Path]::GetFileNameWithoutExtension($_.Name) -split '-')[0])
        } | ForEach-Object {
            $_.Group | Sort-Object Name | Select-Object -First $MaxInstancesPerAgentCount
        } | Sort-Object Name
    )
}
if (@($instances).Count -eq 0) {
    throw "No input instances matched the requested AgentCounts filter."
}

function Get-DiagnosticValue([string]$Path, [string]$Key) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "" }
    $match = Select-String -LiteralPath $Path -Pattern ("^\s*" +
        [regex]::Escape($Key) + ":\s*(.+?)\s*$") | Select-Object -First 1
    if ($null -eq $match) { return "" }
    return $match.Matches[0].Groups[1].Value
}

function Get-Ratio([string]$Numerator, [string]$Denominator) {
    if ([string]::IsNullOrWhiteSpace($Numerator) -or
        [string]::IsNullOrWhiteSpace($Denominator)) {
        return ""
    }
    $denominatorValue = [double]$Denominator
    if ($denominatorValue -eq 0) { return "" }
    return [Math]::Round(([double]$Numerator) / $denominatorValue, 6)
}

foreach ($instance in $instances) {
    $stem = [IO.Path]::GetFileNameWithoutExtension($instance.Name)
    for ($repetition = 1; $repetition -le $Repetitions; ++$repetition) {
        $runSeed = $Seed + [UInt64]($repetition - 1)
        $runStem = "$stem-r{0:D2}" -f $repetition
        $solutionPath = Join-Path $outputPath "$runStem-solution.yaml"
        $diagnosticsPath = Join-Path $outputPath "$runStem-diagnostics.yaml"
        $stdoutPath = Join-Path $outputPath "$runStem-stdout.log"
        $stderrPath = Join-Path $outputPath "$runStem-stderr.log"
        if ($Resume -and (Test-Path -LiteralPath $diagnosticsPath -PathType Leaf)) {
            Write-Host "skip existing: $runStem"
            continue
        }

        Write-Host "run: $runStem (seed=$runSeed)"
        $stopwatch = [Diagnostics.Stopwatch]::StartNew()
        $arguments = @(
            "--input", $instance.FullName,
            "--output", $solutionPath,
            "--algorithm", $Algorithm,
            "--gacbs-seed", [string]$runSeed,
            "--gacbs-time-limit", [string]$TimeLimitSeconds,
            "--gacbs-corridor-top-k", [string]$CorridorTopK,
            "--gacbs-diagnostics", $diagnosticsPath
        )
        if ($Algorithm -eq "gacbs_pc_corridor_topk") {
            $arguments += @(
                "--gacbs-corridor-topk-policy", $CorridorTopKPolicy
            )
        }
        & $executablePath @arguments 1> $stdoutPath 2> $stderrPath
        $exitCode = $LASTEXITCODE
        $stopwatch.Stop()

        $agentCount = ($stem -split '-')[0]
        $attempts = Get-DiagnosticValue $diagnosticsPath `
            "corridor_reasoning_attempts"
        $geometricCandidates = Get-DiagnosticValue $diagnosticsPath `
            "corridor_reasoning_geometric_candidates"
        $safeIntervalCandidates = Get-DiagnosticValue $diagnosticsPath `
            "corridor_reasoning_safe_interval_candidates"
        $accepted = Get-DiagnosticValue $diagnosticsPath `
            "corridor_reasoning_accepted"
        $rows += [PSCustomObject]@{
            instance = $instance.Name
            algorithm = $Algorithm
            repetition = $repetition
            seed = $runSeed
            agents = $agentCount
            exit_code = $exitCode
            wall_seconds = [Math]::Round($stopwatch.Elapsed.TotalSeconds, 6)
            final_success = Get-DiagnosticValue $diagnosticsPath "final_success"
            timed_out = Get-DiagnosticValue $diagnosticsPath "timed_out"
            out_of_memory = Get-DiagnosticValue $diagnosticsPath "out_of_memory"
            out_of_memory_source = Get-DiagnosticValue $diagnosticsPath "out_of_memory_source"
            out_of_memory_stage = Get-DiagnosticValue $diagnosticsPath "out_of_memory_stage"
            final_cost = Get-DiagnosticValue $diagnosticsPath "final_cost"
            high_level_splits = Get-DiagnosticValue $diagnosticsPath `
                "split_events"
            high_level_nodes = Get-DiagnosticValue $diagnosticsPath "high_level_nodes_materialized"
            candidate_enumeration_runs = Get-DiagnosticValue `
                $diagnosticsPath "enumeration_runs"
            conflict_candidates_total = Get-DiagnosticValue `
                $diagnosticsPath "candidates_total"
            vertex_candidates = Get-DiagnosticValue `
                $diagnosticsPath "vertex_candidates"
            edge_candidates = Get-DiagnosticValue `
                $diagnosticsPath "edge_candidates"
            multi_candidate_nodes = Get-DiagnosticValue `
                $diagnosticsPath "nodes_with_multiple_candidates"
            candidates_per_node_mean = Get-DiagnosticValue `
                $diagnosticsPath "candidates_per_node_mean"
            candidates_per_node_max = Get-DiagnosticValue `
                $diagnosticsPath "candidates_per_node_max"
            candidate_pool_overflow_nodes = Get-DiagnosticValue `
                $diagnosticsPath "overflow_nodes"
            candidate_pool_dropped = Get-DiagnosticValue `
                $diagnosticsPath "dropped_candidates"
            selected_candidate_checks = Get-DiagnosticValue `
                $diagnosticsPath "selected_candidate_checks"
            selected_candidate_present = Get-DiagnosticValue `
                $diagnosticsPath "selected_candidate_present"
            selected_candidate_coverage = Get-DiagnosticValue `
                $diagnosticsPath "selected_candidate_coverage"
            candidates_before_selected_priority = Get-DiagnosticValue `
                $diagnosticsPath "candidates_before_selected_priority"
            candidates_at_selected_priority = Get-DiagnosticValue `
                $diagnosticsPath "candidates_at_selected_priority"
            candidates_after_selected_priority = Get-DiagnosticValue `
                $diagnosticsPath "candidates_after_selected_priority"
            selected_at_earliest_priority_ratio = Get-DiagnosticValue `
                $diagnosticsPath "selected_at_earliest_priority_ratio"
            selected_priority_tie_nodes = Get-DiagnosticValue `
                $diagnosticsPath "nodes_with_selected_priority_ties"
            selected_deterministic_rank_mean = Get-DiagnosticValue `
                $diagnosticsPath "selected_deterministic_rank_mean"
            selected_deterministic_rank_sum = Get-DiagnosticValue `
                $diagnosticsPath "selected_deterministic_rank_sum"
            selected_deterministic_rank_max = Get-DiagnosticValue `
                $diagnosticsPath "selected_deterministic_rank_max"
            selected_priority_rank_mean = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_rank_mean"
            selected_priority_rank_sum = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_rank_sum"
            selected_priority_rank_max = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_rank_max"
            selected_priority_tie_size_mean = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_tie_size_mean"
            selected_priority_tie_size_sum = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_tie_size_sum"
            selected_priority_tie_size_max = Get-DiagnosticValue `
                $diagnosticsPath "selected_priority_tie_size_max"
            selected_first_in_priority_tie = Get-DiagnosticValue `
                $diagnosticsPath "selected_first_in_priority_tie"
            selected_first_in_priority_tie_ratio = Get-DiagnosticValue `
                $diagnosticsPath "selected_first_in_priority_tie_ratio"
            selected_priority_rank_1 = Get-DiagnosticValue `
                $diagnosticsPath "rank_1"
            selected_priority_rank_2_to_4 = Get-DiagnosticValue `
                $diagnosticsPath "rank_2_to_4"
            selected_priority_rank_5_to_8 = Get-DiagnosticValue `
                $diagnosticsPath "rank_5_to_8"
            selected_priority_rank_9_plus = Get-DiagnosticValue `
                $diagnosticsPath "rank_9_plus"
            same_cost_probe_tasks_expected = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_tasks_expected"
            same_cost_probe_tasks_materialized = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_tasks_materialized"
            same_cost_probe_tasks_dropped = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_tasks_dropped"
            same_cost_probe_task_validation_errors = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_task_validation_errors"
            same_cost_probe_tasks_executed = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_tasks_executed"
            same_cost_probe_equal_cost_paths = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_equal_cost_paths"
            same_cost_probe_no_equal_cost_paths = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_no_equal_cost_paths"
            same_cost_probe_invalid_tasks = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_invalid_tasks"
            same_cost_probe_classified_candidates = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_classified_candidates"
            same_cost_probe_classification_coverage = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_classification_coverage"
            same_cost_probe_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_cardinal_candidates"
            same_cost_probe_semi_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_semi_cardinal_candidates"
            same_cost_probe_non_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "same_cost_probe_non_cardinal_candidates"
            pc_prioritization_enabled = Get-DiagnosticValue `
                $diagnosticsPath "pc_prioritization_enabled"
            pc_selection_decisions = Get-DiagnosticValue `
                $diagnosticsPath "pc_selection_decisions"
            pc_selection_applied = Get-DiagnosticValue `
                $diagnosticsPath "pc_selection_applied"
            pc_selection_differs_from_original = Get-DiagnosticValue `
                $diagnosticsPath "pc_selection_differs_from_original"
            pc_class_upgrades = Get-DiagnosticValue `
                $diagnosticsPath "pc_class_upgrades"
            pc_upgrades_to_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "pc_upgrades_to_cardinal"
            original_selected_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "original_selected_cardinal"
            original_selected_semi_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "original_selected_semi_cardinal"
            original_selected_non_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "original_selected_non_cardinal"
            best_candidate_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "best_candidate_cardinal"
            best_candidate_semi_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "best_candidate_semi_cardinal"
            best_candidate_non_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "best_candidate_non_cardinal"
            joint_selection_enabled = Get-DiagnosticValue `
                $diagnosticsPath "joint_selection_enabled"
            joint_nodes_evaluated = Get-DiagnosticValue `
                $diagnosticsPath "joint_nodes_evaluated"
            joint_geometric_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_geometric_candidates"
            joint_nodes_with_geometric_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_nodes_with_geometric_candidates"
            joint_nodes_with_geometry_ratio = Get-DiagnosticValue `
                $diagnosticsPath "joint_nodes_with_geometry_ratio"
            joint_geometric_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_geometric_cardinal_candidates"
            joint_geometric_semi_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_geometric_semi_cardinal_candidates"
            joint_geometric_non_cardinal_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_geometric_non_cardinal_candidates"
            joint_selection_decisions = Get-DiagnosticValue `
                $diagnosticsPath "joint_selection_decisions"
            joint_selection_applied = Get-DiagnosticValue `
                $diagnosticsPath "joint_selection_applied"
            joint_selection_differs_from_pc = Get-DiagnosticValue `
                $diagnosticsPath "joint_selection_differs_from_pc"
            joint_selection_change_ratio = Get-DiagnosticValue `
                $diagnosticsPath "joint_selection_change_ratio"
            joint_selected_geometric_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_geometric_candidates"
            joint_selected_geometry_ratio = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_geometry_ratio"
            joint_selected_geometry_validations = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_geometry_validations"
            joint_selected_safe_interval_candidates = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_safe_interval_candidates"
            joint_safe_interval_conversion_ratio = Get-DiagnosticValue `
                $diagnosticsPath "joint_safe_interval_conversion_ratio"
            joint_selected_corridor_accepted = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_corridor_accepted"
            joint_corridor_acceptance_ratio = Get-DiagnosticValue `
                $diagnosticsPath "joint_corridor_acceptance_ratio"
            joint_selected_geometry_standard_fallbacks = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_geometry_standard_fallbacks"
            joint_selected_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_cardinal"
            joint_selected_semi_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_semi_cardinal"
            joint_selected_non_cardinal = Get-DiagnosticValue `
                $diagnosticsPath "joint_selected_non_cardinal"
            corridor_topk_requested = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_requested"
            corridor_topk_policy = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_policy"
            legacy_gacbs_baseline = Get-DiagnosticValue `
                $diagnosticsPath "legacy_gacbs_baseline"
            baseline_feature_flags_clear = Get-DiagnosticValue `
                $diagnosticsPath "baseline_feature_flags_clear"
            baseline_feature_activity_zero = Get-DiagnosticValue `
                $diagnosticsPath "baseline_feature_activity_zero"
            baseline_path_verified = Get-DiagnosticValue `
                $diagnosticsPath "baseline_path_verified"
            corridor_topk_nodes_evaluated = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_nodes_evaluated"
            corridor_topk_candidates_ranked = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_candidates_ranked"
            corridor_topk_candidates_selected = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_candidates_selected"
            corridor_topk_adaptive_candidates_skipped = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_adaptive_candidates_skipped"
            corridor_topk_adaptive_nodes_truncated = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_adaptive_nodes_truncated"
            corridor_topk_budget_candidates_skipped = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_budget_candidates_skipped"
            corridor_topk_budget_nodes_truncated = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_budget_nodes_truncated"
            corridor_topk_marginal_candidates_skipped = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_marginal_candidates_skipped"
            corridor_topk_marginal_nodes_truncated = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_marginal_nodes_truncated"
            corridor_topk_effective_k_mean = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_effective_k_mean"
            corridor_topk_effective_k_max = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_effective_k_max"
            corridor_topk_candidates_validated = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_candidates_validated"
            corridor_topk_safe_candidates = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_safe_candidates"
            corridor_topk_accepted_candidates = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_accepted_candidates"
            corridor_topk_acceptance_ratio = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_acceptance_ratio"
            corridor_topk_nodes_with_acceptance = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_nodes_with_acceptance"
            corridor_topk_node_acceptance_ratio = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_node_acceptance_ratio"
            corridor_topk_standard_fallbacks = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_standard_fallbacks"
            corridor_topk_selection_differs_from_pc = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selection_differs_from_pc"
            corridor_topk_selected_rank_mean = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selected_rank_mean"
            corridor_topk_selected_rank_max = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selected_rank_max"
            corridor_topk_selected_standard = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selected_standard"
            corridor_topk_selected_start_inside = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selected_start_inside"
            corridor_topk_selected_pseudo = Get-DiagnosticValue `
                $diagnosticsPath "corridor_topk_selected_pseudo"
            corridor_reasoning_attempts = $attempts
            corridor_geometric_candidates = $geometricCandidates
            corridor_safe_interval_candidates = $safeIntervalCandidates
            corridor_accepted = $accepted
            corridor_applied_splits = Get-DiagnosticValue $diagnosticsPath `
                "corridor_conflicts"
            corridor_constraints = Get-DiagnosticValue $diagnosticsPath `
                "corridor_constraints_materialized"
            geometric_per_attempt = Get-Ratio $geometricCandidates $attempts
            safe_per_geometric = Get-Ratio $safeIntervalCandidates `
                $geometricCandidates
            accepted_per_safe = Get-Ratio $accepted $safeIntervalCandidates
            accepted_per_geometric = Get-Ratio $accepted `
                $geometricCandidates
            exact_duplicate_nodes = Get-DiagnosticValue $diagnosticsPath "exact_duplicate_nodes"
            exact_duplicate_ratio = Get-DiagnosticValue $diagnosticsPath "exact_duplicate_ratio"
            impact_split_pairs_started = Get-DiagnosticValue $diagnosticsPath "split_pairs_started"
            impact_split_pairs_completed = Get-DiagnosticValue $diagnosticsPath "split_pairs_completed"
            impact_split_pairs_incomplete = Get-DiagnosticValue $diagnosticsPath "split_pairs_incomplete"
            impact_child_results_observed = Get-DiagnosticValue $diagnosticsPath "child_results_observed"
            impact_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "cardinal_conflicts"
            impact_semi_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "semi_cardinal_conflicts"
            impact_non_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "non_cardinal_conflicts"
            impact_vertex_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "vertex_cardinal_conflicts"
            impact_vertex_semi_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "vertex_semi_cardinal_conflicts"
            impact_vertex_non_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "vertex_non_cardinal_conflicts"
            impact_edge_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "edge_cardinal_conflicts"
            impact_edge_semi_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "edge_semi_cardinal_conflicts"
            impact_edge_non_cardinal_conflicts = Get-DiagnosticValue $diagnosticsPath "edge_non_cardinal_conflicts"
            diagnostics_file = $diagnosticsPath
        }
    }
}

$rows | Export-Csv -LiteralPath $summaryPath -NoTypeInformation -Encoding utf8
Write-Host "wrote summary: $summaryPath"
