param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-corridor-dense-pilot-60s-seed1-10inst/selected_cases.csv",
    [string]$OutputDirectory =
        "results/gacbs-pc-corridor-joint-dense-60s-seed1-10inst",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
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
    throw "Dense comparison manifest not found: $manifestFullPath"
}
$cases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($cases.Count -ne 230) {
    throw "Expected 230 dense-pilot cases, found $($cases.Count)."
}
$groupCount = @($cases | Group-Object map, scenario_type, agents).Count
if ($groupCount -ne 23) {
    throw "Expected 23 map/scenario/agent groups, found $groupCount."
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$selectedCasesPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $selectedCasesPath `
    -NoTypeInformation -Encoding utf8
Write-Host "selected joint dense comparison cases: $($cases.Count)"

foreach ($algorithm in @(
    "gacbs_pc_corridor",
    "gacbs_pc_corridor_joint"
)) {
    Write-Host "joint dense comparison mode: $algorithm"
    & $targetedScript `
        -DatasetRoot $DatasetRoot `
        -ManifestPath $selectedCasesPath `
        -OutputDirectory (Join-Path $OutputDirectory $algorithm) `
        -Executable $Executable `
        -Algorithm $algorithm `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) {
        throw "Joint dense comparison failed for: $algorithm"
    }
}

Write-Host "GACBS-PC-Corridor joint dense comparison complete"
