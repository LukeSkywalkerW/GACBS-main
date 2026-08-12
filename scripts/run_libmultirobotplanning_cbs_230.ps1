param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-original-verified-comparison-60s-seed1-10inst/selected_cases.csv",
    [string]$OutputDirectory =
        "results/libmultirobotplanning-cbs-230-60s",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [double]$TimeLimitSeconds = 60,
    [int]$MaxCases = 0,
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

foreach ($item in @(
    @{ path = $datasetPath; type = "container"; label = "Dataset directory" },
    @{ path = $manifestFullPath; type = "leaf"; label = "Manifest" },
    @{ path = $executablePath; type = "leaf"; label = "Executable" }
)) {
    if (-not (Test-Path -LiteralPath $item.path -PathType $item.type)) {
        throw "$($item.label) not found: $($item.path)"
    }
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
    if ($groups.Count -ne 23 -or
        @($groups | Where-Object { $_.Count -ne 10 }).Count -ne 0) {
        throw "Expected 23 groups with 10 cases each."
    }
}
$cases = if ($MaxCases -gt 0) {
    @($allCases | Select-Object -First $MaxCases)
} else {
    $allCases
}

function Get-Mean([object[]]$Values) {
    $numbers = @($Values | Where-Object {
        $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_)
    } | ForEach-Object { [double]$_ })
    if ($numbers.Count -eq 0) { return "" }
    return [Math]::Round(($numbers | Measure-Object -Average).Average, 6)
}

function Quote-Argument([string]$Value) {
    return '"' + $Value.Replace('"', '\"') + '"'
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$cases | Export-Csv -LiteralPath (Join-Path $outputPath "selected_cases.csv") `
    -NoTypeInformation -Encoding utf8

$summaryPath = Join-Path $outputPath "summary.csv"
$rows = @()
if ($Resume -and (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    $rows = @(Import-Csv -LiteralPath $summaryPath)
}

Write-Host "selected libMultiRobotPlanning CBS cases: $($cases.Count)"
Write-Host "wall-clock time limit per case: $TimeLimitSeconds seconds"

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

    $caseDirectory = Join-Path $outputPath (
        Join-Path $case.map (
            Join-Path $case.scenario_type ([string]$case.agents)))
    New-Item -ItemType Directory -Force -Path $caseDirectory | Out-Null
    $stem = [IO.Path]::GetFileNameWithoutExtension($case.instance)
    $solutionPath = Join-Path $caseDirectory "$stem-solution.yaml"
    $stdoutPath = Join-Path $caseDirectory "$stem-stdout.log"
    $stderrPath = Join-Path $caseDirectory "$stem-stderr.log"

    $arguments = @(
        "--input", $instancePath,
        "--output", $solutionPath,
        "--algorithm", "cbs"
    )
    $argumentLine = ($arguments | ForEach-Object {
        Quote-Argument ([string]$_)
    }) -join " "

    Write-Host ("run: {0}/{1}/{2}/{3}" -f
        $case.map, $case.scenario_type, $case.agents, $case.instance)
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $executablePath `
        -ArgumentList $argumentLine `
        -WorkingDirectory $repositoryRoot `
        -WindowStyle Hidden `
        -RedirectStandardOutput $stdoutPath `
        -RedirectStandardError $stderrPath `
        -PassThru
    $finished = $process.WaitForExit([int][Math]::Ceiling(
        $TimeLimitSeconds * 1000.0))
    $timedOut = -not $finished
    if ($timedOut) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        $process.WaitForExit()
    }
    $stopwatch.Stop()

    $stdout = if (Test-Path -LiteralPath $stdoutPath) {
        Get-Content -LiteralPath $stdoutPath
    } else {
        @()
    }
    $costLine = $stdout | Where-Object {
        $_ -match "done; cost:\s*(\d+)"
    } | Select-Object -Last 1
    $cost = if ($null -ne $costLine -and
        $costLine -match "done; cost:\s*(\d+)") {
        $Matches[1]
    } else {
        ""
    }
    $success = -not $timedOut -and
        $process.ExitCode -eq 0 -and
        (Test-Path -LiteralPath $solutionPath -PathType Leaf) -and
        $null -ne $costLine
    $status = if ($success) {
        "Optimal"
    } elseif ($timedOut) {
        "Timeout"
    } else {
        "ProcessFailed"
    }

    $rows += [PSCustomObject]@{
        map = $case.map
        scenario_type = $case.scenario_type
        agents = $case.agents
        instance = $case.instance
        algorithm = "libMultiRobotPlanning_CBS"
        time_limit_seconds = $TimeLimitSeconds
        exit_code = $process.ExitCode
        status = $status
        final_success = $success.ToString().ToLowerInvariant()
        timed_out = $timedOut.ToString().ToLowerInvariant()
        final_cost = $cost
        wall_seconds = [Math]::Round($stopwatch.Elapsed.TotalSeconds, 6)
        solution_file = $solutionPath
        stdout_file = $stdoutPath
        stderr_file = $stderrPath
    }
    $rows | Export-Csv -LiteralPath $summaryPath `
        -NoTypeInformation -Encoding utf8
}

$successRows = @($rows | Where-Object { $_.final_success -eq "true" })
$timeoutRows = @($rows | Where-Object { $_.timed_out -eq "true" })
$par2Values = @($rows | ForEach-Object {
    if ($_.final_success -eq "true") {
        [double]$_.wall_seconds
    } else {
        2.0 * $TimeLimitSeconds
    }
})
[PSCustomObject]@{
    algorithm = "libMultiRobotPlanning_CBS"
    cases = $rows.Count
    successes = $successRows.Count
    timeouts = $timeoutRows.Count
    other_failures = $rows.Count - $successRows.Count - $timeoutRows.Count
    success_rate = [Math]::Round(
        $successRows.Count / [Math]::Max(1, $rows.Count), 6)
    timeout_rate = [Math]::Round(
        $timeoutRows.Count / [Math]::Max(1, $rows.Count), 6)
    par2_seconds = Get-Mean $par2Values
    mean_success_wall_seconds = Get-Mean @($successRows.wall_seconds)
} | Export-Csv -LiteralPath (Join-Path $outputPath "overall.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "libMultiRobotPlanning CBS 230-case comparison complete"
