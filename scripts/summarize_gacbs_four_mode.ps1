param(
    [string]$CorridorResultDirectory =
        "results/gacbs-corridor-independent-screen-60s-seed1",
    [string]$PcResultDirectory =
        "results/gacbs-pc-independent-screen-60s-seed1",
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
    return [double]::Parse([string]$Value,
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
    return [Math]::Round([double](($items | Measure-Object -Average).Average), 6)
}

function Median($Values) {
    $items = @($Values | Sort-Object)
    if ($items.Count -eq 0) { return 0.0 }
    $middle = [Math]::Floor($items.Count / 2)
    if (($items.Count % 2) -eq 1) { return [double]$items[$middle] }
    return [Math]::Round((([double]$items[$middle - 1]) +
        ([double]$items[$middle])) / 2.0, 6)
}

function Case-Key($Row) {
    return @($Row.map, $Row.scenario_type, $Row.agents, $Row.instance,
        $Row.repetition, $Row.seed) -join '|'
}

function Add-ModeMetrics($Result, $Rows, [string]$Prefix) {
    $all = @($Rows)
    $success = @($all | Where-Object { To-Bool $_.final_success })
    $timedOut = @($all | Where-Object { To-Bool $_.timed_out })
    $par2 = @($all | ForEach-Object {
        if (To-Bool $_.final_success) { To-Double $_.wall_seconds }
        else { 2.0 * $TimeLimitSeconds }
    })
    $Result["${Prefix}_cases"] = $all.Count
    $Result["${Prefix}_success"] = $success.Count
    $Result["${Prefix}_timed_out"] = $timedOut.Count
    $Result["${Prefix}_failed_other"] = $all.Count - $success.Count - $timedOut.Count
    $Result["${Prefix}_success_rate"] = Ratio $success.Count $all.Count
    $Result["${Prefix}_timeout_rate"] = Ratio $timedOut.Count $all.Count
    $Result["${Prefix}_avg_success_seconds"] = Mean @($success | ForEach-Object { To-Double $_.wall_seconds })
    $Result["${Prefix}_par2_seconds"] = Mean $par2
    $Result["${Prefix}_avg_success_nodes"] = Mean @($success | ForEach-Object { To-Double $_.high_level_nodes })
    $Result["${Prefix}_avg_success_splits"] = Mean @($success | ForEach-Object { To-Double $_.high_level_splits })
}

function Add-ComparisonMetrics($Result, $BaselineRows, $TargetRows,
    [string]$Prefix) {
    $targetByKey = @{}
    foreach ($row in $TargetRows) { $targetByKey[(Case-Key $row)] = $row }
    $both = 0; $new = 0; $lost = 0; $costMismatch = 0
    $timeDelta = @(); $nodeDelta = @()
    foreach ($base in $BaselineRows) {
        $target = $targetByKey[(Case-Key $base)]
        $baseSuccess = To-Bool $base.final_success
        $targetSuccess = To-Bool $target.final_success
        if (-not $baseSuccess -and $targetSuccess) { ++$new }
        if ($baseSuccess -and -not $targetSuccess) { ++$lost }
        if ($baseSuccess -and $targetSuccess) {
            ++$both
            $timeDelta += (To-Double $target.wall_seconds) - (To-Double $base.wall_seconds)
            $nodeDelta += (To-Double $target.high_level_nodes) - (To-Double $base.high_level_nodes)
            if ([Math]::Abs((To-Double $target.final_cost) -
                    (To-Double $base.final_cost)) -gt 1e-6) { ++$costMismatch }
        }
    }
    $Result["${Prefix}_both_success"] = $both
    $Result["${Prefix}_new_success"] = $new
    $Result["${Prefix}_lost_success"] = $lost
    $Result["${Prefix}_cost_mismatch"] = $costMismatch
    $Result["${Prefix}_mean_time_delta_seconds"] = Mean $timeDelta
    $Result["${Prefix}_median_time_delta_seconds"] = Median $timeDelta
    $Result["${Prefix}_mean_node_delta"] = Mean $nodeDelta
    $Result["${Prefix}_median_node_delta"] = Median $nodeDelta
}

function Add-CorridorFunnel($Result, $Rows, [string]$Prefix) {
    $attempts = [double](($Rows | ForEach-Object { To-Double $_.corridor_reasoning_attempts } | Measure-Object -Sum).Sum)
    $geometric = [double](($Rows | ForEach-Object { To-Double $_.corridor_geometric_candidates } | Measure-Object -Sum).Sum)
    $safe = [double](($Rows | ForEach-Object { To-Double $_.corridor_safe_interval_candidates } | Measure-Object -Sum).Sum)
    $accepted = [double](($Rows | ForEach-Object { To-Double $_.corridor_accepted } | Measure-Object -Sum).Sum)
    $Result["${Prefix}_corridor_attempts"] = [int64]$attempts
    $Result["${Prefix}_geometric_candidates"] = [int64]$geometric
    $Result["${Prefix}_safe_interval_candidates"] = [int64]$safe
    $Result["${Prefix}_accepted"] = [int64]$accepted
    $Result["${Prefix}_geometric_per_attempt"] = Ratio $geometric $attempts
    $Result["${Prefix}_safe_per_geometric"] = Ratio $safe $geometric
    $Result["${Prefix}_accepted_per_safe"] = Ratio $accepted $safe
    $Result["${Prefix}_accepted_per_geometric"] = Ratio $accepted $geometric
}

$corridorPath = Resolve-RepoPath $CorridorResultDirectory
$pcPath = Resolve-RepoPath $PcResultDirectory
$fileMap = [ordered]@{
    gacbs = Join-Path $corridorPath 'gacbs\summary.csv'
    screen = Join-Path $corridorPath 'gacbs_corridor_screen\summary.csv'
    corridor = Join-Path $corridorPath 'gacbs_corridor\summary.csv'
    pc = Join-Path $pcPath 'gacbs_pc\summary.csv'
}
$modes = @{}
$indexes = @{}
foreach ($name in $fileMap.Keys) {
    if (-not (Test-Path -LiteralPath $fileMap[$name])) {
        throw "Missing summary for ${name}: $($fileMap[$name])"
    }
    $rows = @(Import-Csv -LiteralPath $fileMap[$name])
    if ($rows.Count -ne 205) { throw "Expected 205 rows for $name, found $($rows.Count)." }
    $modes[$name] = $rows
    $index = @{}
    foreach ($row in $rows) { $index[(Case-Key $row)] = $row }
    $indexes[$name] = $index
}

$baseKeys = @($indexes.gacbs.Keys)
foreach ($name in @('screen', 'corridor', 'pc')) {
    $missing = @($baseKeys | Where-Object { -not $indexes[$name].ContainsKey($_) })
    if ($missing.Count -gt 0) { throw "$name missing $($missing.Count) paired cases." }
}

$paired = foreach ($key in ($baseKeys | Sort-Object)) {
    $b = $indexes.gacbs[$key]; $s = $indexes.screen[$key]
    $c = $indexes.corridor[$key]; $p = $indexes.pc[$key]
    $result = [ordered]@{ map=$b.map; scenario_type=$b.scenario_type
        agents=[int]$b.agents; instance=$b.instance; repetition=$b.repetition; seed=$b.seed }
    foreach ($pair in @(@('gacbs',$b), @('screen',$s), @('corridor',$c), @('pc',$p))) {
        $prefix = $pair[0]; $row = $pair[1]
        $result["${prefix}_success"] = To-Bool $row.final_success
        $result["${prefix}_timed_out"] = To-Bool $row.timed_out
        $result["${prefix}_exit_code"] = $row.exit_code
        $result["${prefix}_wall_seconds"] = To-Double $row.wall_seconds
        $result["${prefix}_cost"] = $row.final_cost
        $result["${prefix}_nodes"] = $row.high_level_nodes
        $result["${prefix}_splits"] = $row.high_level_splits
    }
    foreach ($pair in @(@('screen',$s), @('corridor',$c), @('pc',$p))) {
        $prefix = $pair[0]; $row = $pair[1]
        $both = (To-Bool $b.final_success) -and (To-Bool $row.final_success)
        $result["${prefix}_new_success"] = (-not (To-Bool $b.final_success)) -and (To-Bool $row.final_success)
        $result["${prefix}_lost_success"] = (To-Bool $b.final_success) -and (-not (To-Bool $row.final_success))
        $result["${prefix}_time_delta_seconds"] = if ($both) { [Math]::Round((To-Double $row.wall_seconds) - (To-Double $b.wall_seconds),6) } else { '' }
        $result["${prefix}_node_delta"] = if ($both) { (To-Double $row.high_level_nodes) - (To-Double $b.high_level_nodes) } else { '' }
        $result["${prefix}_cost_match"] = if ($both) { [Math]::Abs((To-Double $row.final_cost) - (To-Double $b.final_cost)) -le 1e-6 } else { '' }
    }
    [pscustomobject]$result
}
$paired | Export-Csv -LiteralPath (Join-Path $corridorPath 'four_mode_paired_comparison.csv') -NoTypeInformation -Encoding utf8

function Build-SummaryRow($BaseRows, $ScreenRows, $CorridorRows, $PcRows,
    [string]$Group, [string]$Map, [string]$Scenario, $Agents) {
    $result = [ordered]@{group=$Group;map=$Map;scenario_type=$Scenario;agents=$Agents}
    Add-ModeMetrics $result $BaseRows 'gacbs'
    Add-ModeMetrics $result $ScreenRows 'screen'
    Add-ModeMetrics $result $CorridorRows 'corridor'
    Add-ModeMetrics $result $PcRows 'pc'
    Add-ComparisonMetrics $result $BaseRows $ScreenRows 'screen'
    Add-ComparisonMetrics $result $BaseRows $CorridorRows 'corridor'
    Add-ComparisonMetrics $result $BaseRows $PcRows 'pc'
    Add-CorridorFunnel $result $ScreenRows 'screen'
    Add-CorridorFunnel $result $CorridorRows 'corridor'
    return [pscustomobject]$result
}

$byGroup = @($modes.gacbs | Group-Object map,scenario_type,agents | ForEach-Object {
    $base = @($_.Group); $keys = @($base | ForEach-Object { Case-Key $_ })
    Build-SummaryRow $base @($keys | ForEach-Object {$indexes.screen[$_]}) `
        @($keys | ForEach-Object {$indexes.corridor[$_]}) `
        @($keys | ForEach-Object {$indexes.pc[$_]}) `
        "$($base[0].map)/$($base[0].scenario_type)/$($base[0].agents)" `
        $base[0].map $base[0].scenario_type ([int]$base[0].agents)
} | Sort-Object map,scenario_type,agents)
$byGroup | Export-Csv -LiteralPath (Join-Path $corridorPath 'four_mode_comparison_by_map_scenario_agents.csv') -NoTypeInformation -Encoding utf8

$overall = Build-SummaryRow $modes.gacbs $modes.screen $modes.corridor $modes.pc 'overall' 'all' 'all' 'all'
@($overall) | Export-Csv -LiteralPath (Join-Path $corridorPath 'four_mode_overall.csv') -NoTypeInformation -Encoding utf8
Write-Host "wrote four-mode comparison files in: $corridorPath"
