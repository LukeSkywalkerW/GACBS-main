param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory = "results/gacbs-impact-movingai-even-screen",
    [string]$Executable = "build/Release/main.exe",
    [ValidateSet("gacbs", "gacbs_pc_screen", "gacbs_pc",
        "gacbs_corridor_screen", "gacbs_corridor",
        "gacbs_pc_corridor", "gacbs_pc_corridor_joint",
        "gacbs_corridor_verified", "gacbs_pc_corridor_verified")]
    [string]$Algorithm = "gacbs",
    [ValidateSet("even", "random")]
    [string]$ScenarioType = "even",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$Repetitions = 1,
    [int[]]$AgentCounts = @(8, 12, 16),
    [int]$InstancesPerAgentCount = 4,
    [string[]]$Maps = @(
        "maze-32-32-2",
        "random-32-32-20",
        "room-64-64-16",
        "warehouse-10-20-10-2-1",
        "den312d"
    ),
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($Repetitions -le 0) {
    throw "Repetitions must be a positive integer."
}
if ($InstancesPerAgentCount -le 0) {
    throw "InstancesPerAgentCount must be a positive integer."
}
if ($Maps.Count -eq 0 -or $AgentCounts.Count -eq 0) {
    throw "Maps and AgentCounts must both be non-empty."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$batchScript = Join-Path $PSScriptRoot "run_gacbs_audit_batch.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

$aggregateRows = @()
foreach ($mapName in $Maps) {
    $mapDatasetRoot = Join-Path $DatasetRoot (Join-Path $mapName $ScenarioType)
    $mapOutputDirectory = Join-Path $OutputDirectory $mapName
    $mapDatasetPath = Join-Path $repositoryRoot $mapDatasetRoot
    if (-not (Test-Path -LiteralPath $mapDatasetPath -PathType Container)) {
        throw "Moving AI map/type dataset not found: $mapDatasetPath"
    }

    Write-Host "map: $mapName / $ScenarioType"
    & $batchScript `
        -DatasetRoot $mapDatasetRoot `
        -OutputDirectory $mapOutputDirectory `
        -Executable $Executable `
        -Algorithm $Algorithm `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions $Repetitions `
        -AgentCounts $AgentCounts `
        -MaxInstancesPerAgentCount $InstancesPerAgentCount `
        -Resume:$Resume
    if (-not $?) {
        throw "Batch audit failed for $mapName / $ScenarioType"
    }

    $mapSummary = Join-Path $repositoryRoot (Join-Path $mapOutputDirectory "summary.csv")
    foreach ($row in (Import-Csv -LiteralPath $mapSummary)) {
        $row | Add-Member -NotePropertyName map -NotePropertyValue $mapName
        $row | Add-Member -NotePropertyName scenario_type -NotePropertyValue $ScenarioType
        $aggregateRows += $row
    }
    $aggregateRows | Export-Csv -LiteralPath (Join-Path $outputPath "summary.csv") `
        -NoTypeInformation -Encoding utf8
    Write-Host "map complete: $mapName; aggregate cases: $($aggregateRows.Count)"
}

Write-Host "wrote aggregate summary: $(Join-Path $outputPath 'summary.csv')"
