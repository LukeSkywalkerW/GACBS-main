param(
    [string]$DatasetRoot =
        "dataset_sample/movingai/paper_cases_random25",
    [string]$ManifestPath =
        "dataset_sample/movingai/paper_cases_random25/manifest.csv",
    [string]$OutputDirectory =
        "results/paper-cpucbs-random25-first50-60s-20260731",
    [string]$Executable = "build/Release/main.exe",
    [double]$TimeLimitSeconds = 60,
    [int]$MaxCases = 50,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($MaxCases -le 0) {
    throw "MaxCases must be a positive integer."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) {
        return $Path
    }
    return Join-Path $repositoryRoot $Path
}

function Get-Mean([object[]]$Values) {
    $numbers = @($Values | Where-Object {
        $null -ne $_ -and
        -not [string]::IsNullOrWhiteSpace([string]$_)
    } | ForEach-Object { [double]$_ })
    if ($numbers.Count -eq 0) {
        return ""
    }
    return [Math]::Round(
        ($numbers | Measure-Object -Average).Average, 6)
}

function Get-YamlScalar(
    [string[]]$Lines,
    [string]$Name
) {
    $line = $Lines | Where-Object {
        $_ -match ("^\s+" + [regex]::Escape($Name) + ":\s*(.+?)\s*$")
    } | Select-Object -First 1
    if ($null -eq $line) {
        return ""
    }
    $null = $line -match (
        "^\s+" + [regex]::Escape($Name) + ":\s*(.+?)\s*$")
    return $Matches[1]
}

function Quote-Argument([string]$Value) {
    return '"' + $Value.Replace('"', '\"') + '"'
}

$datasetPath = Resolve-RepositoryPath $DatasetRoot
$manifestFullPath = Resolve-RepositoryPath $ManifestPath
$outputPath = Resolve-RepositoryPath $OutputDirectory
$executablePath = Resolve-RepositoryPath $Executable

foreach ($required in @(
    @{ path = $datasetPath; type = "container"; label = "Dataset directory" },
    @{ path = $manifestFullPath; type = "leaf"; label = "Manifest" },
    @{ path = $executablePath; type = "leaf"; label = "Executable" }
)) {
    if (-not (Test-Path -LiteralPath $required.path -PathType $required.type)) {
        throw "$($required.label) not found: $($required.path)"
    }
}

$allCases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($allCases.Count -ne 675) {
    throw "Expected the 675-case paper manifest, found $($allCases.Count)."
}
foreach ($column in @(
    "map", "scenario_type", "scenario_id", "agents", "instance"
)) {
    if (-not ($allCases[0].PSObject.Properties.Name -contains $column)) {
        throw "Manifest is missing required column: $column"
    }
}

$cases = @($allCases | Select-Object -First $MaxCases)
New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$cases | Export-Csv -LiteralPath (
    Join-Path $outputPath "selected_cases.csv") `
    -NoTypeInformation -Encoding utf8

$summaryPath = Join-Path $outputPath "summary.csv"
$rows = @()
if ($Resume -and (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    $rows = @(Import-Csv -LiteralPath $summaryPath)
}

Write-Host "paper CPUCBS cases: $($cases.Count)"
Write-Host "wall-clock time limit per case: $TimeLimitSeconds seconds"

$caseNumber = 0
foreach ($case in $cases) {
    ++$caseNumber
    $existing = @($rows | Where-Object {
        $_.instance -eq $case.instance
    })
    if ($Resume -and $existing.Count -gt 0) {
        Write-Host "[$caseNumber/$($cases.Count)] skip: $($case.instance)"
        continue
    }

    $instancePath = Join-Path $datasetPath $case.instance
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
        "--algorithm", "cpu_cbs"
    )
    $argumentLine = ($arguments | ForEach-Object {
        Quote-Argument ([string]$_)
    }) -join " "

    Write-Host (
        "[$caseNumber/$($cases.Count)] run: {0} ({1} agents)" -f
        $case.instance, $case.agents)

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $executablePath `
        -ArgumentList $argumentLine `
        -WorkingDirectory $repositoryRoot `
        -WindowStyle Hidden `
        -RedirectStandardOutput $stdoutPath `
        -RedirectStandardError $stderrPath `
        -PassThru
    $finished = $process.WaitForExit(
        [int][Math]::Ceiling($TimeLimitSeconds * 1000.0))
    $timedOut = -not $finished
    if ($timedOut) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        $process.WaitForExit()
    } else {
        # Ensure redirected output streams have been completely flushed.
        $process.WaitForExit()
    }
    $stopwatch.Stop()

    $solutionLines = if (
        Test-Path -LiteralPath $solutionPath -PathType Leaf
    ) {
        @(Get-Content -LiteralPath $solutionPath)
    } else {
        @()
    }
    $methodLine = $solutionLines | Where-Object {
        $_ -match "^method:\s*CPUCBS\s*$"
    } | Select-Object -First 1
    $cost = Get-YamlScalar $solutionLines "cost"
    $makespan = Get-YamlScalar $solutionLines "makespan"
    $solverRuntime = Get-YamlScalar $solutionLines "runtime"
    $part1 = Get-YamlScalar $solutionLines "Part1"
    $part2 = Get-YamlScalar $solutionLines "Part2"
    $part3 = Get-YamlScalar $solutionLines "Part3"

    $exitCode = if ($timedOut) { "" } else { $process.ExitCode }
    # Windows PowerShell can leave Start-Process.ExitCode unset when both
    # output streams are redirected. A complete CPUCBS YAML is the durable
    # success signal; every such solution is independently validated later.
    $success = -not $timedOut -and
        $null -ne $methodLine -and
        -not [string]::IsNullOrWhiteSpace([string]$cost)
    $status = if ($success) {
        "Optimal"
    } elseif ($timedOut) {
        "Timeout"
    } else {
        "ProcessFailed"
    }

    $rows += [PSCustomObject]@{
        case_number = $caseNumber
        map = $case.map
        scenario_type = $case.scenario_type
        scenario_id = $case.scenario_id
        agents = $case.agents
        instance = $case.instance
        algorithm = "paper_cpucbs"
        time_limit_seconds = $TimeLimitSeconds
        status = $status
        final_success = $success.ToString().ToLowerInvariant()
        timed_out = $timedOut.ToString().ToLowerInvariant()
        final_cost = $cost
        makespan = $makespan
        solver_runtime_seconds = $solverRuntime
        part1_seconds = $part1
        part2_seconds = $part2
        part3_seconds = $part3
        wall_seconds = [Math]::Round(
            $stopwatch.Elapsed.TotalSeconds, 6)
        exit_code = $exitCode
        solution_file = $solutionPath
        stdout_file = $stdoutPath
        stderr_file = $stderrPath
    }
    $rows | Sort-Object {[int]$_.case_number} |
        Export-Csv -LiteralPath $summaryPath `
            -NoTypeInformation -Encoding utf8
}

$rows = @($rows | Sort-Object {[int]$_.case_number})
$successRows = @($rows | Where-Object {
    $_.final_success -eq "true"
})
$timeoutRows = @($rows | Where-Object {
    $_.timed_out -eq "true"
})
$par2Values = @($rows | ForEach-Object {
    if ($_.final_success -eq "true") {
        [double]$_.wall_seconds
    } else {
        2.0 * $TimeLimitSeconds
    }
})
$totalCost = if ($successRows.Count -eq 0) {
    ""
} else {
    [long](($successRows | ForEach-Object {
        [long]$_.final_cost
    } | Measure-Object -Sum).Sum)
}

[PSCustomObject]@{
    algorithm = "paper_cpucbs"
    manifest_cases = $allCases.Count
    selected_cases = $cases.Count
    completed_cases = $rows.Count
    successes = $successRows.Count
    timeouts = $timeoutRows.Count
    other_failures =
        $rows.Count - $successRows.Count - $timeoutRows.Count
    success_rate = [Math]::Round(
        $successRows.Count / [Math]::Max(1, $rows.Count), 6)
    total_success_cost = $totalCost
    mean_success_cost = Get-Mean @($successRows.final_cost)
    mean_success_solver_runtime_seconds =
        Get-Mean @($successRows.solver_runtime_seconds)
    mean_success_wall_seconds =
        Get-Mean @($successRows.wall_seconds)
    par2_seconds = Get-Mean $par2Values
    total_batch_wall_seconds = [Math]::Round(
        ($rows | Measure-Object -Property wall_seconds -Sum).Sum, 6)
} | Export-Csv -LiteralPath (
    Join-Path $outputPath "overall.csv") `
    -NoTypeInformation -Encoding utf8

Write-Host "paper CPUCBS manifest run complete: $outputPath"
