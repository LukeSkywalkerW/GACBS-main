param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-pc-corridor-joint-dense-60s-seed1-10inst/selected_cases.csv",
    [string]$OutputDirectory =
        "results/gacbs-original-verified-comparison-60s-seed1-10inst",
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
    throw "Original GACBS comparison manifest not found: $manifestFullPath"
}
$cases = @(Import-Csv -LiteralPath $manifestFullPath)
if ($cases.Count -ne 230) {
    throw "Expected 230 cases, found $($cases.Count)."
}
$groups = @($cases | Group-Object map, scenario_type, agents)
if ($groups.Count -ne 23) {
    throw "Expected 23 map/scenario/agent groups, found $($groups.Count)."
}
foreach ($group in $groups) {
    if ($group.Count -ne 10) {
        throw "Expected 10 cases in group '$($group.Name)', found $($group.Count)."
    }
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$selectedCasesPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $selectedCasesPath `
    -NoTypeInformation -Encoding utf8

Write-Host "selected original GACBS cases: $($cases.Count)"
Write-Host "selected groups: $($groups.Count); cases per group: 10"
Write-Host "original GACBS mode: gacbs"

& $targetedScript `
    -DatasetRoot $DatasetRoot `
    -ManifestPath $selectedCasesPath `
    -OutputDirectory (Join-Path $OutputDirectory "gacbs") `
    -Executable $Executable `
    -Algorithm "gacbs" `
    -Seed $Seed `
    -TimeLimitSeconds $TimeLimitSeconds `
    -Repetitions 1 `
    -Resume:$Resume
if (-not $?) {
    throw "Original GACBS comparison failed."
}

Write-Host "GACBS original 230-case comparison complete"
