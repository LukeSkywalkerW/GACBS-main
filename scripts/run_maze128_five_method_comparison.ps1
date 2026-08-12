param(
    [string]$DatasetDirectory =
        "dataset_sample/movingai/corridor_reasoning_paper_cases/maze-128-128-1/random",
    [string]$OutputDirectory =
        "results/maze-128-128-1-five-methods-random25-20260801-60s",
    [string]$Executable = "build/Release/main.exe",
    [double]$TimeLimitSeconds = 60,
    [UInt64]$Seed = 1,
    [int]$CorridorTopK = 4,
    [int]$MaxRuns = 0,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($MaxRuns -lt 0) {
    throw "MaxRuns must be zero (all runs) or positive."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path $repositoryRoot $Path
}

function Quote-Argument([string]$Value) {
    return '"' + $Value.Replace('"', '\"') + '"'
}

function Get-YamlScalar([string[]]$Lines, [string]$Name) {
    $line = $Lines | Where-Object {
        $_ -match ("^\s*" + [regex]::Escape($Name) + ":\s*(.+?)\s*$")
    } | Select-Object -First 1
    if ($null -eq $line) { return "" }
    $null = $line -match (
        "^\s*" + [regex]::Escape($Name) + ":\s*(.+?)\s*$")
    return $Matches[1].Trim('"')
}

function Write-Progress(
    [string]$State,
    [int]$Completed,
    [int]$Total,
    [string]$Algorithm,
    [string]$Instance,
    [int]$ChildPid,
    [string]$ErrorMessage
) {
    [ordered]@{
        state = $State
        updated_at = [DateTimeOffset]::Now.ToString("o")
        controller_pid = $PID
        child_pid = $ChildPid
        completed_runs = $Completed
        total_runs = $Total
        remaining_runs = [Math]::Max(0, $Total - $Completed)
        current_algorithm = $Algorithm
        current_instance = $Instance
        time_limit_seconds = $TimeLimitSeconds
        seed = $Seed
        executable = $executablePath
        executable_sha256 = $executableHash
        last_error = $ErrorMessage
    } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $progressPath `
        -Encoding utf8
}

$datasetPath = Resolve-RepositoryPath $DatasetDirectory
$outputPath = Resolve-RepositoryPath $OutputDirectory
$executablePath = Resolve-RepositoryPath $Executable

if (-not (Test-Path -LiteralPath $datasetPath -PathType Container)) {
    throw "Dataset directory not found: $datasetPath"
}
if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
    throw "Executable not found: $executablePath"
}

$algorithms = @(
    "cpu_cbs",
    "gacbs",
    "gacbs_corridor",
    "gacbs_pc",
    "gacbs_pc_corridor_verified"
)
$instances = @(Get-ChildItem -LiteralPath $datasetPath -Filter *.yaml -File |
    Sort-Object `
        @{ Expression = {
            [int](($_.BaseName -split '-')[0])
        } },
        @{ Expression = {
            [int](($_.BaseName -split '-')[1])
        } })
if ($instances.Count -ne 150) {
    throw "Expected 150 Maze paper instances, found $($instances.Count)."
}

$runs = @()
foreach ($instance in $instances) {
    foreach ($algorithm in $algorithms) {
        $runs += [PSCustomObject]@{
            instance = $instance
            algorithm = $algorithm
        }
    }
}
if ($MaxRuns -gt 0) {
    $runs = @($runs | Select-Object -First $MaxRuns)
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$summaryPath = Join-Path $outputPath "summary.csv"
$aggregatePath = Join-Path $outputPath "aggregate.csv"
$progressPath = Join-Path $outputPath "progress.json"
$executableHash = (Get-FileHash -LiteralPath $executablePath -Algorithm SHA256).Hash

$rows = @()
if ($Resume -and (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    $rows = @(Import-Csv -LiteralPath $summaryPath)
}
$finishedKeys = @{}
foreach ($row in $rows) {
    $finishedKeys["$($row.instance)|$($row.algorithm)"] = $true
}

[ordered]@{
    map = "maze-128-128-1"
    scenario_type = "random"
    scenario_count = 25
    agent_counts = @(3, 6, 9, 12, 15, 18)
    algorithms = $algorithms
    requested_runs = $runs.Count
    time_limit_seconds = $TimeLimitSeconds
    seed = $Seed
    corridor_top_k = $CorridorTopK
    executable = $executablePath
    executable_last_write_time =
        (Get-Item -LiteralPath $executablePath).LastWriteTime.ToString("o")
    executable_sha256 = $executableHash
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath `
    (Join-Path $outputPath "run_config.json") -Encoding utf8

$completed = $finishedKeys.Count
Write-Progress "running" $completed $runs.Count "" "" 0 ""

try {
    $runNumber = 0
    foreach ($run in $runs) {
        ++$runNumber
        $instance = $run.instance
        $algorithm = $run.algorithm
        $key = "$($instance.Name)|$algorithm"
        if ($Resume -and $finishedKeys.ContainsKey($key)) {
            continue
        }

        $agents = [int](($instance.BaseName -split '-')[0])
        $scenarioId = [int](($instance.BaseName -split '-')[1])
        $runDirectory = Join-Path $outputPath (
            Join-Path $algorithm (Join-Path ([string]$agents) (
                "scenario-{0:D2}" -f $scenarioId)))
        New-Item -ItemType Directory -Force -Path $runDirectory | Out-Null
        $solutionPath = Join-Path $runDirectory "solution.yaml"
        $diagnosticsPath = Join-Path $runDirectory "diagnostics.yaml"
        $stdoutPath = Join-Path $runDirectory "stdout.log"
        $stderrPath = Join-Path $runDirectory "stderr.log"

        $arguments = @(
            "--input", $instance.FullName,
            "--output", $solutionPath,
            "--algorithm", $algorithm
        )
        if ($algorithm -ne "cpu_cbs") {
            $arguments += @(
                "--gacbs-seed", [string]$Seed,
                "--gacbs-time-limit", [string]$TimeLimitSeconds,
                "--gacbs-corridor-top-k", [string]$CorridorTopK,
                "--gacbs-diagnostics", $diagnosticsPath
            )
        }
        $argumentLine = ($arguments | ForEach-Object {
            Quote-Argument ([string]$_)
        }) -join " "

        Write-Host ("[{0}/{1}] {2} {3}" -f
            $runNumber, $runs.Count, $algorithm, $instance.Name)
        $stopwatch = [Diagnostics.Stopwatch]::StartNew()
        # Use ProcessStartInfo directly. Windows PowerShell 5.1's
        # Start-Process fails when the inherited environment contains both
        # Path and PATH entries, which can happen under the Codex launcher.
        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $executablePath
        $startInfo.Arguments = $argumentLine
        $startInfo.WorkingDirectory = $repositoryRoot
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw "Failed to start solver process."
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        Write-Progress "running" $completed $runs.Count $algorithm `
            $instance.Name $process.Id ""

        $externalLimit = if ($algorithm -eq "cpu_cbs") {
            $TimeLimitSeconds
        } else {
            $TimeLimitSeconds + 15
        }
        $finished = $process.WaitForExit(
            [int][Math]::Ceiling($externalLimit * 1000.0))
        $externalTimeout = -not $finished
        if ($externalTimeout) {
            $process.Kill()
            $process.WaitForExit()
        } else {
            $process.WaitForExit()
        }
        $stdoutTask.Result | Set-Content -LiteralPath $stdoutPath -Encoding utf8
        $stderrTask.Result | Set-Content -LiteralPath $stderrPath -Encoding utf8
        $stopwatch.Stop()

        $solutionLines = if (Test-Path -LiteralPath $solutionPath) {
            @(Get-Content -LiteralPath $solutionPath)
        } else { @() }
        $diagnosticLines = if (Test-Path -LiteralPath $diagnosticsPath) {
            @(Get-Content -LiteralPath $diagnosticsPath)
        } else { @() }

        $method = Get-YamlScalar $solutionLines "method"
        $cost = Get-YamlScalar $solutionLines "cost"
        $makespan = Get-YamlScalar $solutionLines "makespan"
        $reportedRuntime = Get-YamlScalar $solutionLines "runtime"
        $diagnosticSuccess = Get-YamlScalar $diagnosticLines "final_success"
        $diagnosticTimeout = Get-YamlScalar $diagnosticLines "timed_out"
        $hasSolution = -not [string]::IsNullOrWhiteSpace($method) -and
            -not [string]::IsNullOrWhiteSpace($cost)
        $success = -not $externalTimeout -and $hasSolution -and
            ($algorithm -eq "cpu_cbs" -or $diagnosticSuccess -eq "true")
        $timedOut = $externalTimeout -or $diagnosticTimeout -eq "true"
        $status = if ($success) {
            "success"
        } elseif ($timedOut) {
            "timeout"
        } else {
            "failed"
        }
        $exitCode = if ($externalTimeout) { "" } else { $process.ExitCode }

        $rows += [PSCustomObject]@{
            run_index = $runNumber
            map = "maze-128-128-1"
            scenario_type = "random"
            scenario_id = $scenarioId
            agents = $agents
            instance = $instance.Name
            algorithm = $algorithm
            seed = $Seed
            time_limit_seconds = $TimeLimitSeconds
            status = $status
            exit_code = $exitCode
            wall_seconds = [Math]::Round($stopwatch.Elapsed.TotalSeconds, 6)
            method = $method
            cost = $cost
            makespan = $makespan
            reported_runtime = $reportedRuntime
            final_success = $success.ToString().ToLowerInvariant()
            timed_out = $timedOut.ToString().ToLowerInvariant()
            corridor_attempts = Get-YamlScalar $diagnosticLines `
                "corridor_reasoning_attempts"
            corridor_accepted = Get-YamlScalar $diagnosticLines `
                "corridor_reasoning_accepted"
            high_level_nodes = Get-YamlScalar $diagnosticLines `
                "high_level_nodes_materialized"
            input_file = $instance.FullName
            solution_file = $solutionPath
            diagnostics_file = if ($algorithm -eq "cpu_cbs") {
                ""
            } else { $diagnosticsPath }
            stdout_file = $stdoutPath
            stderr_file = $stderrPath
            finished_at = [DateTimeOffset]::Now.ToString("o")
        }
        $rows | Sort-Object {[int]$_.run_index} |
            Export-Csv -LiteralPath $summaryPath -NoTypeInformation -Encoding utf8
        $finishedKeys[$key] = $true
        $completed = $finishedKeys.Count
        Write-Progress "running" $completed $runs.Count "" "" 0 ""
    }

    $aggregate = @($rows | Group-Object algorithm, agents | ForEach-Object {
        $groupRows = @($_.Group)
        $successRows = @($groupRows | Where-Object final_success -eq "true")
        $timeoutRows = @($groupRows | Where-Object timed_out -eq "true")
        $meanRuntime = if ($successRows.Count -gt 0) {
            [Math]::Round([double](($successRows | Where-Object {
                -not [string]::IsNullOrWhiteSpace($_.reported_runtime)
            } | Measure-Object reported_runtime -Average).Average), 6)
        } else { "" }
        [PSCustomObject]@{
            algorithm = $groupRows[0].algorithm
            agents = [int]$groupRows[0].agents
            completed = $groupRows.Count
            success = $successRows.Count
            timeout = $timeoutRows.Count
            failed = $groupRows.Count - $successRows.Count - $timeoutRows.Count
            success_rate = [Math]::Round(
                $successRows.Count / [Math]::Max(1, $groupRows.Count), 6)
            successful_average_reported_runtime = $meanRuntime
            successful_average_wall_seconds = if ($successRows.Count -gt 0) {
                [Math]::Round([double](($successRows |
                    Measure-Object wall_seconds -Average).Average), 6)
            } else { "" }
            corridor_attempts = [long](($groupRows | Where-Object {
                -not [string]::IsNullOrWhiteSpace($_.corridor_attempts)
            } | Measure-Object corridor_attempts -Sum).Sum)
            corridor_accepted = [long](($groupRows | Where-Object {
                -not [string]::IsNullOrWhiteSpace($_.corridor_accepted)
            } | Measure-Object corridor_accepted -Sum).Sum)
        }
    } | Sort-Object algorithm, agents)
    $aggregate | Export-Csv -LiteralPath $aggregatePath `
        -NoTypeInformation -Encoding utf8
    Write-Progress "completed" $completed $runs.Count "" "" 0 ""
    Write-Host "comparison complete: $outputPath"
} catch {
    Write-Progress "failed" $completed $runs.Count "" "" 0 `
        $_.Exception.Message
    throw
}
