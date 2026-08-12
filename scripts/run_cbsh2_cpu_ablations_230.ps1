param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-original-verified-comparison-60s-seed1-10inst/selected_cases.csv",
    [string]$OutputDirectory =
        "results/cbsh2-cpu-ablations-230-60s",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [double]$TimeLimitSeconds = 60,
    [int]$MaxCases = 0,
    [ValidateSet("cpu_pc", "cpu_corridor", "cpu_pc_corridor")]
    [string[]]$Modes = @(
        "cpu_pc",
        "cpu_corridor",
        "cpu_pc_corridor"
    ),
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($MaxCases -lt 0) {
    throw "MaxCases must be zero (all cases) or a positive integer."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$datasetPath = if ([IO.Path]::IsPathRooted($DatasetRoot)) {
    $DatasetRoot
} else {
    Join-Path $repositoryRoot $DatasetRoot
}
$manifestFullPath = if ([IO.Path]::IsPathRooted($ManifestPath)) {
    $ManifestPath
} else {
    Join-Path $repositoryRoot $ManifestPath
}
$outputPath = if ([IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
} else {
    Join-Path $repositoryRoot $OutputDirectory
}
$executablePath = if ([IO.Path]::IsPathRooted($Executable)) {
    $Executable
} else {
    Join-Path $repositoryRoot $Executable
}

if (-not (Test-Path -LiteralPath $datasetPath -PathType Container)) {
    throw "Dataset directory not found: $datasetPath"
}
if (-not (Test-Path -LiteralPath $manifestFullPath -PathType Leaf)) {
    throw "Manifest not found: $manifestFullPath"
}
if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
    throw "Executable not found: $executablePath"
}

$allCases = @(Import-Csv -LiteralPath $manifestFullPath)
foreach ($column in @("map", "scenario_type", "agents", "instance")) {
    if ($allCases.Count -eq 0 -or
        -not ($allCases[0].PSObject.Properties.Name -contains $column)) {
        throw "Manifest is missing required column: $column"
    }
}
if ($MaxCases -eq 0) {
    if ($allCases.Count -ne 230) {
        throw "Expected 230 cases, found $($allCases.Count)."
    }
    $groups = @($allCases | Group-Object map, scenario_type, agents)
    if ($groups.Count -ne 23) {
        throw "Expected 23 map/scenario/agent groups, found $($groups.Count)."
    }
    foreach ($group in $groups) {
        if ($group.Count -ne 10) {
            throw "Expected 10 cases in group '$($group.Name)', found $($group.Count)."
        }
    }
}
$cases = if ($MaxCases -gt 0) {
    @($allCases | Select-Object -First $MaxCases)
} else {
    $allCases
}

$modeDefinitions = @{
    cpu_pc = [PSCustomObject]@{
        name = "cpu_pc"
        prioritize = "true"
        corridor = "None"
    }
    cpu_corridor = [PSCustomObject]@{
        name = "cpu_corridor"
        prioritize = "false"
        corridor = "GC"
    }
    cpu_pc_corridor = [PSCustomObject]@{
        name = "cpu_pc_corridor"
        prioritize = "true"
        corridor = "GC"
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

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$cases | Export-Csv -LiteralPath (Join-Path $outputPath "selected_cases.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "selected CPU CBSH2 cases: $($cases.Count)"
Write-Host "modes: $($Modes -join ', ')"
Write-Host "time limit: $TimeLimitSeconds seconds"

$allModeRows = @()
foreach ($modeName in $Modes) {
    $mode = $modeDefinitions[$modeName]
    $modeOutput = Join-Path $outputPath $mode.name
    $summaryPath = Join-Path $modeOutput "summary.csv"
    New-Item -ItemType Directory -Force -Path $modeOutput | Out-Null

    $rows = @()
    if ($Resume -and (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
        $rows = @(Import-Csv -LiteralPath $summaryPath)
    }

    Write-Host ("mode: {0}; prioritize={1}; corridor={2}" -f
        $mode.name, $mode.prioritize, $mode.corridor)

    foreach ($case in $cases) {
        $existing = @($rows | Where-Object {
            $_.map -eq $case.map -and
            $_.scenario_type -eq $case.scenario_type -and
            [string]$_.agents -eq [string]$case.agents -and
            $_.instance -eq $case.instance
        })
        if ($Resume -and $existing.Count -gt 0) {
            Write-Host ("skip existing: {0}/{1}/{2}/{3}" -f
                $case.map, $case.scenario_type, $case.agents, $case.instance)
            continue
        }

        $instancePath = Join-Path $datasetPath (
            Join-Path $case.map (
                Join-Path $case.scenario_type $case.instance))
        if (-not (Test-Path -LiteralPath $instancePath -PathType Leaf)) {
            throw "Instance not found: $instancePath"
        }

        $caseDirectory = Join-Path $modeOutput (
            Join-Path $case.map (
                Join-Path $case.scenario_type ([string]$case.agents)))
        New-Item -ItemType Directory -Force -Path $caseDirectory | Out-Null
        $stem = [IO.Path]::GetFileNameWithoutExtension($case.instance)
        $solutionPath = Join-Path $caseDirectory "$stem-solution.yaml"
        $stdoutPath = Join-Path $caseDirectory "$stem-stdout.log"
        $stderrPath = Join-Path $caseDirectory "$stem-stderr.log"

        Write-Host ("run: {0}/{1}/{2}/{3}" -f
            $case.map, $case.scenario_type, $case.agents, $case.instance)

        $arguments = @(
            "--input", $instancePath,
            "--output", $solutionPath,
            "--algorithm", "cbsh2_basic",
            "--cbsh2-time-limit", [string]$TimeLimitSeconds,
            "--cbsh2-screen", "1",
            "--cbsh2-restarts", "1",
            "--cbsh2-sipp", "false",
            "--cbsh2-prioritize-conflicts", $mode.prioritize,
            "--cbsh2-bypass", "false",
            "--cbsh2-disjoint-splitting", "false",
            "--cbsh2-mutex-reasoning", "false",
            "--cbsh2-target-reasoning", "false",
            "--cbsh2-heuristics", "Zero",
            "--cbsh2-rectangle", "None",
            "--cbsh2-corridor", $mode.corridor
        )

        $stopwatch = [Diagnostics.Stopwatch]::StartNew()
        & $executablePath @arguments 1> $stdoutPath 2> $stderrPath
        $exitCode = $LASTEXITCODE
        $stopwatch.Stop()

        $resultLine = Get-Content -LiteralPath $stdoutPath |
            Where-Object {
                $_ -match "(Optimal|Timeout|No solutions|Nodesout),"
            } | Select-Object -Last 1
        $resultPayload = if ($null -ne $resultLine -and
            $resultLine -match
                "(Optimal|Timeout|No solutions|Nodesout),.*$") {
            $Matches[0]
        } else {
            $null
        }
        $fields = if ($null -ne $resultPayload) {
            @($resultPayload -split ",")
        } else {
            @()
        }
        $status = if ($fields.Count -ge 8) {
            $fields[0]
        } else {
            "ProcessError"
        }
        $success = $status -eq "Optimal" -and
            (Test-Path -LiteralPath $solutionPath -PathType Leaf)
        $timedOut = $status -eq "Timeout"

        $rows += [PSCustomObject]@{
            map = $case.map
            scenario_type = $case.scenario_type
            agents = $case.agents
            instance = $case.instance
            mode = $mode.name
            algorithm = "cbsh2_basic"
            prioritize_conflicts = $mode.prioritize
            corridor_reasoning = $mode.corridor
            time_limit_seconds = $TimeLimitSeconds
            exit_code = $exitCode
            status = $status
            final_success = $success.ToString().ToLowerInvariant()
            timed_out = $timedOut.ToString().ToLowerInvariant()
            final_cost = if ($fields.Count -ge 8) { $fields[1] } else { "" }
            solver_runtime_seconds =
                if ($fields.Count -ge 8) { $fields[2] } else { "" }
            high_level_expanded =
                if ($fields.Count -ge 8) { $fields[3] } else { "" }
            low_level_expanded =
                if ($fields.Count -ge 8) { $fields[4] } else { "" }
            min_f_value =
                if ($fields.Count -ge 8) { $fields[5] } else { "" }
            root_g_value =
                if ($fields.Count -ge 8) { $fields[6] } else { "" }
            root_f_value =
                if ($fields.Count -ge 8) { $fields[7] } else { "" }
            wall_seconds = [Math]::Round(
                $stopwatch.Elapsed.TotalSeconds, 6)
            solution_file = $solutionPath
            stdout_file = $stdoutPath
            stderr_file = $stderrPath
        }
        $rows | Export-Csv -LiteralPath $summaryPath `
            -NoTypeInformation -Encoding utf8
    }

    $allModeRows += $rows
    Write-Host "mode complete: $($mode.name); rows=$($rows.Count)"
}

$combinedPath = Join-Path $outputPath "summary.csv"
$allModeRows | Export-Csv -LiteralPath $combinedPath `
    -NoTypeInformation -Encoding utf8

$overall = @()
foreach ($group in ($allModeRows | Group-Object mode)) {
    $modeRows = @($group.Group)
    $successRows = @($modeRows | Where-Object {
        $_.final_success -eq "true"
    })
    $timeoutRows = @($modeRows | Where-Object {
        $_.timed_out -eq "true"
    })
    $par2Values = @($modeRows | ForEach-Object {
        if ($_.final_success -eq "true" -and
            -not [string]::IsNullOrWhiteSpace(
                [string]$_.solver_runtime_seconds)) {
            [double]$_.solver_runtime_seconds
        } else {
            2.0 * $TimeLimitSeconds
        }
    })
    $overall += [PSCustomObject]@{
        mode = $group.Name
        cases = $modeRows.Count
        successes = $successRows.Count
        timeouts = $timeoutRows.Count
        other_failures =
            $modeRows.Count - $successRows.Count - $timeoutRows.Count
        success_rate = [Math]::Round(
            $successRows.Count / [Math]::Max(1, $modeRows.Count), 6)
        timeout_rate = [Math]::Round(
            $timeoutRows.Count / [Math]::Max(1, $modeRows.Count), 6)
        par2_seconds = Get-Mean $par2Values
        mean_success_solver_runtime_seconds =
            Get-Mean @($successRows.solver_runtime_seconds)
        mean_success_wall_seconds = Get-Mean @($successRows.wall_seconds)
        mean_success_high_level_expanded =
            Get-Mean @($successRows.high_level_expanded)
        mean_success_low_level_expanded =
            Get-Mean @($successRows.low_level_expanded)
    }
}
$overall | Export-Csv -LiteralPath (Join-Path $outputPath "overall.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "wrote combined summary: $combinedPath"
Write-Host "CBSH2 CPU 230-case ablation complete"
