param(
    [string]$ManifestPath =
        "dataset_sample/movingai/paper_cases_random25/manifest.csv",
    [string]$DatasetRoot = "dataset_sample/movingai/paper_cases_random25",
    [string]$UpstreamExecutable =
        "build_upstream_original_675/Release/main.exe",
    [string]$PcExecutable =
        "build_gacbs_pc_675/Release/main.exe",
    [ValidateSet("gacbs_pc", "gacbs_corridor")]
    [string]$ComparisonAlgorithm = "gacbs_pc",
    [string]$OutputDirectory =
        "results/upstream-original-vs-gacbs-pc-675-20260731-60s",
    [double]$TimeLimitSeconds = 60,
    [UInt64]$Seed = 1,
    [int]$ExpectedCases = 675,
    [int]$MaxCases = 0,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($ExpectedCases -le 0) {
    throw "ExpectedCases must be greater than zero."
}
if ($MaxCases -lt 0) {
    throw "MaxCases must be zero (all cases) or a positive integer."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return [IO.Path]::GetFullPath((Join-Path $repositoryRoot $Path))
}

$manifestFullPath = Resolve-RepositoryPath $ManifestPath
$datasetFullPath = Resolve-RepositoryPath $DatasetRoot
$upstreamExecutablePath = Resolve-RepositoryPath $UpstreamExecutable
$pcExecutablePath = Resolve-RepositoryPath $PcExecutable
$outputPath = Resolve-RepositoryPath $OutputDirectory

foreach ($requiredFile in @(
    $manifestFullPath,
    $upstreamExecutablePath,
    $pcExecutablePath
)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required file not found: $requiredFile"
    }
}
if (-not (Test-Path -LiteralPath $datasetFullPath -PathType Container)) {
    throw "Dataset directory not found: $datasetFullPath"
}

$cases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($MaxCases -eq 0 -and $cases.Count -ne $ExpectedCases) {
    throw ("Manifest case count is {0}, expected exactly {1}: {2}" -f
        $cases.Count, $ExpectedCases, $manifestFullPath)
}
foreach ($column in @(
    "map",
    "scenario_type",
    "scenario_id",
    "agents",
    "instance"
)) {
    if (-not ($cases[0].PSObject.Properties.Name -contains $column)) {
        throw "Manifest is missing required column: $column"
    }
}
if ($MaxCases -gt 0) {
    $cases = @($cases | Select-Object -First $MaxCases)
}
$totalCases = $cases.Count

New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$progressPath = Join-Path $outputPath "progress.json"
$combinedSummaryPath = Join-Path $outputPath "summary.csv"
$aggregatePath = Join-Path $outputPath "aggregate.csv"
$selectedManifestPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $selectedManifestPath `
    -NoTypeInformation -Encoding utf8

$algorithms = @(
    [PSCustomObject]@{
        name = "gacbs_upstream_original"
        executable = $upstreamExecutablePath
        arguments = "upstream"
    },
    [PSCustomObject]@{
        name = $ComparisonAlgorithm
        executable = $pcExecutablePath
        arguments = "current"
    }
)

$rows = @()
if ($Resume -and (Test-Path -LiteralPath $combinedSummaryPath -PathType Leaf)) {
    $rows = @(Import-Csv -LiteralPath $combinedSummaryPath)
}
$completedKeys = @{}
foreach ($row in $rows) {
    $completedKeys[
        "$($row.algorithm)|$($row.map)|$($row.scenario_type)|$($row.instance)"
    ] = $true
}

$startedAt = (Get-Date).ToString("o")
if ($Resume -and (Test-Path -LiteralPath $progressPath -PathType Leaf)) {
    try {
        $oldProgress = Get-Content -LiteralPath $progressPath -Raw |
            ConvertFrom-Json
        $completedWallSeconds = if ($rows.Count -gt 0) {
            ($rows | Measure-Object -Property wall_seconds -Sum).Sum
        } else {
            $null
        }
        if ($null -ne $completedWallSeconds -and
            [double]$completedWallSeconds -ge 0) {
            # Completed run wall times are the most reliable active-time
            # source after one or more pauses.
            $startedAt = (Get-Date).AddSeconds(
                -[double]$completedWallSeconds
            ).ToString("o")
        } elseif ($null -ne $oldProgress.elapsed_seconds -and
            [double]$oldProgress.elapsed_seconds -ge 0) {
            # Preserve accumulated active runtime while excluding time spent
            # paused between controller processes.
            $startedAt = (Get-Date).AddSeconds(
                -[double]$oldProgress.elapsed_seconds
            ).ToString("o")
        } elseif (-not [string]::IsNullOrWhiteSpace(
            $oldProgress.started_at
        )) {
            $startedAt = [string]$oldProgress.started_at
        }
    } catch {
        Write-Warning "Could not preserve previous progress metadata: $_"
    }
}

function Write-AtomicJson([object]$Value, [string]$Path) {
    $temporaryPath = "$Path.tmp"
    $Value | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath $temporaryPath -Encoding utf8
    Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
}

function Export-AtomicCsv([object[]]$Value, [string]$Path) {
    $temporaryPath = "$Path.tmp"
    $Value | Export-Csv -LiteralPath $temporaryPath `
        -NoTypeInformation -Encoding utf8
    Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
}

function Get-YamlScalar([string]$Path, [string]$Key) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return ""
    }
    $match = Select-String -LiteralPath $Path `
        -Pattern ("^\s*" + [regex]::Escape($Key) + ":\s*(.+?)\s*$") |
        Select-Object -First 1
    if ($null -eq $match) {
        return ""
    }
    return $match.Matches[0].Groups[1].Value.Trim()
}

function Write-Progress(
    [string]$State,
    [string]$CurrentAlgorithm,
    [string]$CurrentInstance,
    [int]$CurrentCaseIndex,
    [int]$ChildProcessId,
    [string]$Message
) {
    $algorithmProgress = @()
    foreach ($algorithm in $algorithms) {
        $algorithmRows = @($rows | Where-Object {
            $_.algorithm -eq $algorithm.name
        })
        $algorithmProgress += [PSCustomObject]@{
            algorithm = $algorithm.name
            completed = $algorithmRows.Count
            success = @($algorithmRows | Where-Object {
                $_.status -eq "success"
            }).Count
            timeout = @($algorithmRows | Where-Object {
                $_.status -eq "timeout"
            }).Count
            failed = @($algorithmRows | Where-Object {
                $_.status -eq "failed"
            }).Count
        }
    }

    $elapsedSeconds = 0.0
    try {
        $elapsedSeconds = ((Get-Date) - [DateTime]::Parse($startedAt)).
            TotalSeconds
    } catch {
        $elapsedSeconds = 0.0
    }
    $completedRuns = $rows.Count
    $totalRuns = $totalCases * $algorithms.Count
    $estimatedRemainingSeconds = $null
    if ($completedRuns -gt 0 -and $elapsedSeconds -gt 0) {
        $estimatedRemainingSeconds = [Math]::Round(
            ($elapsedSeconds / $completedRuns) *
            ($totalRuns - $completedRuns),
            1
        )
    }

    $progress = [PSCustomObject]@{
        schema_version = 1
        state = $State
        started_at = $startedAt
        updated_at = (Get-Date).ToString("o")
        runner_pid = $PID
        child_pid = $ChildProcessId
        manifest = $manifestFullPath
        output_directory = $outputPath
        time_limit_seconds = $TimeLimitSeconds
        seed = $Seed
        total_cases = $totalCases
        total_runs = $totalRuns
        completed_runs = $completedRuns
        remaining_runs = $totalRuns - $completedRuns
        current_case_index = $CurrentCaseIndex
        current_algorithm = $CurrentAlgorithm
        current_instance = $CurrentInstance
        elapsed_seconds = [Math]::Round($elapsedSeconds, 1)
        estimated_remaining_seconds = $estimatedRemainingSeconds
        algorithms = $algorithmProgress
        message = $Message
    }
    Write-AtomicJson $progress $progressPath
}

function Invoke-OneRun(
    [object]$Case,
    [object]$Algorithm,
    [int]$CaseIndex
) {
    $key = "$($Algorithm.name)|$($Case.map)|" +
        "$($Case.scenario_type)|$($Case.instance)"
    if ($Resume -and $completedKeys.ContainsKey($key)) {
        Write-Host "skip existing: $key"
        return
    }

    $inputPath = Join-Path $datasetFullPath $Case.instance
    if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
        throw "Input instance not found: $inputPath"
    }

    $algorithmOutput = Join-Path $outputPath $Algorithm.name
    $caseOutput = Join-Path $algorithmOutput `
        (Join-Path $Case.map $Case.scenario_type)
    New-Item -ItemType Directory -Path $caseOutput -Force | Out-Null

    $stem = [IO.Path]::GetFileNameWithoutExtension($Case.instance)
    $solutionPath = Join-Path $caseOutput "$stem-solution.yaml"
    $diagnosticsPath = Join-Path $caseOutput "$stem-diagnostics.yaml"
    $stdoutPath = Join-Path $caseOutput "$stem-stdout.log"
    $stderrPath = Join-Path $caseOutput "$stem-stderr.log"

    $argumentList = @("-i", $inputPath, "-o", $solutionPath)
    if ($Algorithm.arguments -eq "current") {
        $argumentList += @(
            "--algorithm", $ComparisonAlgorithm,
            "--gacbs-seed", [string]$Seed,
            "--gacbs-diagnostics", $diagnosticsPath
        )
    }

    Write-Progress "running" $Algorithm.name $Case.instance `
        $CaseIndex 0 "Starting child process."
    Write-Host ("run {0}/{1}: {2} / {3}" -f
        $CaseIndex, $totalCases, $Algorithm.name, $Case.instance)

    $wallClock = [Diagnostics.Stopwatch]::StartNew()
    $process = $null
    $exitCode = ""
    $status = "failed"
    $errorMessage = ""
    try {
        $process = Start-Process -FilePath $Algorithm.executable `
            -ArgumentList $argumentList `
            -WorkingDirectory $repositoryRoot `
            -RedirectStandardOutput $stdoutPath `
            -RedirectStandardError $stderrPath `
            -WindowStyle Hidden -PassThru
        Write-Progress "running" $Algorithm.name $Case.instance `
            $CaseIndex $process.Id "Child process is running."

        $finished = $process.WaitForExit(
            [int][Math]::Ceiling($TimeLimitSeconds * 1000.0)
        )
        if (-not $finished) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            $process.WaitForExit()
            $status = "timeout"
        } else {
            # The parameterless call flushes redirected streams and makes
            # ExitCode available reliably in Windows PowerShell 5.1.
            $process.WaitForExit()
            $process.Refresh()
            $exitCode = $process.ExitCode
            $method = Get-YamlScalar $solutionPath "method"
            $cost = Get-YamlScalar $solutionPath "cost"
            $exitWasSuccessful =
                [string]::IsNullOrWhiteSpace([string]$exitCode) -or
                ([int]$exitCode -eq 0)
            if ($exitWasSuccessful -and
                -not [string]::IsNullOrWhiteSpace($method) -and
                -not [string]::IsNullOrWhiteSpace($cost)) {
                $status = "success"
            } else {
                $status = "failed"
            }
        }
    } catch {
        $errorMessage = $_.Exception.Message
        if ($null -ne $process -and -not $process.HasExited) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        }
        $status = "failed"
    } finally {
        $wallClock.Stop()
    }

    $row = [PSCustomObject]@{
        run_index = $rows.Count + 1
        case_index = $CaseIndex
        map = $Case.map
        scenario_type = $Case.scenario_type
        scenario_id = $Case.scenario_id
        agents = $Case.agents
        instance = $Case.instance
        algorithm = $Algorithm.name
        seed = $Seed
        time_limit_seconds = $TimeLimitSeconds
        status = $status
        exit_code = $exitCode
        wall_seconds = [Math]::Round($wallClock.Elapsed.TotalSeconds, 6)
        method = Get-YamlScalar $solutionPath "method"
        cost = Get-YamlScalar $solutionPath "cost"
        makespan = Get-YamlScalar $solutionPath "makespan"
        reported_runtime = Get-YamlScalar $solutionPath "runtime"
        final_success = Get-YamlScalar $diagnosticsPath "final_success"
        timed_out = Get-YamlScalar $diagnosticsPath "timed_out"
        out_of_memory = Get-YamlScalar $diagnosticsPath "out_of_memory"
        error = $errorMessage
        input_file = $inputPath
        solution_file = $solutionPath
        diagnostics_file = if (Test-Path -LiteralPath $diagnosticsPath) {
            $diagnosticsPath
        } else {
            ""
        }
        stdout_file = $stdoutPath
        stderr_file = $stderrPath
        finished_at = (Get-Date).ToString("o")
    }
    $script:rows += $row
    $completedKeys[$key] = $true
    Export-AtomicCsv $rows $combinedSummaryPath

    $algorithmRows = @($rows | Where-Object {
        $_.algorithm -eq $Algorithm.name
    })
    Export-AtomicCsv $algorithmRows `
        (Join-Path $algorithmOutput "summary.csv")
    Write-Progress "running" "" "" $CaseIndex 0 `
        ("Completed {0}: {1}" -f $Algorithm.name, $status)
}

try {
    Write-Progress "running" "" "" 0 0 "Batch initialized."
    for ($caseIndex = 1; $caseIndex -le $cases.Count; ++$caseIndex) {
        $case = $cases[$caseIndex - 1]

        # Alternate which implementation runs first so warm-up or thermal
        # drift does not systematically favor one algorithm.
        $orderedAlgorithms = if (($caseIndex % 2) -eq 1) {
            @($algorithms[0], $algorithms[1])
        } else {
            @($algorithms[1], $algorithms[0])
        }
        foreach ($algorithm in $orderedAlgorithms) {
            Invoke-OneRun $case $algorithm $caseIndex
        }
    }

    $aggregate = @(
        $rows |
            Group-Object algorithm, map, agents |
            ForEach-Object {
                $groupRows = @($_.Group)
                $successfulRows = @($groupRows | Where-Object {
                    $_.status -eq "success"
                })
                $runtimeValues = @(
                    $successfulRows |
                        Where-Object {
                            -not [string]::IsNullOrWhiteSpace(
                                $_.reported_runtime
                            )
                        } |
                        ForEach-Object { [double]$_.reported_runtime }
                )
                [PSCustomObject]@{
                    algorithm = $groupRows[0].algorithm
                    map = $groupRows[0].map
                    agents = $groupRows[0].agents
                    instances = $groupRows.Count
                    success = $successfulRows.Count
                    success_rate_percent = [Math]::Round(
                        100.0 * $successfulRows.Count / $groupRows.Count,
                        3
                    )
                    timeout = @($groupRows | Where-Object {
                        $_.status -eq "timeout"
                    }).Count
                    failed = @($groupRows | Where-Object {
                        $_.status -eq "failed"
                    }).Count
                    successful_average_runtime = if (
                        $runtimeValues.Count -gt 0
                    ) {
                        [Math]::Round(
                            ($runtimeValues | Measure-Object -Average).Average,
                            6
                        )
                    } else {
                        ""
                    }
                }
            } |
            Sort-Object algorithm, map, { [int]$_.agents }
    )
    Export-AtomicCsv $aggregate $aggregatePath
    Write-Progress "completed" "" "" $totalCases 0 `
        "All requested runs completed."
    Write-Host "completed: $($rows.Count) runs"
} catch {
    Write-Progress "failed" "" "" 0 0 $_.Exception.Message
    throw
}
