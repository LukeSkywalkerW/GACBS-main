param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "experiments/gacbs_corridor_positive_phase_a.csv",
    [string]$OutputDirectory = "results/gacbs-corridor-targeted",
    [string]$Executable = "build/Release/main.exe",
    [ValidateSet("gacbs", "gacbs_pc_screen", "gacbs_pc",
        "gacbs_corridor_screen", "gacbs_corridor",
        "gacbs_pc_corridor", "gacbs_pc_corridor_joint",
        "gacbs_corridor_verified", "gacbs_pc_corridor_verified",
        "gacbs_pc_corridor_topk")]
    [string]$Algorithm = "gacbs",
    [ValidateRange(1, 16)]
    [int]$CorridorTopK = 4,
    [ValidateSet("fixed", "adaptive")]
    [string]$CorridorTopKPolicy = "adaptive",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$Repetitions = 1,
    [int]$SkipCases = 0,
    [int]$MaxCases = 0,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}
if ($Repetitions -le 0) {
    throw "Repetitions must be a positive integer."
}
if ($MaxCases -lt 0) {
    throw "MaxCases must be zero (all cases) or a positive integer."
}
if ($SkipCases -lt 0) {
    throw "SkipCases must be zero or a positive integer."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$batchScript = Join-Path $PSScriptRoot "run_gacbs_audit_batch.ps1"
$manifestFullPath = if ([IO.Path]::IsPathRooted($ManifestPath)) {
    $ManifestPath
} else {
    Join-Path $repositoryRoot $ManifestPath
}
$outputPath = Join-Path $repositoryRoot $OutputDirectory

if (-not (Test-Path -LiteralPath $manifestFullPath -PathType Leaf)) {
    throw "Target manifest not found: $manifestFullPath"
}

$manifestRows = @(Import-Csv -LiteralPath $manifestFullPath)
$requiredColumns = @("map", "scenario_type", "instance", "agents")
foreach ($column in $requiredColumns) {
    if ($manifestRows.Count -eq 0 -or
        -not ($manifestRows[0].PSObject.Properties.Name -contains $column)) {
        throw "Target manifest is missing required column: $column"
    }
}
if ($SkipCases -gt 0) {
    $manifestRows = @($manifestRows | Select-Object -Skip $SkipCases)
}
if ($MaxCases -gt 0) {
    $manifestRows = @($manifestRows | Select-Object -First $MaxCases)
}
if ($manifestRows.Count -eq 0) {
    throw "Target manifest contains no selected cases."
}

New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$aggregateRows = @()
$groups = $manifestRows | Group-Object map, scenario_type
foreach ($group in $groups) {
    $targetRows = @($group.Group)
    $mapName = $targetRows[0].map
    $scenarioType = $targetRows[0].scenario_type
    $mapDatasetRoot = Join-Path $DatasetRoot `
        (Join-Path $mapName $scenarioType)
    $mapOutputDirectory = Join-Path $OutputDirectory `
        (Join-Path $mapName $scenarioType)
    $instanceNames = @($targetRows | ForEach-Object { $_.instance })

    Write-Host ("target group: $mapName / $scenarioType / " +
        "$($instanceNames.Count) cases")
    & $batchScript `
        -DatasetRoot $mapDatasetRoot `
        -OutputDirectory $mapOutputDirectory `
        -Executable $Executable `
        -Algorithm $Algorithm `
        -CorridorTopK $CorridorTopK `
        -CorridorTopKPolicy $CorridorTopKPolicy `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions $Repetitions `
        -InstanceNames $instanceNames `
        -Resume:$Resume
    if (-not $?) {
        throw "Targeted batch failed for $mapName / $scenarioType"
    }

    $mapSummary = Join-Path $repositoryRoot `
        (Join-Path $mapOutputDirectory "summary.csv")
    foreach ($row in (Import-Csv -LiteralPath $mapSummary)) {
        $manifestRow = $targetRows | Where-Object {
            $_.instance -eq $row.instance
        } | Select-Object -First 1
        $row | Add-Member -NotePropertyName map -NotePropertyValue $mapName
        $row | Add-Member -NotePropertyName scenario_type `
            -NotePropertyValue $scenarioType
        foreach ($field in @(
            "phase_a_geometric",
            "phase_a_safe",
            "phase_a_accepted",
            "phase_a_success",
            "phase_a_timed_out"
        )) {
            $value = if ($null -ne $manifestRow -and
                $manifestRow.PSObject.Properties.Name -contains $field) {
                $manifestRow.$field
            } else {
                ""
            }
            $row | Add-Member -NotePropertyName $field `
                -NotePropertyValue $value
        }
        $aggregateRows += $row
    }
    $aggregateRows | Export-Csv -LiteralPath `
        (Join-Path $outputPath "summary.csv") `
        -NoTypeInformation -Encoding utf8
    Write-Host ("target group complete: $mapName / $scenarioType; " +
        "aggregate runs: $($aggregateRows.Count)")
}

Write-Host "wrote targeted summary: $(Join-Path $outputPath 'summary.csv')"
