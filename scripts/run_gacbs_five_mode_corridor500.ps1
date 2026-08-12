param(
    [string]$ManifestPath =
        "dataset_sample/movingai/corridor500_random25/manifest.csv",
    [string]$DatasetRoot =
        "dataset_sample/movingai/corridor500_random25",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [string]$OutputDirectory =
        "results/gacbs-corridor500-five-mode-20260809-60s-seed1",
    [double]$TimeLimitSeconds = 60,
    [UInt64]$Seed = 1,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return [IO.Path]::GetFullPath((Join-Path $repositoryRoot $Path))
}

$manifestFullPath = Resolve-RepositoryPath $ManifestPath
$datasetFullPath = Resolve-RepositoryPath $DatasetRoot
$executableFullPath = Resolve-RepositoryPath $Executable
$outputFullPath = Resolve-RepositoryPath $OutputDirectory
foreach ($requiredPath in @(
    $manifestFullPath, $datasetFullPath, $executableFullPath, $targetedScript
)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Required path not found: $requiredPath"
    }
}
if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}

$sourceCases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($sourceCases.Count -ne 500) {
    throw "Corridor manifest must contain exactly 500 cases; " +
        "found $($sourceCases.Count)."
}
$cases = @($sourceCases | ForEach-Object {
    [pscustomobject]@{
        map = $_.map
        scenario_type = $_.scenario_type
        scenario_id = $_.scenario_id
        agents = $_.agents
        instance = [IO.Path]::GetFileName($_.instance)
        source_scenario = $_.source_scenario
    }
})

$expectedAgents = @{
    "random-32-32-20" = @(30, 40, 50, 60, 70)
    "warehouse-10-20-10-2-1" = @(50, 70, 90, 110, 130)
    "room-64-64-8" = @(15, 20, 25, 30, 35)
    "maze-128-128-1" = @(6, 9, 12, 15, 18)
}
foreach ($mapName in $expectedAgents.Keys) {
    $mapCases = @($cases | Where-Object { $_.map -eq $mapName })
    if ($mapCases.Count -ne 125) {
        throw "Map $mapName expected 125 cases; found $($mapCases.Count)."
    }
    $actualAgents = @($mapCases.agents | ForEach-Object { [int]$_ } |
        Sort-Object -Unique)
    if (($actualAgents -join ",") -ne
        (($expectedAgents[$mapName] | Sort-Object) -join ",")) {
        throw "Unexpected agent levels for map $mapName."
    }
}

New-Item -ItemType Directory -Force -Path $outputFullPath | Out-Null

$modes = @(
    [pscustomobject]@{ name = "gacbs"; algorithm = "gacbs";
        top_k = 1; policy = "fixed" },
    [pscustomobject]@{ name = "gacbs_pc"; algorithm = "gacbs_pc";
        top_k = 1; policy = "fixed" },
    [pscustomobject]@{ name = "fixed_k1";
        algorithm = "gacbs_pc_corridor_topk";
        top_k = 1; policy = "fixed" },
    [pscustomobject]@{ name = "fixed_k8";
        algorithm = "gacbs_pc_corridor_topk";
        top_k = 8; policy = "fixed" },
    [pscustomobject]@{ name = "adaptive_k8";
        algorithm = "gacbs_pc_corridor_topk";
        top_k = 8; policy = "adaptive" }
)

function Write-Status(
    [string]$State,
    [string]$Phase,
    [int]$CompletedRuns,
    [string]$Message
) {
    $elapsedSeconds = if ($null -ne $script:startedAt) {
        [Math]::Max(0, ((Get-Date) - $script:startedAt).TotalSeconds)
    } else { 0 }
    $estimatedRemainingSeconds = if ($CompletedRuns -gt 0) {
        ($elapsedSeconds / $CompletedRuns) * (2500 - $CompletedRuns)
    } else { $null }
    [pscustomobject]@{
        state = $State
        phase = $Phase
        completed_runs = $CompletedRuns
        planned_main_runs = 2500
        remaining_runs = [Math]::Max(0, 2500 - $CompletedRuns)
        progress_percent = [Math]::Round(100.0 * $CompletedRuns / 2500, 2)
        elapsed_seconds = [Math]::Round($elapsedSeconds, 1)
        estimated_remaining_seconds = if ($null -eq $estimatedRemainingSeconds) {
            $null
        } else { [Math]::Round($estimatedRemainingSeconds, 1) }
        current_message = $Message
        executable = $executableFullPath
        executable_sha256 = (Get-FileHash -LiteralPath $executableFullPath `
            -Algorithm SHA256).Hash
        manifest = $manifestFullPath
        manifest_sha256 = (Get-FileHash -LiteralPath $manifestFullPath `
            -Algorithm SHA256).Hash
        seed = $Seed
        time_limit_seconds = $TimeLimitSeconds
        updated_at = (Get-Date).ToString("o")
        runner_pid = $PID
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath `
        (Join-Path $outputFullPath "status.json") -Encoding utf8
}

function Invoke-Mode(
    [object]$Mode,
    [string]$SelectedManifest,
    [string]$RelativeOutput
) {
    & $targetedScript `
        -DatasetRoot $DatasetRoot `
        -ManifestPath $SelectedManifest `
        -OutputDirectory $RelativeOutput `
        -Executable $Executable `
        -Algorithm $Mode.algorithm `
        -CorridorTopK $Mode.top_k `
        -CorridorTopKPolicy $Mode.policy `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) {
        throw "Mode batch failed: $($Mode.name), manifest=$SelectedManifest"
    }
}

$script:startedAt = Get-Date
$metadata = [pscustomobject]@{
    design = "500 corridor-heavy MovingAI cases x five paired GACBS modes"
    maps = @($expectedAgents.Keys | Sort-Object)
    agent_levels = $expectedAgents
    scenario_type = "random"
    scenarios_per_cell = 25
    source_case_count = 500
    planned_run_count = 2500
    mode_names = @($modes | ForEach-Object { $_.name })
    order_design =
        "Scenario-id blocks 01-25 with cyclic five-mode Latin rotation"
    source_manifest = $manifestFullPath
    source_manifest_sha256 = (Get-FileHash -LiteralPath $manifestFullPath `
        -Algorithm SHA256).Hash
    executable = $executableFullPath
    executable_sha256 = (Get-FileHash -LiteralPath $executableFullPath `
        -Algorithm SHA256).Hash
    time_limit_seconds = $TimeLimitSeconds
    seed = $Seed
    started_at = $script:startedAt.ToString("o")
}
$metadata | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath `
    (Join-Path $outputFullPath "run-metadata.json") -Encoding utf8

$fullRows = @()
try {
    Write-Status "running" "main" 0 "Starting 2500 five-mode runs."
    for ($scenarioId = 1; $scenarioId -le 25; ++$scenarioId) {
        $scenarioCases = @($cases | Where-Object {
            [int]$_.scenario_id -eq $scenarioId
        })
        if ($scenarioCases.Count -ne 20) {
            throw "Scenario $scenarioId expected 20 cases; " +
                "found $($scenarioCases.Count)."
        }
        $scenarioLabel = "{0:D2}" -f $scenarioId
        $scenarioManifest = Join-Path $outputFullPath `
            "manifest-scenario-$scenarioLabel.csv"
        $scenarioCases | Export-Csv -LiteralPath $scenarioManifest `
            -NoTypeInformation -Encoding utf8

        $rotation = ($scenarioId - 1) % $modes.Count
        $orderedModes = @()
        for ($offset = 0; $offset -lt $modes.Count; ++$offset) {
            $orderedModes += $modes[($rotation + $offset) % $modes.Count]
        }
        foreach ($mode in $orderedModes) {
            Write-Status "running" "main" $fullRows.Count `
                "Scenario $scenarioLabel, mode $($mode.name)"
            $relativeOutput = Join-Path $OutputDirectory `
                (Join-Path "main" (Join-Path "scenario-$scenarioLabel" `
                    $mode.name))
            Invoke-Mode $mode $scenarioManifest $relativeOutput
            $summaryPath = Join-Path $outputFullPath `
                (Join-Path "main" (Join-Path "scenario-$scenarioLabel" `
                    (Join-Path $mode.name "summary.csv")))
            $modeRows = @(Import-Csv -LiteralPath $summaryPath)
            if ($modeRows.Count -ne 20) {
                throw "Scenario $scenarioLabel mode $($mode.name) " +
                    "has $($modeRows.Count) rows."
            }
            foreach ($row in $modeRows) {
                $row | Add-Member -NotePropertyName mode `
                    -NotePropertyValue $mode.name -Force
                $row | Add-Member -NotePropertyName scenario_block `
                    -NotePropertyValue $scenarioLabel -Force
                $fullRows += $row
            }
            $fullRows | Export-Csv -LiteralPath `
                (Join-Path $outputFullPath "summary.csv") `
                -NoTypeInformation -Encoding utf8
            Write-Status "running" "main" $fullRows.Count `
                "Completed scenario $scenarioLabel, mode $($mode.name)"
        }
    }

    if ($fullRows.Count -ne 2500) {
        throw "Main experiment expected 2500 rows; found $($fullRows.Count)."
    }
    Write-Status "complete" "complete" $fullRows.Count `
        "All 2500 corridor-heavy five-mode runs completed."
} catch {
    Write-Status "failed" "failed" $fullRows.Count $_.Exception.Message
    throw
}
