param(
    [Parameter(Mandatory = $true)]
    [string]$InputSummary,
    [string]$OutputDirectory = ""
)

$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$inputPath = if ([IO.Path]::IsPathRooted($InputSummary)) {
    $InputSummary
} else {
    Join-Path $repositoryRoot $InputSummary
}
if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
    throw "Input summary not found: $inputPath"
}

$outputPath = if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    Split-Path -Parent $inputPath
} elseif ([IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
} else {
    Join-Path $repositoryRoot $OutputDirectory
}
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

function Convert-ToDouble($Value) {
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) {
        return 0.0
    }
    return [double]::Parse(
        [string]$Value,
        [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture)
}

function Convert-ToInt64($Value) {
    return [int64][Math]::Round((Convert-ToDouble $Value))
}

function Convert-ToBoolean($Value) {
    if ($Value -is [bool]) {
        return [bool]$Value
    }
    $text = ([string]$Value).Trim()
    if ($text -match '^(?i:true|false)$') {
        return [bool]::Parse($text)
    }
    return (Convert-ToInt64 $Value) -ne 0
}

function Divide-OrZero([double]$Numerator, [double]$Denominator) {
    if ($Denominator -eq 0.0) {
        return 0.0
    }
    return $Numerator / $Denominator
}

function Round-Metric([double]$Value) {
    return [Math]::Round($Value, 6)
}

function Get-WeightedRatioSum($Rows, [string]$RatioField, [string]$WeightField) {
    $sum = 0.0
    foreach ($row in $Rows) {
        $sum += (Convert-ToDouble $row.$RatioField) *
            (Convert-ToDouble $row.$WeightField)
    }
    return $sum
}

function Measure-CandidateGroup($Rows, [string]$GroupLabel) {
    $caseCount = @($Rows).Count
    $successful = @($Rows | Where-Object {
        Convert-ToBoolean $_.final_success
    }).Count
    $timedOut = @($Rows | Where-Object {
        Convert-ToBoolean $_.timed_out
    }).Count
    $enumerations = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidate_enumeration_runs
    } | Measure-Object -Sum).Sum)
    $candidates = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.conflict_candidates_total
    } | Measure-Object -Sum).Sum)
    $vertex = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.vertex_candidates
    } | Measure-Object -Sum).Sum)
    $edge = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.edge_candidates
    } | Measure-Object -Sum).Sum)
    $multiCandidateNodes = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.multi_candidate_nodes
    } | Measure-Object -Sum).Sum)
    $overflowNodes = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidate_pool_overflow_nodes
    } | Measure-Object -Sum).Sum)
    $droppedCandidates = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidate_pool_dropped
    } | Measure-Object -Sum).Sum)
    $selectedChecks = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_candidate_checks
    } | Measure-Object -Sum).Sum)
    $selectedPresent = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_candidate_present
    } | Measure-Object -Sum).Sum)
    $beforeSelected = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidates_before_selected_priority
    } | Measure-Object -Sum).Sum)
    $atSelected = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidates_at_selected_priority
    } | Measure-Object -Sum).Sum)
    $afterSelected = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidates_after_selected_priority
    } | Measure-Object -Sum).Sum)
    $tieNodes = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_tie_nodes
    } | Measure-Object -Sum).Sum)
    $rankSum = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_sum
    } | Measure-Object -Sum).Sum)
    $tieSizeSum = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_tie_size_sum
    } | Measure-Object -Sum).Sum)
    $firstInTie = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_first_in_priority_tie
    } | Measure-Object -Sum).Sum)
    $rank1 = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_1
    } | Measure-Object -Sum).Sum)
    $rank2To4 = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_2_to_4
    } | Measure-Object -Sum).Sum)
    $rank5To8 = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_5_to_8
    } | Measure-Object -Sum).Sum)
    $rank9Plus = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_9_plus
    } | Measure-Object -Sum).Sum)
    $probeExpected = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_tasks_expected
    } | Measure-Object -Sum).Sum)
    $probeMaterialized = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_tasks_materialized
    } | Measure-Object -Sum).Sum)
    $probeDropped = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_tasks_dropped
    } | Measure-Object -Sum).Sum)
    $probeValidationErrors = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_task_validation_errors
    } | Measure-Object -Sum).Sum)
    $probeExecuted = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_tasks_executed
    } | Measure-Object -Sum).Sum)
    $probeInvalid = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_invalid_tasks
    } | Measure-Object -Sum).Sum)
    $probeClassified = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_classified_candidates
    } | Measure-Object -Sum).Sum)
    $probeCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_cardinal_candidates
    } | Measure-Object -Sum).Sum)
    $probeSemiCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_semi_cardinal_candidates
    } | Measure-Object -Sum).Sum)
    $probeNonCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.same_cost_probe_non_cardinal_candidates
    } | Measure-Object -Sum).Sum)
    $pcSelectionDecisions = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.pc_selection_decisions
    } | Measure-Object -Sum).Sum)
    $pcSelectionApplied = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.pc_selection_applied
    } | Measure-Object -Sum).Sum)
    $pcSelectionChanged = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.pc_selection_differs_from_original
    } | Measure-Object -Sum).Sum)
    $pcClassUpgrades = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.pc_class_upgrades
    } | Measure-Object -Sum).Sum)
    $pcUpgradesToCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.pc_upgrades_to_cardinal
    } | Measure-Object -Sum).Sum)
    $originalCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.original_selected_cardinal
    } | Measure-Object -Sum).Sum)
    $originalSemiCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.original_selected_semi_cardinal
    } | Measure-Object -Sum).Sum)
    $originalNonCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.original_selected_non_cardinal
    } | Measure-Object -Sum).Sum)
    $bestCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.best_candidate_cardinal
    } | Measure-Object -Sum).Sum)
    $bestSemiCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.best_candidate_semi_cardinal
    } | Measure-Object -Sum).Sum)
    $bestNonCardinal = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.best_candidate_non_cardinal
    } | Measure-Object -Sum).Sum)
    $earliestWeighted = Get-WeightedRatioSum $Rows `
        "selected_at_earliest_priority_ratio" "selected_candidate_checks"
    $maxCandidates = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.candidates_per_node_max
    } | Measure-Object -Maximum).Maximum)
    $maxRank = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_rank_max
    } | Measure-Object -Maximum).Maximum)
    $maxTieSize = [int64](($Rows | ForEach-Object {
        Convert-ToInt64 $_.selected_priority_tie_size_max
    } | Measure-Object -Maximum).Maximum)

    return [PSCustomObject]@{
        group = $GroupLabel
        cases = $caseCount
        successful = $successful
        timed_out = $timedOut
        success_rate = Round-Metric (Divide-OrZero $successful $caseCount)
        timeout_rate = Round-Metric (Divide-OrZero $timedOut $caseCount)
        enumeration_nodes = $enumerations
        candidates_total = $candidates
        candidates_per_node = Round-Metric (
            Divide-OrZero $candidates $enumerations)
        multi_candidate_nodes = $multiCandidateNodes
        multi_candidate_node_ratio = Round-Metric (
            Divide-OrZero $multiCandidateNodes $enumerations)
        vertex_candidate_ratio = Round-Metric (
            Divide-OrZero $vertex $candidates)
        edge_candidate_ratio = Round-Metric (
            Divide-OrZero $edge $candidates)
        selected_candidate_coverage = Round-Metric (
            Divide-OrZero $selectedPresent $selectedChecks)
        candidates_before_selected_priority = $beforeSelected
        candidates_at_selected_priority = $atSelected
        candidates_after_selected_priority = $afterSelected
        selected_at_earliest_priority_ratio = Round-Metric (
            Divide-OrZero $earliestWeighted $selectedChecks)
        selected_priority_tie_nodes = $tieNodes
        selected_priority_tie_node_ratio = Round-Metric (
            Divide-OrZero $tieNodes $selectedChecks)
        selected_priority_rank_mean = Round-Metric (
            Divide-OrZero $rankSum $selectedPresent)
        selected_priority_tie_size_mean = Round-Metric (
            Divide-OrZero $tieSizeSum $selectedPresent)
        selected_first_in_priority_tie_ratio = Round-Metric (
            Divide-OrZero $firstInTie $selectedPresent)
        selected_priority_rank_1_ratio = Round-Metric (
            Divide-OrZero $rank1 $selectedPresent)
        selected_priority_rank_2_to_4_ratio = Round-Metric (
            Divide-OrZero $rank2To4 $selectedPresent)
        selected_priority_rank_5_to_8_ratio = Round-Metric (
            Divide-OrZero $rank5To8 $selectedPresent)
        selected_priority_rank_9_plus_ratio = Round-Metric (
            Divide-OrZero $rank9Plus $selectedPresent)
        candidates_per_node_max = $maxCandidates
        selected_priority_rank_max = $maxRank
        selected_priority_tie_size_max = $maxTieSize
        same_cost_probe_tasks_expected = $probeExpected
        same_cost_probe_tasks_materialized = $probeMaterialized
        same_cost_probe_materialization_ratio = Round-Metric (
            Divide-OrZero $probeMaterialized $probeExpected)
        same_cost_probe_tasks_dropped = $probeDropped
        same_cost_probe_task_validation_errors = $probeValidationErrors
        same_cost_probe_tasks_executed = $probeExecuted
        same_cost_probe_invalid_tasks = $probeInvalid
        same_cost_probe_classified_candidates = $probeClassified
        same_cost_probe_classification_coverage = Round-Metric (
            Divide-OrZero $probeClassified $candidates)
        same_cost_probe_cardinal_candidates = $probeCardinal
        same_cost_probe_semi_cardinal_candidates = $probeSemiCardinal
        same_cost_probe_non_cardinal_candidates = $probeNonCardinal
        same_cost_probe_cardinal_ratio = Round-Metric (
            Divide-OrZero $probeCardinal $probeClassified)
        same_cost_probe_semi_cardinal_ratio = Round-Metric (
            Divide-OrZero $probeSemiCardinal $probeClassified)
        same_cost_probe_non_cardinal_ratio = Round-Metric (
            Divide-OrZero $probeNonCardinal $probeClassified)
        pc_selection_decisions = $pcSelectionDecisions
        pc_selection_applied = $pcSelectionApplied
        pc_selection_differs_from_original = $pcSelectionChanged
        pc_selection_change_ratio = Round-Metric (
            Divide-OrZero $pcSelectionChanged $pcSelectionDecisions)
        pc_class_upgrades = $pcClassUpgrades
        pc_class_upgrade_ratio = Round-Metric (
            Divide-OrZero $pcClassUpgrades $pcSelectionDecisions)
        pc_upgrades_to_cardinal = $pcUpgradesToCardinal
        original_selected_cardinal = $originalCardinal
        original_selected_semi_cardinal = $originalSemiCardinal
        original_selected_non_cardinal = $originalNonCardinal
        best_candidate_cardinal = $bestCardinal
        best_candidate_semi_cardinal = $bestSemiCardinal
        best_candidate_non_cardinal = $bestNonCardinal
        overflow_nodes = $overflowNodes
        dropped_candidates = $droppedCandidates
    }
}

$rows = @(Import-Csv -LiteralPath $inputPath)
if ($rows.Count -eq 0) {
    throw "Input summary contains no data rows: $inputPath"
}

$requiredFields = @(
    "map",
    "agents",
    "candidate_enumeration_runs",
    "conflict_candidates_total",
    "selected_candidate_checks",
    "selected_candidate_present",
    "selected_priority_rank_sum",
    "selected_priority_tie_size_sum"
)
foreach ($field in $requiredFields) {
    if (-not ($rows[0].PSObject.Properties.Name -contains $field)) {
        throw "Required field is missing from input summary: $field"
    }
}

$overall = @(Measure-CandidateGroup $rows "overall")
$byMapAgents = @(
    $rows |
        Group-Object map, agents |
        ForEach-Object {
            $map = $_.Group[0].map
            $agents = [int]$_.Group[0].agents
            $measurement = Measure-CandidateGroup $_.Group "$map/$agents"
            $measurement | Add-Member -NotePropertyName map `
                -NotePropertyValue $map -PassThru |
                Add-Member -NotePropertyName agents `
                    -NotePropertyValue $agents -PassThru
        } |
        Sort-Object map, agents
)
$byMap = @(
    $rows |
        Group-Object map |
        ForEach-Object {
            $map = $_.Name
            $measurement = Measure-CandidateGroup $_.Group $map
            $measurement | Add-Member -NotePropertyName map `
                -NotePropertyValue $map -PassThru
        } |
        Sort-Object map
)
$byAgents = @(
    $rows |
        Group-Object agents |
        ForEach-Object {
            $agents = [int]$_.Name
            $measurement = Measure-CandidateGroup $_.Group "$agents agents"
            $measurement | Add-Member -NotePropertyName agents `
                -NotePropertyValue $agents -PassThru
        } |
        Sort-Object agents
)

$overallPath = Join-Path $outputPath "candidate_overall.csv"
$mapAgentsPath = Join-Path $outputPath "candidate_by_map_agents.csv"
$mapPath = Join-Path $outputPath "candidate_by_map.csv"
$agentsPath = Join-Path $outputPath "candidate_by_agents.csv"
$overall | Export-Csv -LiteralPath $overallPath -NoTypeInformation -Encoding utf8
$byMapAgents | Export-Csv -LiteralPath $mapAgentsPath `
    -NoTypeInformation -Encoding utf8
$byMap | Export-Csv -LiteralPath $mapPath -NoTypeInformation -Encoding utf8
$byAgents | Export-Csv -LiteralPath $agentsPath -NoTypeInformation -Encoding utf8

$o = $overall[0]
$report = @(
    "# GACBS-PC candidate screening report",
    "",
    "- Source: ``$inputPath``",
    "- Cases: $($o.cases)",
    "- Success rate: $([Math]::Round(100 * $o.success_rate, 2))%",
    "- Timeout rate: $([Math]::Round(100 * $o.timeout_rate, 2))%",
    "- Enumerated conflict-tree nodes: $($o.enumeration_nodes)",
    "- Conflict candidates: $($o.candidates_total)",
    "- Mean candidates per node: $($o.candidates_per_node)",
    "- Multi-candidate node ratio: $([Math]::Round(100 * $o.multi_candidate_node_ratio, 2))%",
    "- Selected-conflict coverage: $([Math]::Round(100 * $o.selected_candidate_coverage, 2))%",
    "- Candidates before selected priority: $($o.candidates_before_selected_priority)",
    "- Selected at earliest-priority ratio: $([Math]::Round(100 * $o.selected_at_earliest_priority_ratio, 2))%",
    "- Earliest-priority tie-node ratio: $([Math]::Round(100 * $o.selected_priority_tie_node_ratio, 2))%",
    "- Mean selected rank within earliest-priority tie: $($o.selected_priority_rank_mean)",
    "- Mean earliest-priority tie size: $($o.selected_priority_tie_size_mean)",
    "- Selected first-in-tie ratio: $([Math]::Round(100 * $o.selected_first_in_priority_tie_ratio, 2))%",
    "- Same-cost probe tasks expected: $($o.same_cost_probe_tasks_expected)",
    "- Same-cost probe tasks materialized: $($o.same_cost_probe_tasks_materialized)",
    "- Same-cost probe task validation errors: $($o.same_cost_probe_task_validation_errors)",
    "- Same-cost probe tasks executed: $($o.same_cost_probe_tasks_executed)",
    "- Same-cost probe invalid tasks: $($o.same_cost_probe_invalid_tasks)",
    "- Classified candidate coverage: $([Math]::Round(100 * $o.same_cost_probe_classification_coverage, 2))%",
    "- Cardinal candidate ratio: $([Math]::Round(100 * $o.same_cost_probe_cardinal_ratio, 2))%",
    "- Semi-cardinal candidate ratio: $([Math]::Round(100 * $o.same_cost_probe_semi_cardinal_ratio, 2))%",
    "- Non-cardinal candidate ratio: $([Math]::Round(100 * $o.same_cost_probe_non_cardinal_ratio, 2))%",
    "- PC selection decisions: $($o.pc_selection_decisions)",
    "- PC selection change ratio: $([Math]::Round(100 * $o.pc_selection_change_ratio, 2))%",
    "- PC class upgrade ratio: $([Math]::Round(100 * $o.pc_class_upgrade_ratio, 2))%",
    "- PC upgrades to cardinal: $($o.pc_upgrades_to_cardinal)",
    "- Candidate pool overflow nodes: $($o.overflow_nodes)",
    "- Dropped candidates: $($o.dropped_candidates)",
    "",
    "The CSV files in this directory contain the reproducible overall, map,",
    "agent-count, and map-by-agent-count aggregations. Ratios are weighted by",
    "their underlying node or candidate counts rather than averaged per case."
)
$reportPath = Join-Path $outputPath "candidate_screening_report.md"
$report | Set-Content -LiteralPath $reportPath -Encoding utf8

Write-Host "wrote candidate screening summaries:"
Write-Host "  $overallPath"
Write-Host "  $mapAgentsPath"
Write-Host "  $mapPath"
Write-Host "  $agentsPath"
Write-Host "  $reportPath"
