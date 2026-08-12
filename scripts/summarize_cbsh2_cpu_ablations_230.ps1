param(
    [string]$ResultDirectory =
        "results/cbsh2-cpu-ablations-230-60s",
    [double]$TimeLimitSeconds = 60
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$resultPath = if ([IO.Path]::IsPathRooted($ResultDirectory)) {
    $ResultDirectory
} else {
    Join-Path $repositoryRoot $ResultDirectory
}
$summaryPath = Join-Path $resultPath "summary.csv"
if (-not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    throw "Combined summary not found: $summaryPath"
}

$rows = @(Import-Csv -LiteralPath $summaryPath)
$modes = @("cpu_pc", "cpu_corridor", "cpu_pc_corridor")
foreach ($mode in $modes) {
    $count = @($rows | Where-Object { $_.mode -eq $mode }).Count
    if ($count -ne 230) {
        throw "Expected 230 rows for $mode, found $count."
    }
}

function Get-Mean([object[]]$Values) {
    $numbers = @($Values | Where-Object {
        $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_)
    } | ForEach-Object { [double]$_ })
    if ($numbers.Count -eq 0) {
        return ""
    }
    return [Math]::Round(
        ($numbers | Measure-Object -Average).Average, 6)
}

$overall = @()
foreach ($mode in $modes) {
    $modeRows = @($rows | Where-Object { $_.mode -eq $mode })
    $successRows = @($modeRows | Where-Object {
        $_.final_success -eq "true"
    })
    $timeoutRows = @($modeRows | Where-Object {
        $_.timed_out -eq "true"
    })
    $par2 = @($modeRows | ForEach-Object {
        if ($_.final_success -eq "true") {
            [double]$_.solver_runtime_seconds
        } else {
            2.0 * $TimeLimitSeconds
        }
    })
    $overall += [PSCustomObject]@{
        mode = $mode
        cases = $modeRows.Count
        successes = $successRows.Count
        timeouts = $timeoutRows.Count
        other_failures =
            $modeRows.Count - $successRows.Count - $timeoutRows.Count
        success_rate = [Math]::Round(
            $successRows.Count / $modeRows.Count, 6)
        timeout_rate = [Math]::Round(
            $timeoutRows.Count / $modeRows.Count, 6)
        par2_seconds = Get-Mean $par2
        mean_success_solver_runtime_seconds =
            Get-Mean @($successRows.solver_runtime_seconds)
        mean_success_high_level_expanded =
            Get-Mean @($successRows.high_level_expanded)
        mean_success_low_level_expanded =
            Get-Mean @($successRows.low_level_expanded)
    }
}
$overall | Export-Csv -LiteralPath (Join-Path $resultPath "overall.csv") `
    -NoTypeInformation -Encoding utf8

$indexed = @{}
foreach ($row in $rows) {
    $key = "{0}|{1}|{2}|{3}" -f
        $row.map, $row.scenario_type, $row.agents, $row.instance
    if (-not $indexed.ContainsKey($key)) {
        $indexed[$key] = @{}
    }
    $indexed[$key][$row.mode] = $row
}

$casewise = @()
foreach ($key in ($indexed.Keys | Sort-Object)) {
    $entry = $indexed[$key]
    if (@($modes | Where-Object { -not $entry.ContainsKey($_) }).Count -gt 0) {
        continue
    }
    $pc = $entry["cpu_pc"]
    $corridor = $entry["cpu_corridor"]
    $joint = $entry["cpu_pc_corridor"]
    $casewise += [PSCustomObject]@{
        map = $pc.map
        scenario_type = $pc.scenario_type
        agents = $pc.agents
        instance = $pc.instance
        cpu_pc_success = $pc.final_success
        cpu_corridor_success = $corridor.final_success
        cpu_pc_corridor_success = $joint.final_success
        cpu_pc_cost = $pc.final_cost
        cpu_corridor_cost = $corridor.final_cost
        cpu_pc_corridor_cost = $joint.final_cost
        all_success = (
            $pc.final_success -eq "true" -and
            $corridor.final_success -eq "true" -and
            $joint.final_success -eq "true")
        cost_consistent_when_all_success = (
            $pc.final_success -eq "true" -and
            $corridor.final_success -eq "true" -and
            $joint.final_success -eq "true" -and
            [string]$pc.final_cost -eq [string]$corridor.final_cost -and
            [string]$pc.final_cost -eq [string]$joint.final_cost)
        cpu_pc_runtime = $pc.solver_runtime_seconds
        cpu_corridor_runtime = $corridor.solver_runtime_seconds
        cpu_pc_corridor_runtime = $joint.solver_runtime_seconds
        cpu_pc_hl_expanded = $pc.high_level_expanded
        cpu_corridor_hl_expanded = $corridor.high_level_expanded
        cpu_pc_corridor_hl_expanded = $joint.high_level_expanded
    }
}
$casewise | Export-Csv -LiteralPath (
    Join-Path $resultPath "casewise_comparison.csv") `
    -NoTypeInformation -Encoding utf8

$byGroup = @()
foreach ($group in ($rows | Group-Object map, scenario_type, agents, mode)) {
    $groupRows = @($group.Group)
    $successRows = @($groupRows | Where-Object {
        $_.final_success -eq "true"
    })
    $timeoutRows = @($groupRows | Where-Object {
        $_.timed_out -eq "true"
    })
    $first = $groupRows[0]
    $byGroup += [PSCustomObject]@{
        map = $first.map
        scenario_type = $first.scenario_type
        agents = $first.agents
        mode = $first.mode
        cases = $groupRows.Count
        successes = $successRows.Count
        timeouts = $timeoutRows.Count
        mean_success_solver_runtime_seconds =
            Get-Mean @($successRows.solver_runtime_seconds)
        mean_success_high_level_expanded =
            Get-Mean @($successRows.high_level_expanded)
    }
}
$byGroup | Sort-Object map, scenario_type, agents, mode |
    Export-Csv -LiteralPath (
        Join-Path $resultPath "comparison_by_map_scenario_agents.csv") `
        -NoTypeInformation -Encoding utf8

Write-Host "CBSH2 CPU ablation summaries complete"
