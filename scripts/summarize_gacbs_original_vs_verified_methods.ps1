param(
    [string]$OriginalResultDirectory =
        "results/gacbs-original-verified-comparison-60s-seed1-10inst",
    [string]$VerifiedResultDirectory =
        "results/gacbs-verified-corridor-comparison-60s-seed1-10inst",
    [double]$TimeLimitSeconds = 60
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$originalPath = if ([IO.Path]::IsPathRooted($OriginalResultDirectory)) {
    $OriginalResultDirectory
} else {
    Join-Path $repositoryRoot $OriginalResultDirectory
}
$verifiedPath = if ([IO.Path]::IsPathRooted($VerifiedResultDirectory)) {
    $VerifiedResultDirectory
} else {
    Join-Path $repositoryRoot $VerifiedResultDirectory
}

function Load-Rows {
    param([string]$Path, [string]$Mode)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing summary for $Mode`: $Path"
    }
    $rows = @(Import-Csv -LiteralPath $Path)
    if ($rows.Count -ne 230) {
        throw "Expected 230 rows for $Mode, found $($rows.Count)."
    }
    return $rows
}

function Case-Key {
    param($Row)
    return ("{0}|{1}|{2}|{3}|{4}|{5}" -f
        $Row.map, $Row.scenario_type, $Row.agents, $Row.instance,
        $Row.repetition, $Row.seed)
}

function Mean {
    param([object[]]$Values)
    if ($Values.Count -eq 0) { return 0.0 }
    return [double](($Values | Measure-Object -Average).Average)
}

function Median {
    param([object[]]$Values)
    if ($Values.Count -eq 0) { return 0.0 }
    $sorted = @($Values | Sort-Object)
    $middle = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 1) {
        return [double]$sorted[$middle]
    }
    return ([double]$sorted[$middle - 1] +
        [double]$sorted[$middle]) / 2.0
}

function New-Overall {
    param([string]$Mode, [object[]]$Rows)
    $success = @($Rows | Where-Object { $_.final_success -eq "true" })
    $timeouts = @($Rows | Where-Object { $_.timed_out -eq "true" })
    $other = $Rows.Count - $success.Count - $timeouts.Count
    $par2Total = 0.0
    foreach ($row in $Rows) {
        $par2Total += if ($row.final_success -eq "true") {
            [double]$row.wall_seconds
        } else {
            2.0 * $TimeLimitSeconds
        }
    }
    return [PSCustomObject]@{
        mode = $Mode
        cases = $Rows.Count
        success = $success.Count
        timed_out = $timeouts.Count
        failed_other = $other
        success_rate = $success.Count / $Rows.Count
        timeout_rate = $timeouts.Count / $Rows.Count
        avg_success_seconds = Mean @(
            $success | ForEach-Object { [double]$_.wall_seconds })
        par2_seconds = $par2Total / $Rows.Count
        avg_success_nodes = Mean @(
            $success | ForEach-Object { [double]$_.high_level_nodes })
        avg_success_splits = Mean @(
            $success | ForEach-Object { [double]$_.high_level_splits })
    }
}

function New-Pairwise {
    param(
        [string]$Name,
        [object[]]$Baseline,
        [object[]]$Method,
        [System.Collections.ArrayList]$CasewiseRows
    )
    $baselineByKey = @{}
    foreach ($row in $Baseline) {
        $baselineByKey[(Case-Key $row)] = $row
    }
    $both = 0
    $new = 0
    $lost = 0
    $mismatch = 0
    $timeDelta = @()
    $nodeDelta = @()
    foreach ($row in $Method) {
        $key = Case-Key $row
        $base = $baselineByKey[$key]
        if ($null -eq $base) {
            throw "Unpaired case in $Name`: $key"
        }
        $baseSuccess = $base.final_success -eq "true"
        $methodSuccess = $row.final_success -eq "true"
        $status = "both_failed"
        if ($baseSuccess -and $methodSuccess) {
            $both += 1
            $status = "both_success"
            if ([int]$base.final_cost -ne [int]$row.final_cost) {
                $mismatch += 1
                $status = "cost_mismatch"
            }
            $timeDelta += [double]$row.wall_seconds -
                [double]$base.wall_seconds
            $nodeDelta += [double]$row.high_level_nodes -
                [double]$base.high_level_nodes
        } elseif (-not $baseSuccess -and $methodSuccess) {
            $new += 1
            $status = "new_success"
        } elseif ($baseSuccess -and -not $methodSuccess) {
            $lost += 1
            $status = "lost_success"
        }
        [void]$CasewiseRows.Add([PSCustomObject]@{
            comparison = $Name
            map = $row.map
            scenario_type = $row.scenario_type
            agents = $row.agents
            instance = $row.instance
            repetition = $row.repetition
            seed = $row.seed
            status = $status
            baseline_success = $base.final_success
            method_success = $row.final_success
            baseline_cost = $base.final_cost
            method_cost = $row.final_cost
            baseline_seconds = $base.wall_seconds
            method_seconds = $row.wall_seconds
            baseline_nodes = $base.high_level_nodes
            method_nodes = $row.high_level_nodes
        })
    }
    return [PSCustomObject]@{
        comparison = $Name
        paired_both_success = $both
        paired_new_success = $new
        paired_lost_success = $lost
        paired_cost_mismatch = $mismatch
        paired_mean_time_delta_seconds = Mean $timeDelta
        paired_median_time_delta_seconds = Median $timeDelta
        paired_mean_node_delta = Mean $nodeDelta
        paired_median_node_delta = Median $nodeDelta
    }
}

$rowsByMode = @{
    gacbs = Load-Rows `
        (Join-Path $originalPath "gacbs/summary.csv") "gacbs"
    gacbs_pc = Load-Rows `
        (Join-Path $verifiedPath "gacbs_pc/summary.csv") "gacbs_pc"
    gacbs_corridor_verified = Load-Rows `
        (Join-Path $verifiedPath `
            "gacbs_corridor_verified/summary.csv") `
        "gacbs_corridor_verified"
    gacbs_pc_corridor_verified = Load-Rows `
        (Join-Path $verifiedPath `
            "gacbs_pc_corridor_verified/summary.csv") `
        "gacbs_pc_corridor_verified"
}
$modes = @(
    "gacbs",
    "gacbs_pc",
    "gacbs_corridor_verified",
    "gacbs_pc_corridor_verified"
)

$overall = foreach ($mode in $modes) {
    New-Overall $mode $rowsByMode[$mode]
}
$overall | Export-Csv -LiteralPath `
    (Join-Path $originalPath "four_mode_overall.csv") `
    -NoTypeInformation -Encoding utf8

$casewise = [System.Collections.ArrayList]::new()
$pairwise = @(
    New-Pairwise "pc_vs_gacbs" `
        $rowsByMode.gacbs $rowsByMode.gacbs_pc $casewise
    New-Pairwise "corridor_verified_vs_gacbs" `
        $rowsByMode.gacbs $rowsByMode.gacbs_corridor_verified $casewise
    New-Pairwise "pc_corridor_verified_vs_gacbs" `
        $rowsByMode.gacbs `
        $rowsByMode.gacbs_pc_corridor_verified $casewise
    New-Pairwise "pc_corridor_verified_vs_pc" `
        $rowsByMode.gacbs_pc `
        $rowsByMode.gacbs_pc_corridor_verified $casewise
)
$pairwise | Export-Csv -LiteralPath `
    (Join-Path $originalPath "four_mode_pairwise_comparison.csv") `
    -NoTypeInformation -Encoding utf8
$casewise | Export-Csv -LiteralPath `
    (Join-Path $originalPath "four_mode_casewise_comparison.csv") `
    -NoTypeInformation -Encoding utf8

$byGroup = @()
foreach ($mode in $modes) {
    foreach ($group in ($rowsByMode[$mode] |
            Group-Object map, scenario_type, agents)) {
        $metric = New-Overall $mode @($group.Group)
        $first = $group.Group[0]
        $byGroup += [PSCustomObject]@{
            mode = $mode
            map = $first.map
            scenario_type = $first.scenario_type
            agents = $first.agents
            cases = $metric.cases
            success = $metric.success
            timed_out = $metric.timed_out
            failed_other = $metric.failed_other
            success_rate = $metric.success_rate
            timeout_rate = $metric.timeout_rate
            avg_success_seconds = $metric.avg_success_seconds
            par2_seconds = $metric.par2_seconds
            avg_success_nodes = $metric.avg_success_nodes
            avg_success_splits = $metric.avg_success_splits
        }
    }
}
$byGroup | Export-Csv -LiteralPath `
    (Join-Path $originalPath `
        "four_mode_comparison_by_map_scenario_agents.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "GACBS original versus verified methods summary complete"
