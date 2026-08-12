param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-pc-corridor-joint-dense-60s-seed1-10inst/selected_cases.csv",
    [string]$OutputDirectory =
        "results/gacbs-verified-corridor-comparison-60s-seed1-10inst",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [ValidateRange(1, 16)]
    [int]$CorridorTopK = 4,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$manifestFullPath = if ([IO.Path]::IsPathRooted($ManifestPath)) {
    $ManifestPath
} else {
    Join-Path $repositoryRoot $ManifestPath
}
$outputPath = Join-Path $repositoryRoot $OutputDirectory

if (-not (Test-Path -LiteralPath $manifestFullPath -PathType Leaf)) {
    throw "Verified-pool comparison manifest not found: $manifestFullPath"
}
$cases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($cases.Count -ne 230) {
    throw "Expected 230 cases, found $($cases.Count)."
}
$groupCount = @($cases | Group-Object map, scenario_type, agents).Count
if ($groupCount -ne 23) {
    throw "Expected 23 map/scenario/agent groups, found $groupCount."
}
foreach ($group in ($cases | Group-Object map, scenario_type, agents)) {
    if ($group.Count -ne 10) {
        throw "Expected 10 cases in group '$($group.Name)', found $($group.Count)."
    }
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$selectedCasesPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $selectedCasesPath `
    -NoTypeInformation -Encoding utf8

Write-Host "selected verified-corridor comparison cases: $($cases.Count)"
Write-Host "selected groups: $groupCount; cases per group: 10"
Write-Host "corridor verified-pool K: $CorridorTopK"

foreach ($algorithm in @(
    "gacbs_pc",
    "gacbs_corridor_verified",
    "gacbs_pc_corridor_verified"
)) {
    Write-Host "verified-corridor comparison mode: $algorithm"
    & $targetedScript `
        -DatasetRoot $DatasetRoot `
        -ManifestPath $selectedCasesPath `
        -OutputDirectory (Join-Path $OutputDirectory $algorithm) `
        -Executable $Executable `
        -Algorithm $algorithm `
        -CorridorTopK $CorridorTopK `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) {
        throw "Verified-corridor comparison failed for: $algorithm"
    }
}

Write-Host "GACBS verified corridor comparison complete"
