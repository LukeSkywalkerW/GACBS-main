param(
    [string]$JointResultDirectory =
        "results/gacbs-pc-corridor-joint-dense-60s-seed1-10inst",
    [string]$PriorDenseResultDirectory =
        "results/gacbs-corridor-dense-pilot-extension-60s-seed1-inst06-10",
    [double]$TimeLimitSeconds = 60
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepoPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path $repositoryRoot $Path
}

function To-Bool($Value) {
    return ([string]$Value).Trim() -match '^(?i:true|1)$'
}

function To-Double($Value) {
    if ([string]::IsNullOrWhiteSpace([string]$Value)) { return 0.0 }
    return [double]::Parse(
        [string]$Value,
        [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture)
}

function Ratio([double]$Numerator, [double]$Denominator) {
    if ($Denominator -eq 0.0) { return 0.0 }
    return [Math]::Round($Numerator / $Denominator, 6)
}

function Mean($Values) {
    $items = @($Values)
    if ($items.Count -eq 0) { return 0.0 }
    return [Math]::Round(
        [double](($items | Measure-Object -Average).Average), 6)
}

function Median($Values) {
    $items = @($Values | Sort-Object)
    if ($items.Count -eq 0) { return 0.0 }
    $middle = [Math]::Floor($items.Count / 2)
    if (($items.Count % 2) -eq 1) {
        return [Math]::Round([double]$items[$middle], 6)
    }
    return [Math]::Round(
        (([double]$items[$middle - 1]) + ([double]$items[$middle])) / 2.0,
        6)
}

function Case-Key($Row) {
    return @(
        $Row.map,
        $Row.scenario_type,
        $Row.agents,
        $Row.instance,
        $Row.repetition,
        $Row.seed
    ) -join '|'
}

function Group-Key($Row) {
    return @($Row.map, $Row.scenario_type, $Row.agents) -join '|'
}

function Load-Rows([string]$Path, [int]$Expected) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing summary: $Path"
    }
    $rows = @(Import-Csv -LiteralPath $Path)
    if ($rows.Count -ne $Expected) {
        throw "$Path expected $Expected rows, found $($rows.Count)."
    }
    $keys = @($rows | ForEach-Object { Case-Key $_ } | Sort-Object -Unique)
    if ($keys.Count -ne $Expected) {
        throw "$Path contains duplicate case keys."
    }
    return $rows
}

function Build-Index($Rows) {
    $index = @{}
    foreach ($row in $Rows) {
        $key = Case-Key $row
        if ($index.ContainsKey($key)) {
            throw "Duplicate case key: $key"
        }
        $index[$key] = $row
    }
    return $index
}

function Convert-Prior-Row($Row, [string]$Prefix) {
    return [pscustomobject][ordered]@{
        map = $Row.map
        scenario_type = $Row.scenario_type
        agents = $Row.agents
        instance = $Row.instance
        repetition = $Row.repetition
        seed = $Row.seed
        final_success = $Row."${Prefix}_success"
        timed_out = $Row."${Prefix}_timed_out"
        wall_seconds = $Row."${Prefix}_wall_seconds"
        high_level_nodes = $Row."${Prefix}_nodes"
        high_level_splits = $Row."${Prefix}_splits"
        final_cost = $Row."${Prefix}_cost"
    }
}

function Add-Mode-Metrics($Result, $Rows, [string]$Prefix) {
    $all = @($Rows)
    $success = @($all | Where-Object { To-Bool $_.final_success })
    $timedOut = @($all | Where-Object { To-Bool $_.timed_out })
    $par2 = @($all | ForEach-Object {
        if (To-Bool $_.final_success) {
            To-Double $_.wall_seconds
        } else {
            2.0 * $TimeLimitSeconds
        }
    })
    $Result["${Prefix}_cases"] = $all.Count
    $Result["${Prefix}_success"] = $success.Count
    $Result["${Prefix}_timed_out"] = $timedOut.Count
    $Result["${Prefix}_failed_other"] =
        $all.Count - $success.Count - $timedOut.Count
    $Result["${Prefix}_success_rate"] = Ratio $success.Count $all.Count
    $Result["${Prefix}_timeout_rate"] = Ratio $timedOut.Count $all.Count
    $Result["${Prefix}_avg_success_seconds"] = Mean @(
        $success | ForEach-Object { To-Double $_.wall_seconds })
    $Result["${Prefix}_par2_seconds"] = Mean $par2
    $Result["${Prefix}_avg_success_nodes"] = Mean @(
        $success | ForEach-Object { To-Double $_.high_level_nodes })
    $Result["${Prefix}_avg_success_splits"] = Mean @(
        $success | ForEach-Object { To-Double $_.high_level_splits })
}

function Add-Comparison-Metrics(
    $Result,
    $BaselineRows,
    $TargetRows,
    [string]$Prefix
) {
    $targetByKey = Build-Index $TargetRows
    $both = 0
    $new = 0
    $lost = 0
    $costMismatch = 0
    $timeDelta = @()
    $timeRatio = @()
    $nodeDelta = @()
    $nodeRatio = @()
    foreach ($base in $BaselineRows) {
        $key = Case-Key $base
        if (-not $targetByKey.ContainsKey($key)) {
            throw "$Prefix is missing paired case: $key"
        }
        $target = $targetByKey[$key]
        $baseSuccess = To-Bool $base.final_success
        $targetSuccess = To-Bool $target.final_success
        if (-not $baseSuccess -and $targetSuccess) { ++$new }
        if ($baseSuccess -and -not $targetSuccess) { ++$lost }
        if ($baseSuccess -and $targetSuccess) {
            ++$both
            $baseTime = To-Double $base.wall_seconds
            $targetTime = To-Double $target.wall_seconds
            $baseNodes = To-Double $base.high_level_nodes
            $targetNodes = To-Double $target.high_level_nodes
            $timeDelta += $targetTime - $baseTime
            $nodeDelta += $targetNodes - $baseNodes
            if ($baseTime -gt 0) { $timeRatio += $targetTime / $baseTime }
            if ($baseNodes -gt 0) { $nodeRatio += $targetNodes / $baseNodes }
            if ([Math]::Abs(
                    (To-Double $target.final_cost) -
                    (To-Double $base.final_cost)) -gt 1e-6) {
                ++$costMismatch
            }
        }
    }
    $Result["${Prefix}_both_success"] = $both
    $Result["${Prefix}_new_success"] = $new
    $Result["${Prefix}_lost_success"] = $lost
    $Result["${Prefix}_cost_mismatch"] = $costMismatch
    $Result["${Prefix}_mean_time_delta_seconds"] = Mean $timeDelta
    $Result["${Prefix}_median_time_delta_seconds"] = Median $timeDelta
    $Result["${Prefix}_mean_time_ratio"] = Mean $timeRatio
    $Result["${Prefix}_median_time_ratio"] = Median $timeRatio
    $Result["${Prefix}_mean_node_delta"] = Mean $nodeDelta
    $Result["${Prefix}_median_node_delta"] = Median $nodeDelta
    $Result["${Prefix}_mean_node_ratio"] = Mean $nodeRatio
    $Result["${Prefix}_median_node_ratio"] = Median $nodeRatio
}

function Sum-Field($Rows, [string]$Field) {
    return [int64](($Rows | ForEach-Object {
        To-Double $_.$Field
    } | Measure-Object -Sum).Sum)
}

function New-Method-Metrics($Rows, [string]$Group) {
    $pcDecisions = Sum-Field $Rows "pc_selection_decisions"
    $pcChanged = Sum-Field $Rows "pc_selection_differs_from_original"
    $corridorAttempts = Sum-Field $Rows "corridor_reasoning_attempts"
    $corridorGeometry = Sum-Field $Rows "corridor_geometric_candidates"
    $corridorSafe = Sum-Field $Rows "corridor_safe_interval_candidates"
    $corridorAccepted = Sum-Field $Rows "corridor_accepted"
    $jointDecisions = Sum-Field $Rows "joint_selection_decisions"
    $jointChanged = Sum-Field $Rows "joint_selection_differs_from_pc"
    $jointGeometry = Sum-Field $Rows "joint_geometric_candidates"
    $jointSelectedGeometry =
        Sum-Field $Rows "joint_selected_geometric_candidates"
    $jointValidations =
        Sum-Field $Rows "joint_selected_geometry_validations"
    $jointSafe =
        Sum-Field $Rows "joint_selected_safe_interval_candidates"
    $jointAccepted =
        Sum-Field $Rows "joint_selected_corridor_accepted"
    return [pscustomobject][ordered]@{
        group = $Group
        cases = @($Rows).Count
        pc_selection_decisions = $pcDecisions
        pc_selection_differs_from_original = $pcChanged
        pc_change_ratio = Ratio $pcChanged $pcDecisions
        pc_class_upgrades = Sum-Field $Rows "pc_class_upgrades"
        pc_upgrades_to_cardinal = Sum-Field $Rows "pc_upgrades_to_cardinal"
        corridor_attempts = $corridorAttempts
        corridor_geometric_candidates = $corridorGeometry
        corridor_safe_candidates = $corridorSafe
        corridor_accepted = $corridorAccepted
        corridor_geometric_per_attempt =
            Ratio $corridorGeometry $corridorAttempts
        corridor_safe_per_geometric = Ratio $corridorSafe $corridorGeometry
        corridor_accepted_per_safe = Ratio $corridorAccepted $corridorSafe
        joint_selection_decisions = $jointDecisions
        joint_selection_differs_from_pc = $jointChanged
        joint_change_ratio = Ratio $jointChanged $jointDecisions
        joint_geometric_candidates = $jointGeometry
        joint_selected_geometric_candidates = $jointSelectedGeometry
        joint_selected_geometry_validations = $jointValidations
        joint_selected_safe_candidates = $jointSafe
        joint_selected_corridor_accepted = $jointAccepted
        joint_selected_geometry_ratio =
            Ratio $jointSelectedGeometry $jointDecisions
        joint_safe_per_validation = Ratio $jointSafe $jointValidations
        joint_accepted_per_safe = Ratio $jointAccepted $jointSafe
        joint_selected_cardinal = Sum-Field $Rows "joint_selected_cardinal"
        joint_selected_semi_cardinal =
            Sum-Field $Rows "joint_selected_semi_cardinal"
        joint_selected_non_cardinal =
            Sum-Field $Rows "joint_selected_non_cardinal"
    }
}

$jointPath = Resolve-RepoPath $JointResultDirectory
$priorPath = Resolve-RepoPath $PriorDenseResultDirectory

$sequentialRows = Load-Rows (
    Join-Path $jointPath "gacbs_pc_corridor\summary.csv") 230
$jointRows = Load-Rows (
    Join-Path $jointPath "gacbs_pc_corridor_joint\summary.csv") 230
$pcPairs = Load-Rows (Join-Path $priorPath "pc_paired_10inst.csv") 230
$corridorPairs =
    Load-Rows (Join-Path $priorPath "corridor_paired_10inst.csv") 230

$pcBaselineRows = @($pcPairs | ForEach-Object {
    Convert-Prior-Row $_ "baseline"
})
$pcRows = @($pcPairs | ForEach-Object {
    Convert-Prior-Row $_ "pc"
})
$corridorBaselineRows = @($corridorPairs | ForEach-Object {
    Convert-Prior-Row $_ "baseline"
})
$screenRows = @($corridorPairs | ForEach-Object {
    Convert-Prior-Row $_ "screen"
})
$corridorRows = @($corridorPairs | ForEach-Object {
    Convert-Prior-Row $_ "corridor"
})

$allModes = [ordered]@{
    gacbs_pc_baseline = $pcBaselineRows
    gacbs_pc = $pcRows
    gacbs_corridor_baseline = $corridorBaselineRows
    gacbs_corridor_screen = $screenRows
    gacbs_corridor = $corridorRows
    gacbs_pc_corridor = $sequentialRows
    gacbs_pc_corridor_joint = $jointRows
}

$overallRows = @()
foreach ($entry in $allModes.GetEnumerator()) {
    $metrics = [ordered]@{
        mode = $entry.Key
        comparison_note = if ($entry.Key -match "baseline|gacbs_pc$|screen$|gacbs_corridor$") {
            "prior batch on the same 230 case keys"
        } else {
            "current joint-comparison batch"
        }
    }
    Add-Mode-Metrics $metrics $entry.Value "metric"
    $overallRows += [pscustomobject]$metrics
}
$overallRows | Export-Csv -LiteralPath (
    Join-Path $jointPath "joint_overall.csv") `
    -NoTypeInformation -Encoding utf8

$comparisonDefinitions = @(
    @("pc_vs_gacbs", $pcBaselineRows, $pcRows,
        "prior matched PC-family batch"),
    @("corridor_vs_gacbs", $corridorBaselineRows, $corridorRows,
        "prior matched Corridor-family batch"),
    @("sequential_vs_pc", $pcRows, $sequentialRows,
        "same case keys, different batches"),
    @("joint_vs_pc", $pcRows, $jointRows,
        "same case keys, different batches"),
    @("sequential_vs_corridor", $corridorRows, $sequentialRows,
        "same case keys, different batches"),
    @("joint_vs_corridor", $corridorRows, $jointRows,
        "same case keys, different batches"),
    @("joint_vs_sequential", $sequentialRows, $jointRows,
        "same current batch and executable")
)
$comparisonRows = @()
foreach ($definition in $comparisonDefinitions) {
    $metrics = [ordered]@{
        comparison = $definition[0]
        comparison_note = $definition[3]
    }
    Add-Comparison-Metrics $metrics $definition[1] $definition[2] "paired"
    $comparisonRows += [pscustomobject]$metrics
}
$comparisonRows | Export-Csv -LiteralPath (
    Join-Path $jointPath "joint_pairwise_comparison.csv") `
    -NoTypeInformation -Encoding utf8

$groupKeys = @($jointRows | ForEach-Object { Group-Key $_ } |
    Sort-Object -Unique)
$groupRows = @()
foreach ($groupKey in $groupKeys) {
    $parts = $groupKey -split '\|'
    $metrics = [ordered]@{
        map = $parts[0]
        scenario_type = $parts[1]
        agents = $parts[2]
    }
    $groupModes = @{}
    foreach ($entry in $allModes.GetEnumerator()) {
        $groupModes[$entry.Key] = @($entry.Value | Where-Object {
            (Group-Key $_) -eq $groupKey
        })
        Add-Mode-Metrics $metrics $groupModes[$entry.Key] $entry.Key
    }
    Add-Comparison-Metrics $metrics $groupModes.gacbs_pc `
        $groupModes.gacbs_pc_corridor "sequential_vs_pc"
    Add-Comparison-Metrics $metrics $groupModes.gacbs_pc `
        $groupModes.gacbs_pc_corridor_joint "joint_vs_pc"
    Add-Comparison-Metrics $metrics $groupModes.gacbs_pc_corridor `
        $groupModes.gacbs_pc_corridor_joint "joint_vs_sequential"
    $groupRows += [pscustomobject]$metrics
}
$groupRows | Export-Csv -LiteralPath (
    Join-Path $jointPath "joint_comparison_by_map_scenario_agents.csv") `
    -NoTypeInformation -Encoding utf8

$methodRows = @(
    New-Method-Metrics $sequentialRows "gacbs_pc_corridor/overall"
    New-Method-Metrics $jointRows "gacbs_pc_corridor_joint/overall"
)
foreach ($groupKey in $groupKeys) {
    $methodRows += New-Method-Metrics @(
        $sequentialRows | Where-Object { (Group-Key $_) -eq $groupKey }
    ) "gacbs_pc_corridor/$groupKey"
    $methodRows += New-Method-Metrics @(
        $jointRows | Where-Object { (Group-Key $_) -eq $groupKey }
    ) "gacbs_pc_corridor_joint/$groupKey"
}
$methodRows | Export-Csv -LiteralPath (
    Join-Path $jointPath "joint_method_metrics.csv") `
    -NoTypeInformation -Encoding utf8

$sequentialIndex = Build-Index $sequentialRows
$jointIndex = Build-Index $jointRows
$pcIndex = Build-Index $pcRows
$corridorIndex = Build-Index $corridorRows
$pairedRows = @()
foreach ($base in $pcBaselineRows) {
    $key = Case-Key $base
    $pc = $pcIndex[$key]
    $corridor = $corridorIndex[$key]
    $sequential = $sequentialIndex[$key]
    $joint = $jointIndex[$key]
    $pairedRows += [pscustomobject][ordered]@{
        map = $base.map
        scenario_type = $base.scenario_type
        agents = $base.agents
        instance = $base.instance
        repetition = $base.repetition
        seed = $base.seed
        gacbs_success = $base.final_success
        pc_success = $pc.final_success
        corridor_success = $corridor.final_success
        sequential_success = $sequential.final_success
        joint_success = $joint.final_success
        gacbs_cost = $base.final_cost
        pc_cost = $pc.final_cost
        corridor_cost = $corridor.final_cost
        sequential_cost = $sequential.final_cost
        joint_cost = $joint.final_cost
        pc_wall_seconds = $pc.wall_seconds
        corridor_wall_seconds = $corridor.wall_seconds
        sequential_wall_seconds = $sequential.wall_seconds
        joint_wall_seconds = $joint.wall_seconds
        pc_nodes = $pc.high_level_nodes
        corridor_nodes = $corridor.high_level_nodes
        sequential_nodes = $sequential.high_level_nodes
        joint_nodes = $joint.high_level_nodes
        sequential_corridor_accepted = $sequential.corridor_accepted
        joint_corridor_accepted = $joint.corridor_accepted
        joint_selection_differs_from_pc =
            $joint.joint_selection_differs_from_pc
    }
}
$pairedRows | Export-Csv -LiteralPath (
    Join-Path $jointPath "joint_casewise_comparison.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "wrote joint dense-comparison reports in: $jointPath"
