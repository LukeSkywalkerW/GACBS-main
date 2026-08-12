param(
    [string]$ManifestPath =
        "dataset_sample/movingai/paper_cases_random25/manifest.csv",
    [string]$DatasetRoot =
        "dataset_sample/movingai/paper_cases_random25",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [string]$OutputDirectory =
        "results/gacbs-paper675-five-mode-20260808-60s-seed1",
    [double]$TimeLimitSeconds = 60,
    [UInt64]$Seed = 1,
    [switch]$PilotOnly,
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
if ($sourceCases.Count -ne 675) {
    throw "Paper manifest must contain exactly 675 cases; found $($sourceCases.Count)."
}
$cases = @($sourceCases | ForEach-Object {
    [pscustomobject]@{
        map = $_.map
        scenario_type = $_.scenario_type
        scenario_id = $_.scenario_id
        agents = $_.agents
        # The source manifest stores a dataset-root-relative path, whereas
        # run_gacbs_targeted_screen groups by map/scenario and requires a leaf
        # filename for its InstanceNames filter.
        instance = [IO.Path]::GetFileName($_.instance)
        source_scenario = $_.source_scenario
    }
})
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
    [pscustomobject]@{
        state = $State
        phase = $Phase
        completed_runs = $CompletedRuns
        planned_pilot_runs = 45
        planned_main_runs = 3375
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

$metadata = [pscustomobject]@{
    design = "GACBS paper 675 cases x five paired modes"
    mode_names = @($modes | ForEach-Object { $_.name })
    order_design =
        "Scenario-id blocks 01-25 with cyclic five-mode Latin rotation"
    pilot_design =
        "3 maps x low/middle/high agent level x scenario 13 x five modes"
    source_manifest = $manifestFullPath
    source_manifest_sha256 = (Get-FileHash -LiteralPath $manifestFullPath `
        -Algorithm SHA256).Hash
    executable = $executableFullPath
    executable_sha256 = (Get-FileHash -LiteralPath $executableFullPath `
        -Algorithm SHA256).Hash
    time_limit_seconds = $TimeLimitSeconds
    seed = $Seed
    started_at = (Get-Date).ToString("o")
}
$metadata | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath `
    (Join-Path $outputFullPath "run-metadata.json") -Encoding utf8

$pilotTargets = @{
    "maze-32-32-2" = @(1, 7, 16)
    "Paris_1_256" = @(1, 22, 40)
    "w_woundedcoast" = @(1, 10, 19)
}
$pilotCases = @($cases | Where-Object {
    [int]$_.scenario_id -eq 13 -and
    $pilotTargets.ContainsKey($_.map) -and
    $pilotTargets[$_.map] -contains [int]$_.agents
})
if ($pilotCases.Count -ne 9) {
    throw "Pilot selection expected 9 cases; found $($pilotCases.Count)."
}
$pilotManifest = Join-Path $outputFullPath "manifest-pilot9.csv"
$pilotCases | Export-Csv -LiteralPath $pilotManifest `
    -NoTypeInformation -Encoding utf8

$completedRuns = 0
try {
    Write-Status "running" "pilot" 0 "Starting 45-run five-mode pilot."
    foreach ($mode in $modes) {
        $relativeOutput = Join-Path $OutputDirectory `
            (Join-Path "pilot45" $mode.name)
        Invoke-Mode $mode $pilotManifest $relativeOutput
        $completedRuns += 9
        Write-Status "running" "pilot" $completedRuns `
            "Pilot mode completed: $($mode.name)"
    }

    $pilotRows = @()
    foreach ($mode in $modes) {
        $summaryPath = Join-Path $outputFullPath `
            (Join-Path "pilot45" (Join-Path $mode.name "summary.csv"))
        $modeRows = @(Import-Csv -LiteralPath $summaryPath)
        if ($modeRows.Count -ne 9) {
            throw "Pilot mode $($mode.name) has $($modeRows.Count) rows."
        }
        foreach ($row in $modeRows) {
            $row | Add-Member -NotePropertyName mode `
                -NotePropertyValue $mode.name -Force
            $pilotRows += $row
        }
    }
    if (@($pilotRows | Where-Object {
        $_.exit_code -ne "0" -or $_.out_of_memory -eq "true"
    }).Count -gt 0) {
        throw "Pilot contains a failed or out-of-memory run."
    }
    $pilotRows | Export-Csv -LiteralPath `
        (Join-Path $outputFullPath "pilot45-summary.csv") `
        -NoTypeInformation -Encoding utf8

    if ($PilotOnly) {
        Write-Status "complete" "pilot-only" $completedRuns `
            "Pilot accepted; full experiment not requested."
        exit 0
    }

    $fullRows = @()
    for ($scenarioId = 1; $scenarioId -le 25; ++$scenarioId) {
        $scenarioCases = @($cases | Where-Object {
            [int]$_.scenario_id -eq $scenarioId
        })
        if ($scenarioCases.Count -ne 27) {
            throw "Scenario $scenarioId expected 27 cases; " +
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
            Write-Status "running" "main" $completedRuns `
                "Scenario $scenarioLabel, mode $($mode.name)"
            $relativeOutput = Join-Path $OutputDirectory `
                (Join-Path "main" (Join-Path "scenario-$scenarioLabel" `
                    $mode.name))
            Invoke-Mode $mode $scenarioManifest $relativeOutput
            $summaryPath = Join-Path $outputFullPath `
                (Join-Path "main" (Join-Path "scenario-$scenarioLabel" `
                    (Join-Path $mode.name "summary.csv")))
            $modeRows = @(Import-Csv -LiteralPath $summaryPath)
            if ($modeRows.Count -ne 27) {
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
            $completedRuns += 27
            $fullRows | Export-Csv -LiteralPath `
                (Join-Path $outputFullPath "summary.csv") `
                -NoTypeInformation -Encoding utf8
        }
    }

    if ($fullRows.Count -ne 3375) {
        throw "Main experiment expected 3375 rows; found $($fullRows.Count)."
    }
    Write-Status "complete" "complete" $completedRuns `
        "Pilot and all 3375 paper-aligned five-mode runs completed."
} catch {
    Write-Status "failed" "failed" $completedRuns $_.Exception.Message
    throw
}
