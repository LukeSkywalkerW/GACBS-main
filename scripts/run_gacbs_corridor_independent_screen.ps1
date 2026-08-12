param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$ManifestPath =
        "results/gacbs-pc-independent-screen-60s-seed1/selected_cases.csv",
    [string]$OutputDirectory =
        "results/gacbs-corridor-independent-screen-60s-seed1",
    [string]$Executable = "build/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

$ablationScript = Join-Path $PSScriptRoot "run_gacbs_corridor_ablation.ps1"
& $ablationScript `
    -DatasetRoot $DatasetRoot `
    -TargetManifest $ManifestPath `
    -OutputDirectory $OutputDirectory `
    -Executable $Executable `
    -Seed $Seed `
    -TimeLimitSeconds $TimeLimitSeconds `
    -Repetitions 1 `
    -Algorithms @(
        "gacbs",
        "gacbs_corridor_screen",
        "gacbs_corridor"
    ) `
    -Resume:$Resume

if (-not $?) {
    throw "GACBS-Corridor independent screen failed."
}

Write-Host "GACBS-Corridor independent screen complete"
