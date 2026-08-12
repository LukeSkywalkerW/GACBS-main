param(
    [string]$ResultDirectory =
        "results/gacbs-pc-independent-screen-60s-seed1",
    [double]$TimeLimitSeconds = 60
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$resultPath = if ([IO.Path]::IsPathRooted($ResultDirectory)) {
    $ResultDirectory
} else {
    Join-Path $repositoryRoot $ResultDirectory
}

function Convert-ToBoolean($Value) {
    return ([string]$Value).Trim() -match '^(?i:true|1)$'
}

function Convert-ToDouble($Value) {
    if ([string]::IsNullOrWhiteSpace([string]$Value)) {
        return 0.0
    }
    return [double]::Parse(
        [string]$Value,
        [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture)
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

function Get-Median($Values) {
    $sorted = @($Values | Sort-Object)
    if ($sorted.Count -eq 0) {
        return 0.0
    }
    $middle = [Math]::Floor($sorted.Count / 2)
    if (($sorted.Count % 2) -eq 1) {
        return [double]$sorted[$middle]
    }
    return ([double]$sorted[$middle - 1] + [double]$sorted[$middle]) / 2.0
}

function Get-CaseKey($Row) {
    return @(
        $Row.map,
        $Row.scenario_type,
        $Row.agents,
        $Row.instance,
        $Row.repetition,
        $Row.seed
    ) -join "|"
}

function Get-Mean($Values) {
    $items = @($Values)
    if ($items.Count -eq 0) {
        return 0.0
    }
    return [double](($items | Measure-Object -Average).Average)
}

function Measure-Mode($Rows, [string]$Prefix) {
    $rowsArray = @($Rows)
    $successful = @($rowsArray | Where-Object {
        Convert-ToBoolean $_.final_success
    })
    $timedOut = @($rowsArray | Where-Object {
        Convert-ToBoolean $_.timed_out
    })
    $failedOther = $rowsArray.Count - $successful.Count - $timedOut.Count
    $par2Values = @($rowsArray | ForEach-Object {
        if (Convert-ToBoolean $_.final_success) {
            Convert-ToDouble $_.wall_seconds
        } else {
            2.0 * $TimeLimitSeconds
        }
    })
    return [ordered]@{
        "${Prefix}_cases" = $rowsArray.Count
        "${Prefix}_success" = $successful.Count
        "${Prefix}_timed_out" = $timedOut.Count
        "${Prefix}_failed_other" = $failedOther
        "${Prefix}_success_rate" = Round-Metric (
            Divide-OrZero $successful.Count $rowsArray.Count)
        "${Prefix}_timeout_rate" = Round-Metric (
            Divide-OrZero $timedOut.Count $rowsArray.Count)
        "${Prefix}_avg_success_seconds" = Round-Metric (Get-Mean @(
            $successful | ForEach-Object {
                Convert-ToDouble $_.wall_seconds
            }))
        "${Prefix}_par2_seconds" = Round-Metric (Get-Mean $par2Values)
        "${Prefix}_avg_success_nodes" = Round-Metric (Get-Mean @(
            $successful | ForEach-Object {
                Convert-ToDouble $_.high_level_nodes
            }))
        "${Prefix}_avg_success_splits" = Round-Metric (Get-Mean @(
            $successful | ForEach-Object {
                Convert-ToDouble $_.high_level_splits
            }))
    }
}

function Add-OrderedProperties($Target, $Properties) {
    foreach ($entry in $Properties.GetEnumerator()) {
        $Target[$entry.Key] = $entry.Value
    }
}

function Measure-ComparisonGroup(
    $BaselineRows,
    $ScreenRows,
    $PcRows,
    [string]$GroupLabel,
    [string]$Map,
    [string]$ScenarioType,
    $Agents
) {
    $screenIndex = @{}
    foreach ($row in $ScreenRows) {
        $screenIndex[(Get-CaseKey $row)] = $row
    }
    $pcIndex = @{}
    foreach ($row in $PcRows) {
        $pcIndex[(Get-CaseKey $row)] = $row
    }

    $result = [ordered]@{
        group = $GroupLabel
        map = $Map
        scenario_type = $ScenarioType
        agents = $Agents
    }
    Add-OrderedProperties $result (Measure-Mode $BaselineRows "gacbs")
    Add-OrderedProperties $result (Measure-Mode $ScreenRows "screen")
    Add-OrderedProperties $result (Measure-Mode $PcRows "pc")

    foreach ($targetName in @("screen", "pc")) {
        $targetIndex = if ($targetName -eq "screen") {
            $screenIndex
        } else {
            $pcIndex
        }
        $bothSuccess = 0
        $newSuccess = 0
        $lostSuccess = 0
        $costMismatch = 0
        $timeDeltas = @()
        $nodeDeltas = @()
        foreach ($baseline in $BaselineRows) {
            $key = Get-CaseKey $baseline
            $target = $targetIndex[$key]
            $baselineSuccess = Convert-ToBoolean $baseline.final_success
            $targetSuccess = Convert-ToBoolean $target.final_success
            if (-not $baselineSuccess -and $targetSuccess) {
                ++$newSuccess
            }
            if ($baselineSuccess -and -not $targetSuccess) {
                ++$lostSuccess
            }
            if ($baselineSuccess -and $targetSuccess) {
                ++$bothSuccess
                $timeDeltas += (
                    (Convert-ToDouble $target.wall_seconds) -
                    (Convert-ToDouble $baseline.wall_seconds))
                $nodeDeltas += (
                    (Convert-ToDouble $target.high_level_nodes) -
                    (Convert-ToDouble $baseline.high_level_nodes))
                if ([Math]::Abs(
                    (Convert-ToDouble $target.final_cost) -
                    (Convert-ToDouble $baseline.final_cost)
                ) -gt 1e-6) {
                    ++$costMismatch
                }
            }
        }
        $result["${targetName}_both_success"] = $bothSuccess
        $result["${targetName}_new_success"] = $newSuccess
        $result["${targetName}_lost_success"] = $lostSuccess
        $result["${targetName}_cost_mismatch"] = $costMismatch
        $result["${targetName}_mean_time_delta_seconds"] =
            Round-Metric (Get-Mean $timeDeltas)
        $result["${targetName}_median_time_delta_seconds"] =
            Round-Metric (Get-Median $timeDeltas)
        $result["${targetName}_mean_node_delta"] =
            Round-Metric (Get-Mean $nodeDeltas)
        $result["${targetName}_median_node_delta"] =
            Round-Metric (Get-Median $nodeDeltas)
    }
    return [pscustomobject]$result
}

$modeRows = @{}
$modeIndexes = @{}
foreach ($mode in @("gacbs", "gacbs_pc_screen", "gacbs_pc")) {
    $summaryPath = Join-Path (Join-Path $resultPath $mode) "summary.csv"
    if (-not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
        throw "Missing summary: $summaryPath"
    }
    $rows = @(Import-Csv -LiteralPath $summaryPath)
    if ($rows.Count -ne 205) {
        throw "Expected 205 rows in $summaryPath, found $($rows.Count)."
    }
    $modeRows[$mode] = $rows
    $index = @{}
    foreach ($row in $rows) {
        $key = Get-CaseKey $row
        if ($index.ContainsKey($key)) {
            throw "Duplicate case key in ${mode}: $key"
        }
        $index[$key] = $row
    }
    $modeIndexes[$mode] = $index
}

$baselineKeys = @($modeIndexes["gacbs"].Keys)
foreach ($mode in @("gacbs_pc_screen", "gacbs_pc")) {
    $missing = @($baselineKeys | Where-Object {
        -not $modeIndexes[$mode].ContainsKey($_)
    })
    if ($missing.Count -gt 0) {
        throw "$mode is missing $($missing.Count) paired cases."
    }
}

$pairedRows = foreach ($key in ($baselineKeys | Sort-Object)) {
    $baseline = $modeIndexes["gacbs"][$key]
    $screen = $modeIndexes["gacbs_pc_screen"][$key]
    $pc = $modeIndexes["gacbs_pc"][$key]
    $baselineSuccess = Convert-ToBoolean $baseline.final_success
    $screenSuccess = Convert-ToBoolean $screen.final_success
    $pcSuccess = Convert-ToBoolean $pc.final_success
    [pscustomobject][ordered]@{
        map = $baseline.map
        scenario_type = $baseline.scenario_type
        agents = [int]$baseline.agents
        instance = $baseline.instance
        repetition = $baseline.repetition
        seed = $baseline.seed
        gacbs_success = $baselineSuccess
        gacbs_timed_out = Convert-ToBoolean $baseline.timed_out
        gacbs_wall_seconds = Convert-ToDouble $baseline.wall_seconds
        gacbs_cost = $baseline.final_cost
        gacbs_nodes = $baseline.high_level_nodes
        gacbs_splits = $baseline.high_level_splits
        screen_success = $screenSuccess
        screen_timed_out = Convert-ToBoolean $screen.timed_out
        screen_wall_seconds = Convert-ToDouble $screen.wall_seconds
        screen_cost = $screen.final_cost
        screen_nodes = $screen.high_level_nodes
        screen_splits = $screen.high_level_splits
        pc_success = $pcSuccess
        pc_timed_out = Convert-ToBoolean $pc.timed_out
        pc_exit_code = $pc.exit_code
        pc_wall_seconds = Convert-ToDouble $pc.wall_seconds
        pc_cost = $pc.final_cost
        pc_nodes = $pc.high_level_nodes
        pc_splits = $pc.high_level_splits
        screen_new_success = (-not $baselineSuccess -and $screenSuccess)
        screen_lost_success = ($baselineSuccess -and -not $screenSuccess)
        pc_new_success = (-not $baselineSuccess -and $pcSuccess)
        pc_lost_success = ($baselineSuccess -and -not $pcSuccess)
        screen_time_delta_seconds = if ($baselineSuccess -and $screenSuccess) {
            Round-Metric (
                (Convert-ToDouble $screen.wall_seconds) -
                (Convert-ToDouble $baseline.wall_seconds))
        } else { "" }
        pc_time_delta_seconds = if ($baselineSuccess -and $pcSuccess) {
            Round-Metric (
                (Convert-ToDouble $pc.wall_seconds) -
                (Convert-ToDouble $baseline.wall_seconds))
        } else { "" }
        screen_node_delta = if ($baselineSuccess -and $screenSuccess) {
            (Convert-ToDouble $screen.high_level_nodes) -
                (Convert-ToDouble $baseline.high_level_nodes)
        } else { "" }
        pc_node_delta = if ($baselineSuccess -and $pcSuccess) {
            (Convert-ToDouble $pc.high_level_nodes) -
                (Convert-ToDouble $baseline.high_level_nodes)
        } else { "" }
        screen_cost_match = if ($baselineSuccess -and $screenSuccess) {
            [Math]::Abs(
                (Convert-ToDouble $screen.final_cost) -
                (Convert-ToDouble $baseline.final_cost)) -le 1e-6
        } else { "" }
        pc_cost_match = if ($baselineSuccess -and $pcSuccess) {
            [Math]::Abs(
                (Convert-ToDouble $pc.final_cost) -
                (Convert-ToDouble $baseline.final_cost)) -le 1e-6
        } else { "" }
    }
}

$pairedPath = Join-Path $resultPath "paired_comparison.csv"
$pairedRows |
    Export-Csv -LiteralPath $pairedPath -NoTypeInformation -Encoding utf8

$groupedRows = @(
    $modeRows["gacbs"] |
        Group-Object map, scenario_type, agents |
        ForEach-Object {
            $baselineGroup = @($_.Group)
            $keys = @($baselineGroup | ForEach-Object { Get-CaseKey $_ })
            $screenGroup = @($keys | ForEach-Object {
                $modeIndexes["gacbs_pc_screen"][$_]
            })
            $pcGroup = @($keys | ForEach-Object {
                $modeIndexes["gacbs_pc"][$_]
            })
            Measure-ComparisonGroup `
                $baselineGroup $screenGroup $pcGroup `
                "$($_.Group[0].map)/$($_.Group[0].scenario_type)/$($_.Group[0].agents)" `
                $_.Group[0].map $_.Group[0].scenario_type `
                ([int]$_.Group[0].agents)
        } |
        Sort-Object map, scenario_type, agents
)
$groupedPath = Join-Path $resultPath "comparison_by_map_scenario_agents.csv"
$groupedRows |
    Export-Csv -LiteralPath $groupedPath -NoTypeInformation -Encoding utf8

$overall = Measure-ComparisonGroup `
    $modeRows["gacbs"] $modeRows["gacbs_pc_screen"] $modeRows["gacbs_pc"] `
    "overall" "all" "all" "all"
$overallPath = Join-Path $resultPath "overall_comparison.csv"
@($overall) |
    Export-Csv -LiteralPath $overallPath -NoTypeInformation -Encoding utf8

$pcMetricRows = foreach ($mode in @("gacbs_pc_screen", "gacbs_pc")) {
    $rows = $modeRows[$mode]
    $decisions = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.pc_selection_decisions
    } | Measure-Object -Sum).Sum)
    $changed = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.pc_selection_differs_from_original
    } | Measure-Object -Sum).Sum)
    $upgrades = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.pc_class_upgrades
    } | Measure-Object -Sum).Sum)
    $toCardinal = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.pc_upgrades_to_cardinal
    } | Measure-Object -Sum).Sum)
    $candidates = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.conflict_candidates_total
    } | Measure-Object -Sum).Sum)
    $classified = [int64](($rows | ForEach-Object {
        Convert-ToDouble $_.same_cost_probe_classified_candidates
    } | Measure-Object -Sum).Sum)
    [pscustomobject][ordered]@{
        mode = $mode
        selection_decisions = $decisions
        conflict_replacements = $changed
        replacement_rate = Round-Metric (
            Divide-OrZero $changed $decisions)
        class_upgrades = $upgrades
        class_upgrade_rate = Round-Metric (
            Divide-OrZero $upgrades $decisions)
        upgrades_to_cardinal = $toCardinal
        candidates_total = $candidates
        classified_candidates = $classified
        classification_coverage = Round-Metric (
            Divide-OrZero $classified $candidates)
    }
}
$pcMetricsPath = Join-Path $resultPath "pc_metrics.csv"
$pcMetricRows |
    Export-Csv -LiteralPath $pcMetricsPath -NoTypeInformation -Encoding utf8

Write-Host "wrote: $pairedPath"
Write-Host "wrote: $groupedPath"
Write-Host "wrote: $overallPath"
Write-Host "wrote: $pcMetricsPath"
