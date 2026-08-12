param(
    [string]$ResultRoot = (
        Join-Path $PSScriptRoot `
            "..\results\gacbs-paper-protocol-random25-675-local4060-60s-seed1"
    )
)

$ErrorActionPreference = "Stop"

$modes = @(
    [pscustomobject]@{ Directory = "cpu_cbs"; Label = "CPUCBS" },
    [pscustomobject]@{ Directory = "gacbs"; Label = "GACBS" },
    [pscustomobject]@{ Directory = "gacbs_pc"; Label = "GACBS-PC" },
    [pscustomobject]@{
        Directory = "gacbs_pc_corridor_verified"
        Label = "GACBS-PC-Corridor-Verified"
    }
)

$mapOrder = @{
    "maze-32-32-2" = 0
    "Paris_1_256" = 1
    "w_woundedcoast" = 2
}

function Get-CaseKey {
    param([object]$Row)
    return "$($Row.map)|$($Row.scenario_type)|$($Row.agents)|$($Row.instance)"
}

function Get-Mean {
    param([object[]]$Values)
    if ($Values.Count -eq 0) {
        return $null
    }
    return ($Values | Measure-Object -Average).Average
}

function Round-Metric {
    param(
        [Nullable[double]]$Value,
        [int]$Digits = 6
    )
    if ($null -eq $Value) {
        return ""
    }
    return [Math]::Round([double]$Value, $Digits)
}

function Get-InternalRuntime {
    param(
        [string]$Mode,
        [object]$Row
    )

    if ($Mode -ne "cpu_cbs") {
        if ([string]::IsNullOrWhiteSpace($Row.solver_runtime_seconds)) {
            throw "Missing solver runtime for $(Get-CaseKey $Row) in $Mode"
        }
        return [double]$Row.solver_runtime_seconds
    }

    if (-not (Test-Path -LiteralPath $Row.solution_file)) {
        throw "Missing CPU solution file: $($Row.solution_file)"
    }
    $solutionText = Get-Content -LiteralPath $Row.solution_file -Raw
    if ($solutionText -notmatch "(?m)^\s{2}runtime:\s*([0-9.eE+-]+)\s*$") {
        throw "Missing CPU internal runtime in $($Row.solution_file)"
    }
    return [double]$Matches[1]
}

$data = @{}
$index = @{}
$runtimeIndex = @{}
foreach ($mode in $modes) {
    $summaryPath = Join-Path (
        Join-Path $ResultRoot $mode.Directory
    ) "summary.csv"
    if (-not (Test-Path -LiteralPath $summaryPath)) {
        throw "Missing summary: $summaryPath"
    }

    $rows = @(Import-Csv -LiteralPath $summaryPath)
    if ($rows.Count -ne 675) {
        throw "$($mode.Directory) has $($rows.Count) rows; expected 675"
    }

    $data[$mode.Directory] = $rows
    $index[$mode.Directory] = @{}
    $runtimeIndex[$mode.Directory] = @{}
    foreach ($row in $rows) {
        $key = Get-CaseKey $row
        $index[$mode.Directory][$key] = $row
        if ($row.final_success -eq "true") {
            $runtimeIndex[$mode.Directory][$key] = (
                Get-InternalRuntime $mode.Directory $row
            )
        }
    }
}

$validatedSuccess = @{}
foreach ($mode in $modes) {
    $validatedSuccess[$mode.Directory] = @{}
}
$optimalityAuditRows = [System.Collections.Generic.List[object]]::new()
foreach ($key in $index["cpu_cbs"].Keys) {
    $successfulRows = @(
        $modes | ForEach-Object {
            $row = $index[$_.Directory][$key]
            if ($row.final_success -eq "true") {
                [pscustomobject]@{
                    Mode = $_.Directory
                    Label = $_.Label
                    Row = $row
                    Cost = [double]$row.final_cost
                }
            }
        }
    )

    $referenceCost = if ($successfulRows.Count -gt 0) {
        ($successfulRows.Cost | Measure-Object -Minimum).Minimum
    } else {
        $null
    }

    $uniqueCosts = @($successfulRows.Cost | Sort-Object -Unique)
    if ($uniqueCosts.Count -gt 1) {
        $first = $successfulRows[0].Row
        $audit = [ordered]@{
            map = $first.map
            scenario_type = $first.scenario_type
            agents = $first.agents
            instance = $first.instance
            reference_minimum_cost = $referenceCost
        }
        foreach ($mode in $modes) {
            $row = $index[$mode.Directory][$key]
            $audit["$($mode.Directory)_success"] = $row.final_success
            $audit["$($mode.Directory)_cost"] = $row.final_cost
        }
        $optimalityAuditRows.Add([pscustomobject]$audit)
    }

    foreach ($mode in $modes) {
        $row = $index[$mode.Directory][$key]
        $validatedSuccess[$mode.Directory][$key] = (
            $row.final_success -eq "true" -and
            $null -ne $referenceCost -and
            [Math]::Abs([double]$row.final_cost - $referenceCost) -le 1e-6
        )
    }
}

$groups = @(
    $data["cpu_cbs"] |
        Group-Object map, scenario_type, agents |
        ForEach-Object {
            $first = $_.Group[0]
            [pscustomobject]@{
                Map = $first.map
                ScenarioType = $first.scenario_type
                Agents = [int]$first.agents
                Keys = @($_.Group | ForEach-Object { Get-CaseKey $_ })
            }
        } |
        Sort-Object `
            @{ Expression = { $mapOrder[$_.Map] } }, `
            @{ Expression = { $_.Agents } }
)

$successRows = [System.Collections.Generic.List[object]]::new()
$sartRows = [System.Collections.Generic.List[object]]::new()
$speedupRows = [System.Collections.Generic.List[object]]::new()
$combinedRows = [System.Collections.Generic.List[object]]::new()

foreach ($group in $groups) {
    $commonKeys = @(
        $group.Keys | Where-Object {
            $key = $_
            @(
                $modes | Where-Object {
                    -not $validatedSuccess[$_.Directory][$key]
                }
            ).Count -eq 0
        }
    )

    $sartByMode = @{}
    $combined = [ordered]@{
        map = $group.Map
        scenario_type = $group.ScenarioType
        agents = $group.Agents
        instances_per_algorithm = $group.Keys.Count
        common_successful_instances = $commonKeys.Count
    }

    foreach ($mode in $modes) {
        $modeRows = @(
            $group.Keys | ForEach-Object {
                $index[$mode.Directory][$_]
            }
        )
        $successCount = @(
            $modeRows | Where-Object final_success -eq "true"
        ).Count
        $validatedSuccessCount = @(
            $group.Keys | Where-Object {
                $validatedSuccess[$mode.Directory][$_]
            }
        ).Count
        $successRate = 100.0 * $validatedSuccessCount / $modeRows.Count

        $commonTimes = @(
            $commonKeys | ForEach-Object {
                [double]$runtimeIndex[$mode.Directory][$_]
            }
        )
        $sart = Get-Mean $commonTimes
        $sartByMode[$mode.Directory] = $sart

        $successRows.Add([pscustomobject]@{
            map = $group.Map
            scenario_type = $group.ScenarioType
            agents = $group.Agents
            algorithm = $mode.Label
            raw_successful_instances = $successCount
            validated_successful_instances = $validatedSuccessCount
            total_instances = $modeRows.Count
            success_rate_percent = Round-Metric $successRate 3
        })

        $sartRows.Add([pscustomobject]@{
            map = $group.Map
            scenario_type = $group.ScenarioType
            agents = $group.Agents
            common_successful_instances = $commonKeys.Count
            algorithm = $mode.Label
            sart_internal_seconds = Round-Metric $sart 6
        })

        $prefix = $mode.Directory
        $combined["${prefix}_raw_successful_instances"] = $successCount
        $combined["${prefix}_validated_successful_instances"] = (
            $validatedSuccessCount
        )
        $combined["${prefix}_success_rate_percent"] = (
            Round-Metric $successRate 3
        )
        $combined["${prefix}_sart_internal_seconds"] = (
            Round-Metric $sart 6
        )
    }

    $cpuSart = $sartByMode["cpu_cbs"]
    $gacbsSart = $sartByMode["gacbs"]
    $pcSart = $sartByMode["gacbs_pc"]
    $jointSart = $sartByMode["gacbs_pc_corridor_verified"]

    $speedups = [ordered]@{
        map = $group.Map
        scenario_type = $group.ScenarioType
        agents = $group.Agents
        common_successful_instances = $commonKeys.Count
        cpu_over_gacbs = if ($gacbsSart -gt 0) {
            Round-Metric ($cpuSart / $gacbsSart) 6
        } else { "" }
        gacbs_over_pc = if ($pcSart -gt 0) {
            Round-Metric ($gacbsSart / $pcSart) 6
        } else { "" }
        gacbs_over_joint = if ($jointSart -gt 0) {
            Round-Metric ($gacbsSart / $jointSart) 6
        } else { "" }
        pc_over_joint = if ($jointSart -gt 0) {
            Round-Metric ($pcSart / $jointSart) 6
        } else { "" }
    }

    foreach ($key in $speedups.Keys) {
        if ($key -notin @(
            "map",
            "scenario_type",
            "agents",
            "common_successful_instances"
        )) {
            $combined[$key] = $speedups[$key]
        }
    }

    $speedupRows.Add([pscustomobject]$speedups)
    $combinedRows.Add([pscustomobject]$combined)
}

$overallCommonKeys = @(
    $index["cpu_cbs"].Keys | Where-Object {
        $key = $_
        @(
            $modes | Where-Object {
                -not $validatedSuccess[$_.Directory][$key]
            }
        ).Count -eq 0
    }
)

$overallRows = [System.Collections.Generic.List[object]]::new()
foreach ($mode in $modes) {
    $rows = $data[$mode.Directory]
    $successCount = @(
        $rows | Where-Object final_success -eq "true"
    ).Count
    $validatedSuccessCount = @(
        $index[$mode.Directory].Keys | Where-Object {
            $validatedSuccess[$mode.Directory][$_]
        }
    ).Count
    $commonTimes = @(
        $overallCommonKeys | ForEach-Object {
            [double]$runtimeIndex[$mode.Directory][$_]
        }
    )
    $overallRows.Add([pscustomobject]@{
        algorithm = $mode.Label
        cases = $rows.Count
        raw_successful_instances = $successCount
        validated_successful_instances = $validatedSuccessCount
        success_rate_percent = Round-Metric (
            100.0 * $validatedSuccessCount / $rows.Count
        ) 3
        four_way_common_successful_instances = $overallCommonKeys.Count
        four_way_common_sart_internal_seconds = Round-Metric (
            Get-Mean $commonTimes
        ) 6
    })
}

$successRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_success_rate.csv"
) -NoTypeInformation -Encoding utf8
$sartRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_sart.csv"
) -NoTypeInformation -Encoding utf8
$speedupRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_speedup.csv"
) -NoTypeInformation -Encoding utf8
$combinedRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_by_map_agents.csv"
) -NoTypeInformation -Encoding utf8
$overallRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_overall.csv"
) -NoTypeInformation -Encoding utf8
$optimalityAuditRows | Export-Csv -LiteralPath (
    Join-Path $ResultRoot "paper_style_optimality_audit.csv"
) -NoTypeInformation -Encoding utf8

Write-Output "Paper-style summaries written to $ResultRoot"
Write-Output "Four-way common successful instances: $($overallCommonKeys.Count)"
Write-Output "Cost-disagreement instances: $($optimalityAuditRows.Count)"
