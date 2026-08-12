param(
    [string]$ManifestPath =
        "dataset_sample/movingai/warehouse_local_dense20_45_random25/manifest.csv",
    [string]$DatasetRoot =
        "dataset_sample/movingai/warehouse_local_dense20_45_random25",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [string]$OutputDirectory =
        "results/gacbs-warehouse-local-dense20-45-three-mode-20260812-60s-seed1",
    [double]$TimeLimitSeconds = 60,
    [UInt64]$Seed = 1,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$plannedRuns = 450
$agentLevels = @(20, 25, 30, 35, 40, 45)

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return [IO.Path]::GetFullPath((Join-Path $repositoryRoot $Path))
}

function Get-SHA256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $sha256 = [Security.Cryptography.SHA256]::Create()
        try {
            return ([BitConverter]::ToString(
                $sha256.ComputeHash($stream))).Replace("-", "")
        } finally {
            $sha256.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
}

$manifestFullPath = Resolve-RepositoryPath $ManifestPath
$datasetFullPath = Resolve-RepositoryPath $DatasetRoot
$executableFullPath = Resolve-RepositoryPath $Executable
$outputFullPath = Resolve-RepositoryPath $OutputDirectory
$referenceResults = Resolve-RepositoryPath `
    "results/gacbs-corridor500-five-mode-20260809-60s-seed1"

foreach ($requiredPath in @(
    $manifestFullPath, $datasetFullPath, $executableFullPath,
    $targetedScript, $referenceResults
)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Required path not found: $requiredPath"
    }
}
if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}

$sourceCases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($sourceCases.Count -ne 150) {
    throw "Warehouse dense manifest must contain 150 cases; found $($sourceCases.Count)."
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

$actualMaps = @($cases.map | Sort-Object -Unique)
if (($actualMaps -join ",") -ne "warehouse-10-20-10-2-1") {
    throw "Manifest must contain only warehouse-10-20-10-2-1."
}
$actualScenarioTypes = @($cases.scenario_type | Sort-Object -Unique)
if (($actualScenarioTypes -join ",") -ne "random") {
    throw "Manifest must contain only random scenarios."
}
$actualAgents = @($cases.agents | ForEach-Object { [int]$_ } |
    Sort-Object -Unique)
if (($actualAgents -join ",") -ne (($agentLevels | Sort-Object) -join ",")) {
    throw "Unexpected agent levels in Warehouse dense manifest."
}

$modes = @(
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

New-Item -ItemType Directory -Force -Path $outputFullPath | Out-Null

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
        ($elapsedSeconds / $CompletedRuns) * ($plannedRuns - $CompletedRuns)
    } else { $null }
    [pscustomobject]@{
        state = $State
        phase = $Phase
        completed_runs = $CompletedRuns
        planned_main_runs = $plannedRuns
        remaining_runs = [Math]::Max(0, $plannedRuns - $CompletedRuns)
        progress_percent = [Math]::Round(
            100.0 * $CompletedRuns / $plannedRuns, 2)
        elapsed_seconds = [Math]::Round($elapsedSeconds, 1)
        estimated_remaining_seconds = if ($null -eq $estimatedRemainingSeconds) {
            $null
        } else { [Math]::Round($estimatedRemainingSeconds, 1) }
        current_message = $Message
        executable = $executableFullPath
        executable_sha256 = Get-SHA256 $executableFullPath
        manifest = $manifestFullPath
        manifest_sha256 = Get-SHA256 $manifestFullPath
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
$referenceMetadata = Get-Content -LiteralPath `
    (Join-Path $referenceResults "run-metadata.json") -Raw | ConvertFrom-Json
$metadata = [pscustomobject]@{
    design = "Warehouse local dense 20-45 agents x three paired corridor policies"
    map = "warehouse-10-20-10-2-1"
    agent_levels = $agentLevels
    scenario_type = "random"
    scenarios_per_cell = 25
    source_case_count = 150
    planned_run_count = $plannedRuns
    mode_names = @($modes | ForEach-Object { $_.name })
    order_design =
        "Scenario-id blocks 01-25 with cyclic three-mode Latin rotation"
    source_manifest = $manifestFullPath
    source_manifest_sha256 = Get-SHA256 $manifestFullPath
    executable = $executableFullPath
    executable_sha256 = Get-SHA256 $executableFullPath
    time_limit_seconds = $TimeLimitSeconds
    seed = $Seed
    reused_50_agent_reference = [pscustomobject]@{
        results_root = $referenceResults
        executable_sha256 = $referenceMetadata.executable_sha256
        source_manifest_sha256 = $referenceMetadata.source_manifest_sha256
        time_limit_seconds = $referenceMetadata.time_limit_seconds
        seed = $referenceMetadata.seed
        instances = 25
    }
    started_at = $script:startedAt.ToString("o")
}
$metadata | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath `
    (Join-Path $outputFullPath "run-metadata.json") -Encoding utf8

$fullRows = @()
try {
    Write-Status "running" "main" 0 "Starting 450 Warehouse three-mode runs."
    for ($scenarioId = 1; $scenarioId -le 25; ++$scenarioId) {
        $scenarioCases = @($cases | Where-Object {
            [int]$_.scenario_id -eq $scenarioId
        })
        if ($scenarioCases.Count -ne 6) {
            throw "Scenario $scenarioId expected 6 cases; found $($scenarioCases.Count)."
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
            if ($modeRows.Count -ne 6) {
                throw "Scenario $scenarioLabel mode $($mode.name) has $($modeRows.Count) rows."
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

    if ($fullRows.Count -ne $plannedRuns) {
        throw "Experiment expected $plannedRuns rows; found $($fullRows.Count)."
    }
    Write-Status "complete" "complete" $fullRows.Count `
        "All 450 Warehouse three-mode runs completed."
} catch {
    Write-Status "failed" "failed" $fullRows.Count $_.Exception.Message
    throw
}
