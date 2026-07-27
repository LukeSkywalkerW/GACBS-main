param(
    [string]$Executable = ".\build\Release\main.exe",
    [string]$Case = ".\dataset_sample\conflict_candidate_pool\four-way-crossing-4.yaml",
    [string]$OutputDirectory = ".\tmp\gacbs-pc-screen-regression",
    [int]$TimeLimitSeconds = 30,
    [UInt64]$Seed = 1
)

$ErrorActionPreference = "Stop"

function Read-YamlScalar {
    param(
        [string]$Path,
        [string]$Key
    )
    $match = Select-String -LiteralPath $Path -Pattern "^\s*${Key}:\s*(.+)\s*$" |
        Select-Object -First 1
    if ($null -eq $match) {
        throw "Missing key '$Key' in $Path"
    }
    return $match.Matches[0].Groups[1].Value.Trim()
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$baselineSolution = Join-Path $OutputDirectory "baseline-solution.yaml"
$screenSolution = Join-Path $OutputDirectory "pc-screen-solution.yaml"
$screenDiagnostics = Join-Path $OutputDirectory "pc-screen-diagnostics.yaml"
$pcSolution = Join-Path $OutputDirectory "pc-solution.yaml"
$pcDiagnostics = Join-Path $OutputDirectory "pc-diagnostics.yaml"

& $Executable --input $Case `
    --output $baselineSolution `
    --algorithm gacbs `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds
if ($LASTEXITCODE -ne 0) {
    throw "Baseline GACBS process failed with exit code $LASTEXITCODE"
}

& $Executable --input $Case `
    --output $screenSolution `
    --algorithm gacbs_pc_screen `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $screenDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "GACBS-PC-Screen process failed with exit code $LASTEXITCODE"
}

& $Executable --input $Case `
    --output $pcSolution `
    --algorithm gacbs_pc `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $pcDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "GACBS-PC process failed with exit code $LASTEXITCODE"
}

$screenSuccess = Read-YamlScalar $screenDiagnostics "final_success"
$baselineCost = [int](Read-YamlScalar $baselineSolution "cost")
$screenCost = [int](Read-YamlScalar $screenDiagnostics "final_cost")
$pcSuccess = Read-YamlScalar $pcDiagnostics "final_success"
$pcCost = [int](Read-YamlScalar $pcDiagnostics "final_cost")
$screenEnumerationEnabled =
    Read-YamlScalar $screenDiagnostics "enabled"
$enumerationRuns =
    [int](Read-YamlScalar $screenDiagnostics "enumeration_runs")
$candidateCount =
    [int](Read-YamlScalar $screenDiagnostics "candidates_total")
$multipleCandidateNodes =
    [int](Read-YamlScalar $screenDiagnostics "nodes_with_multiple_candidates")
$selectedChecks =
    [int](Read-YamlScalar $screenDiagnostics "selected_candidate_checks")
$selectedPresent =
    [int](Read-YamlScalar $screenDiagnostics "selected_candidate_present")
$earlierPriorityCandidates =
    [int](Read-YamlScalar $screenDiagnostics `
        "candidates_before_selected_priority")
$earliestPriorityRatio =
    [double](Read-YamlScalar $screenDiagnostics `
        "selected_at_earliest_priority_ratio")
$priorityTieNodes =
    [int](Read-YamlScalar $screenDiagnostics `
        "nodes_with_selected_priority_ties")
$selectedPriorityRankMean =
    [double](Read-YamlScalar $screenDiagnostics `
        "selected_priority_rank_mean")
$probeTasksExpected =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_tasks_expected")
$probeTasksMaterialized =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_tasks_materialized")
$probeTasksDropped =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_tasks_dropped")
$probeValidationErrors =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_task_validation_errors")
$probeTasksExecuted =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_tasks_executed")
$probeInvalidTasks =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_invalid_tasks")
$classifiedCandidates =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_classified_candidates")
$cardinalCandidates =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_cardinal_candidates")
$semiCardinalCandidates =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_semi_cardinal_candidates")
$nonCardinalCandidates =
    [int](Read-YamlScalar $screenDiagnostics `
        "same_cost_probe_non_cardinal_candidates")
$overflowNodes =
    [int](Read-YamlScalar $screenDiagnostics "overflow_nodes")
$corridorConstraints =
    [int](Read-YamlScalar $screenDiagnostics "corridor_constraints_materialized")
$screenPrioritization =
    Read-YamlScalar $screenDiagnostics "pc_prioritization_enabled"
$screenSelectionApplied =
    [int](Read-YamlScalar $screenDiagnostics "pc_selection_applied")
$pcPrioritization =
    Read-YamlScalar $pcDiagnostics "pc_prioritization_enabled"
$pcSelectionDecisions =
    [int](Read-YamlScalar $pcDiagnostics "pc_selection_decisions")
$pcSelectionApplied =
    [int](Read-YamlScalar $pcDiagnostics "pc_selection_applied")
$pcProbeInvalidTasks =
    [int](Read-YamlScalar $pcDiagnostics "same_cost_probe_invalid_tasks")
$pcClassifiedCandidates =
    [int](Read-YamlScalar $pcDiagnostics `
        "same_cost_probe_classified_candidates")
$pcCandidateCount =
    [int](Read-YamlScalar $pcDiagnostics "candidates_total")

if (-not (Test-Path -LiteralPath $baselineSolution) -or
    $screenSuccess -ne "true" -or $pcSuccess -ne "true") {
    throw "Baseline, PC screen, and PC modes must solve the regression case"
}
if ($baselineCost -ne $screenCost -or $baselineCost -ne $pcCost) {
    throw ("Cost mismatch: baseline=$baselineCost pc_screen=$screenCost " +
        "pc=$pcCost")
}
if ($screenEnumerationEnabled -ne "true") {
    throw "Conflict candidate enumeration mode flags are incorrect"
}
if ($enumerationRuns -lt 1 -or $candidateCount -lt 1) {
    throw "PC screen mode did not enumerate conflict candidates"
}
if ($multipleCandidateNodes -lt 1) {
    throw "Regression case did not expose a multi-candidate CT node"
}
if ($selectedChecks -ne $selectedPresent) {
    throw ("Selected conflict coverage failed: checks=$selectedChecks " +
        "present=$selectedPresent")
}
if ($earlierPriorityCandidates -ne 0 -or $earliestPriorityRatio -ne 1.0) {
    throw ("Original GACBS selected a non-earliest conflict: " +
        "earlier=$earlierPriorityCandidates ratio=$earliestPriorityRatio")
}
if ($priorityTieNodes -lt 1 -or $selectedPriorityRankMean -lt 1.0) {
    throw "Regression case did not expose deterministic priority-rank data"
}
if ($probeTasksExpected -ne 2 * $candidateCount) {
    throw ("Expected two same-cost probe tasks per candidate: " +
        "tasks=$probeTasksExpected candidates=$candidateCount")
}
if ($probeTasksMaterialized -ne $probeTasksExpected -or
    $probeTasksDropped -ne 0 -or $probeValidationErrors -ne 0) {
    throw ("Probe task materialization failed: expected=$probeTasksExpected " +
        "materialized=$probeTasksMaterialized dropped=$probeTasksDropped " +
        "validation_errors=$probeValidationErrors")
}
if ($probeTasksExecuted -ne $probeTasksMaterialized -or
    $probeInvalidTasks -ne 0) {
    throw ("Probe execution failed: materialized=$probeTasksMaterialized " +
        "executed=$probeTasksExecuted invalid=$probeInvalidTasks")
}
if ($classifiedCandidates -ne $candidateCount -or
    $cardinalCandidates + $semiCardinalCandidates +
        $nonCardinalCandidates -ne $classifiedCandidates) {
    throw ("Candidate classification failed: candidates=$candidateCount " +
        "classified=$classifiedCandidates cardinal=$cardinalCandidates " +
        "semi=$semiCardinalCandidates non=$nonCardinalCandidates")
}
if ($overflowNodes -ne 0) {
    throw "Regression case unexpectedly overflowed the candidate pool"
}
if ($corridorConstraints -ne 0) {
    throw "PC screen mode must not materialize corridor constraints"
}
if ($screenPrioritization -ne "false" -or
    $screenSelectionApplied -ne 0) {
    throw "PC screen mode unexpectedly applied conflict prioritization"
}
if ($pcPrioritization -ne "true" -or
    $pcSelectionDecisions -lt 1 -or
    $pcSelectionApplied -ne $pcSelectionDecisions) {
    throw ("PC mode did not apply every valid selection decision: " +
        "enabled=$pcPrioritization decisions=$pcSelectionDecisions " +
        "applied=$pcSelectionApplied")
}
if ($pcProbeInvalidTasks -ne 0 -or
    $pcClassifiedCandidates -ne $pcCandidateCount) {
    throw ("PC mode classification coverage failed: candidates=" +
        "$pcCandidateCount classified=$pcClassifiedCandidates " +
        "invalid=$pcProbeInvalidTasks")
}

Write-Host "GACBS-PC regression passed."
Write-Host "  optimal cost: $screenCost"
Write-Host "  enumeration runs: $enumerationRuns"
Write-Host "  candidates: $candidateCount"
Write-Host "  multi-candidate nodes: $multipleCandidateNodes"
Write-Host "  selected conflict coverage: $selectedPresent/$selectedChecks"
Write-Host "  earliest-priority tie nodes: $priorityTieNodes"
Write-Host "  mean selected rank within earliest tie: $selectedPriorityRankMean"
Write-Host "  probe tasks materialized: $probeTasksMaterialized"
Write-Host "  probe task validation errors: $probeValidationErrors"
Write-Host "  classified candidates: $classifiedCandidates"
Write-Host ("  cardinal/semi/non: $cardinalCandidates/" +
    "$semiCardinalCandidates/$nonCardinalCandidates")
Write-Host "  PC selection decisions applied: $pcSelectionApplied"
