param(
    [string]$ExtensionResultDirectory =
        "results/gacbs-corridor-dense-pilot-extension-60s-seed1-inst06-10",
    [string]$PcResultDirectory =
        "results/gacbs-pc-independent-screen-60s-seed1",
    [string]$CorridorResultDirectory =
        "results/gacbs-corridor-independent-screen-60s-seed1",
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

function Instance-Number($Row) {
    $match = [regex]::Match([string]$Row.instance, '-(\d+)\.yaml$')
    if (-not $match.Success) {
        throw "Cannot parse instance number: $($Row.instance)"
    }
    return [int]$match.Groups[1].Value
}

function Load-Rows([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing summary: $Path"
    }
    return @(Import-Csv -LiteralPath $Path)
}

function Select-Target-Slice(
    $Rows,
    $TargetGroups,
    [int]$FirstInstance,
    [int]$LastInstance
) {
    return @($Rows | Where-Object {
        $TargetGroups.ContainsKey((Group-Key $_)) -and
        (Instance-Number $_) -ge $FirstInstance -and
        (Instance-Number $_) -le $LastInstance
    })
}

function Assert-Unique-Keys($Rows, [string]$Label, [int]$Expected) {
    $all = @($Rows)
    if ($all.Count -ne $Expected) {
        throw "$Label expected $Expected rows, found $($all.Count)."
    }
    $unique = @($all | ForEach-Object { Case-Key $_ } | Sort-Object -Unique)
    if ($unique.Count -ne $Expected) {
        throw "$Label contains duplicate case keys."
    }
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

function Add-Corridor-Funnel($Result, $Rows, [string]$Prefix) {
    $attempts = [double](($Rows | ForEach-Object {
        To-Double $_.corridor_reasoning_attempts
    } | Measure-Object -Sum).Sum)
    $geometric = [double](($Rows | ForEach-Object {
        To-Double $_.corridor_geometric_candidates
    } | Measure-Object -Sum).Sum)
    $safe = [double](($Rows | ForEach-Object {
        To-Double $_.corridor_safe_interval_candidates
    } | Measure-Object -Sum).Sum)
    $accepted = [double](($Rows | ForEach-Object {
        To-Double $_.corridor_accepted
    } | Measure-Object -Sum).Sum)
    $Result["${Prefix}_corridor_attempts"] = [int64]$attempts
    $Result["${Prefix}_geometric_candidates"] = [int64]$geometric
    $Result["${Prefix}_safe_interval_candidates"] = [int64]$safe
    $Result["${Prefix}_accepted"] = [int64]$accepted
    $Result["${Prefix}_geometric_per_attempt"] = Ratio $geometric $attempts
    $Result["${Prefix}_safe_per_geometric"] = Ratio $safe $geometric
    $Result["${Prefix}_accepted_per_safe"] = Ratio $accepted $safe
    $Result["${Prefix}_accepted_per_geometric"] =
        Ratio $accepted $geometric
}

$extensionPath = Resolve-RepoPath $ExtensionResultDirectory
$pcPath = Resolve-RepoPath $PcResultDirectory
$corridorPath = Resolve-RepoPath $CorridorResultDirectory

$targetGroups = @{}
foreach ($definition in @(
    @("maze-32-32-2", "even", @(8, 10, 12)),
    @("maze-32-32-2", "random", @(8, 12, 16, 20)),
    @("random-32-32-20", "even", @(20, 24, 28, 32)),
    @("random-32-32-20", "random", @(20, 24, 28, 32)),
    @("warehouse-10-20-10-2-1", "even", @(20, 24, 28, 32)),
    @("warehouse-10-20-10-2-1", "random", @(20, 24, 28, 32))
)) {
    foreach ($agents in $definition[2]) {
        $targetGroups[
            @($definition[0], $definition[1], $agents) -join '|'
        ] = $true
    }
}
if ($targetGroups.Count -ne 23) {
    throw "Expected 23 target groups, found $($targetGroups.Count)."
}

$oldPcBase = Select-Target-Slice (
    Load-Rows (Join-Path $pcPath "gacbs\summary.csv")
) $targetGroups 1 5
$oldPc = Select-Target-Slice (
    Load-Rows (Join-Path $pcPath "gacbs_pc\summary.csv")
) $targetGroups 1 5
$oldCorridorBase = Select-Target-Slice (
    Load-Rows (Join-Path $corridorPath "gacbs\summary.csv")
) $targetGroups 1 5
$oldScreen = Select-Target-Slice (
    Load-Rows (Join-Path $corridorPath "gacbs_corridor_screen\summary.csv")
) $targetGroups 1 5
$oldCorridor = Select-Target-Slice (
    Load-Rows (Join-Path $corridorPath "gacbs_corridor\summary.csv")
) $targetGroups 1 5

$newBase = Select-Target-Slice (
    Load-Rows (Join-Path $extensionPath "gacbs\summary.csv")
) $targetGroups 6 10
$newScreen = Select-Target-Slice (
    Load-Rows (Join-Path $extensionPath "gacbs_corridor_screen\summary.csv")
) $targetGroups 6 10
$newCorridor = Select-Target-Slice (
    Load-Rows (Join-Path $extensionPath "gacbs_corridor\summary.csv")
) $targetGroups 6 10
$newPc = Select-Target-Slice (
    Load-Rows (Join-Path $extensionPath "gacbs_pc\summary.csv")
) $targetGroups 6 10

foreach ($pair in @(
    @("old PC baseline", $oldPcBase),
    @("old PC", $oldPc),
    @("old corridor baseline", $oldCorridorBase),
    @("old corridor screen", $oldScreen),
    @("old corridor", $oldCorridor),
    @("new shared baseline", $newBase),
    @("new corridor screen", $newScreen),
    @("new corridor", $newCorridor),
    @("new PC", $newPc)
)) {
    Assert-Unique-Keys $pair[1] $pair[0] 115
}

$pcBase = @($oldPcBase) + @($newBase)
$pcRows = @($oldPc) + @($newPc)
$corridorBase = @($oldCorridorBase) + @($newBase)
$screenRows = @($oldScreen) + @($newScreen)
$corridorRows = @($oldCorridor) + @($newCorridor)

foreach ($pair in @(
    @("10-instance PC baseline", $pcBase),
    @("10-instance PC", $pcRows),
    @("10-instance corridor baseline", $corridorBase),
    @("10-instance corridor screen", $screenRows),
    @("10-instance corridor", $corridorRows)
)) {
    Assert-Unique-Keys $pair[1] $pair[0] 230
}

$pcIndex = Build-Index $pcRows
$pcPaired = foreach ($base in ($pcBase | Sort-Object `
        map, scenario_type, {[int]$_.agents}, instance)) {
    $key = Case-Key $base
    if (-not $pcIndex.ContainsKey($key)) {
        throw "PC missing paired case: $key"
    }
    $target = $pcIndex[$key]
    $both = (To-Bool $base.final_success) -and
        (To-Bool $target.final_success)
    [pscustomobject][ordered]@{
        map = $base.map
        scenario_type = $base.scenario_type
        agents = [int]$base.agents
        instance = $base.instance
        repetition = $base.repetition
        seed = $base.seed
        baseline_source = if ((Instance-Number $base) -le 5) {
            "pc-independent"
        } else {
            "dense-extension"
        }
        baseline_success = To-Bool $base.final_success
        pc_success = To-Bool $target.final_success
        baseline_timed_out = To-Bool $base.timed_out
        pc_timed_out = To-Bool $target.timed_out
        pc_new_success = (-not (To-Bool $base.final_success)) -and
            (To-Bool $target.final_success)
        pc_lost_success = (To-Bool $base.final_success) -and
            (-not (To-Bool $target.final_success))
        baseline_wall_seconds = To-Double $base.wall_seconds
        pc_wall_seconds = To-Double $target.wall_seconds
        pc_time_delta_seconds = if ($both) {
            [Math]::Round(
                (To-Double $target.wall_seconds) -
                (To-Double $base.wall_seconds), 6)
        } else { "" }
        baseline_nodes = $base.high_level_nodes
        pc_nodes = $target.high_level_nodes
        pc_node_delta = if ($both) {
            (To-Double $target.high_level_nodes) -
                (To-Double $base.high_level_nodes)
        } else { "" }
        baseline_splits = $base.high_level_splits
        pc_splits = $target.high_level_splits
        baseline_cost = $base.final_cost
        pc_cost = $target.final_cost
        pc_cost_match = if ($both) {
            [Math]::Abs(
                (To-Double $target.final_cost) -
                (To-Double $base.final_cost)) -le 1e-6
        } else { "" }
    }
}
$pcPaired | Export-Csv -LiteralPath (
    Join-Path $extensionPath "pc_paired_10inst.csv"
) -NoTypeInformation -Encoding utf8

$screenIndex = Build-Index $screenRows
$corridorIndex = Build-Index $corridorRows
$corridorPaired = foreach ($base in ($corridorBase | Sort-Object `
        map, scenario_type, {[int]$_.agents}, instance)) {
    $key = Case-Key $base
    if (-not $screenIndex.ContainsKey($key) -or
        -not $corridorIndex.ContainsKey($key)) {
        throw "Corridor modes missing paired case: $key"
    }
    $screen = $screenIndex[$key]
    $corridor = $corridorIndex[$key]
    $baseSuccess = To-Bool $base.final_success
    $screenSuccess = To-Bool $screen.final_success
    $corridorSuccess = To-Bool $corridor.final_success
    $screenBoth = $baseSuccess -and $screenSuccess
    $corridorBoth = $baseSuccess -and $corridorSuccess
    [pscustomobject][ordered]@{
        map = $base.map
        scenario_type = $base.scenario_type
        agents = [int]$base.agents
        instance = $base.instance
        repetition = $base.repetition
        seed = $base.seed
        baseline_source = if ((Instance-Number $base) -le 5) {
            "corridor-independent"
        } else {
            "dense-extension"
        }
        baseline_success = $baseSuccess
        screen_success = $screenSuccess
        corridor_success = $corridorSuccess
        baseline_timed_out = To-Bool $base.timed_out
        screen_timed_out = To-Bool $screen.timed_out
        corridor_timed_out = To-Bool $corridor.timed_out
        screen_new_success = (-not $baseSuccess) -and $screenSuccess
        screen_lost_success = $baseSuccess -and (-not $screenSuccess)
        corridor_new_success = (-not $baseSuccess) -and $corridorSuccess
        corridor_lost_success = $baseSuccess -and (-not $corridorSuccess)
        baseline_wall_seconds = To-Double $base.wall_seconds
        screen_wall_seconds = To-Double $screen.wall_seconds
        corridor_wall_seconds = To-Double $corridor.wall_seconds
        screen_time_delta_seconds = if ($screenBoth) {
            [Math]::Round(
                (To-Double $screen.wall_seconds) -
                (To-Double $base.wall_seconds), 6)
        } else { "" }
        corridor_time_delta_seconds = if ($corridorBoth) {
            [Math]::Round(
                (To-Double $corridor.wall_seconds) -
                (To-Double $base.wall_seconds), 6)
        } else { "" }
        baseline_nodes = $base.high_level_nodes
        screen_nodes = $screen.high_level_nodes
        corridor_nodes = $corridor.high_level_nodes
        screen_node_delta = if ($screenBoth) {
            (To-Double $screen.high_level_nodes) -
                (To-Double $base.high_level_nodes)
        } else { "" }
        corridor_node_delta = if ($corridorBoth) {
            (To-Double $corridor.high_level_nodes) -
                (To-Double $base.high_level_nodes)
        } else { "" }
        baseline_splits = $base.high_level_splits
        screen_splits = $screen.high_level_splits
        corridor_splits = $corridor.high_level_splits
        baseline_cost = $base.final_cost
        screen_cost = $screen.final_cost
        corridor_cost = $corridor.final_cost
        screen_cost_match = if ($screenBoth) {
            [Math]::Abs(
                (To-Double $screen.final_cost) -
                (To-Double $base.final_cost)) -le 1e-6
        } else { "" }
        corridor_cost_match = if ($corridorBoth) {
            [Math]::Abs(
                (To-Double $corridor.final_cost) -
                (To-Double $base.final_cost)) -le 1e-6
        } else { "" }
        screen_attempts = $screen.corridor_reasoning_attempts
        screen_geometric = $screen.corridor_geometric_candidates
        screen_safe = $screen.corridor_safe_interval_candidates
        screen_accepted = $screen.corridor_accepted
        corridor_attempts = $corridor.corridor_reasoning_attempts
        corridor_geometric = $corridor.corridor_geometric_candidates
        corridor_safe = $corridor.corridor_safe_interval_candidates
        corridor_accepted = $corridor.corridor_accepted
    }
}
$corridorPaired | Export-Csv -LiteralPath (
    Join-Path $extensionPath "corridor_paired_10inst.csv"
) -NoTypeInformation -Encoding utf8

function Build-Pc-Summary(
    $BaseRows,
    $TargetRows,
    [string]$Group,
    [string]$Map,
    [string]$Scenario,
    $Agents
) {
    $result = [ordered]@{
        group = $Group
        map = $Map
        scenario_type = $Scenario
        agents = $Agents
        baseline_note =
            "instances 1-5 use PC-independent GACBS; 6-10 use dense-extension GACBS"
    }
    Add-Mode-Metrics $result $BaseRows "gacbs"
    Add-Mode-Metrics $result $TargetRows "pc"
    Add-Comparison-Metrics $result $BaseRows $TargetRows "pc"
    return [pscustomobject]$result
}

function Build-Corridor-Summary(
    $BaseRows,
    $ScreenRowsForGroup,
    $CorridorRowsForGroup,
    [string]$Group,
    [string]$Map,
    [string]$Scenario,
    $Agents
) {
    $result = [ordered]@{
        group = $Group
        map = $Map
        scenario_type = $Scenario
        agents = $Agents
        baseline_note =
            "instances 1-5 use Corridor-independent GACBS; 6-10 use dense-extension GACBS"
    }
    Add-Mode-Metrics $result $BaseRows "gacbs"
    Add-Mode-Metrics $result $ScreenRowsForGroup "screen"
    Add-Mode-Metrics $result $CorridorRowsForGroup "corridor"
    Add-Comparison-Metrics $result $BaseRows $ScreenRowsForGroup "screen"
    Add-Comparison-Metrics $result $BaseRows $CorridorRowsForGroup "corridor"
    Add-Corridor-Funnel $result $ScreenRowsForGroup "screen"
    Add-Corridor-Funnel $result $CorridorRowsForGroup "corridor"
    return [pscustomobject]$result
}

$pcIndex = Build-Index $pcRows
$pcSummary = @($pcBase |
    Group-Object map, scenario_type, agents |
    ForEach-Object {
        $base = @($_.Group)
        $keys = @($base | ForEach-Object { Case-Key $_ })
        Build-Pc-Summary `
            $base `
            @($keys | ForEach-Object { $pcIndex[$_] }) `
            "$($base[0].map)/$($base[0].scenario_type)/$($base[0].agents)" `
            $base[0].map `
            $base[0].scenario_type `
            ([int]$base[0].agents)
    } |
    Sort-Object map, scenario_type, {[int]$_.agents})
$pcSummary += Build-Pc-Summary `
    $pcBase $pcRows "overall" "all" "all" "all"
$pcSummary | Export-Csv -LiteralPath (
    Join-Path $extensionPath "pc_summary_10inst.csv"
) -NoTypeInformation -Encoding utf8

$screenIndex = Build-Index $screenRows
$corridorIndex = Build-Index $corridorRows
$corridorSummary = @($corridorBase |
    Group-Object map, scenario_type, agents |
    ForEach-Object {
        $base = @($_.Group)
        $keys = @($base | ForEach-Object { Case-Key $_ })
        Build-Corridor-Summary `
            $base `
            @($keys | ForEach-Object { $screenIndex[$_] }) `
            @($keys | ForEach-Object { $corridorIndex[$_] }) `
            "$($base[0].map)/$($base[0].scenario_type)/$($base[0].agents)" `
            $base[0].map `
            $base[0].scenario_type `
            ([int]$base[0].agents)
    } |
    Sort-Object map, scenario_type, {[int]$_.agents})
$corridorSummary += Build-Corridor-Summary `
    $corridorBase $screenRows $corridorRows `
    "overall" "all" "all" "all"
$corridorSummary | Export-Csv -LiteralPath (
    Join-Path $extensionPath "corridor_summary_10inst.csv"
) -NoTypeInformation -Encoding utf8

function Build-Status-Row(
    [string]$Family,
    [string]$Mode,
    [string]$Role,
    $Rows,
    [string]$SourceNote
) {
    $result = [ordered]@{
        comparison_family = $Family
        mode = $Mode
        role = $Role
        source_note = $SourceNote
    }
    Add-Mode-Metrics $result $Rows "metric"
    return [pscustomobject]$result
}

$status = @(
    Build-Status-Row "pc" "gacbs" "baseline" $pcBase `
        "1-5 PC-independent; 6-10 dense-extension"
    Build-Status-Row "pc" "gacbs_pc" "target" $pcRows `
        "1-5 PC-independent; 6-10 dense-extension"
    Build-Status-Row "corridor" "gacbs" "baseline" $corridorBase `
        "1-5 Corridor-independent; 6-10 dense-extension"
    Build-Status-Row "corridor" "gacbs_corridor_screen" "screen" $screenRows `
        "1-5 Corridor-independent; 6-10 dense-extension"
    Build-Status-Row "corridor" "gacbs_corridor" "target" $corridorRows `
        "1-5 Corridor-independent; 6-10 dense-extension"
)
$status | Export-Csv -LiteralPath (
    Join-Path $extensionPath "four_mode_status_10inst.csv"
) -NoTypeInformation -Encoding utf8

Write-Host "wrote 10-instance dense-pilot reports in: $extensionPath"
