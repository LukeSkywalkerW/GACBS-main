param(
    [string]$OutputDirectory =
        "results/gacbs-pc-corridor-topk-smoke-positive-30s-seed1",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [int]$MaxCases = 5,
    [int]$TimeLimitSeconds = 30,
    [UInt64]$Seed = 1
)

$ErrorActionPreference = "Stop"
$targetedScript =
    Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$rootOutput = Join-Path $repositoryRoot $OutputDirectory
New-Item -ItemType Directory -Force -Path $rootOutput | Out-Null

$configurations = @(
    [PSCustomObject]@{
        mode = "gacbs_pc"
        algorithm = "gacbs_pc"
        top_k = 0
    },
    [PSCustomObject]@{
        mode = "topk_1"
        algorithm = "gacbs_pc_corridor_topk"
        top_k = 1
    },
    [PSCustomObject]@{
        mode = "topk_4"
        algorithm = "gacbs_pc_corridor_topk"
        top_k = 4
    },
    [PSCustomObject]@{
        mode = "topk_8"
        algorithm = "gacbs_pc_corridor_topk"
        top_k = 8
    }
)

$combined = @()
foreach ($configuration in $configurations) {
    $modeOutput = Join-Path $OutputDirectory $configuration.mode
    Write-Host ("mode start: {0}" -f $configuration.mode)
    & $targetedScript `
        -OutputDirectory $modeOutput `
        -Executable $Executable `
        -Algorithm $configuration.algorithm `
        -CorridorTopK ([Math]::Max(1, $configuration.top_k)) `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -MaxCases $MaxCases
    if (-not $?) {
        throw "Top-K smoke mode failed: $($configuration.mode)"
    }

    $modeSummary = Join-Path $repositoryRoot `
        (Join-Path $modeOutput "summary.csv")
    foreach ($row in (Import-Csv -LiteralPath $modeSummary)) {
        $row | Add-Member -NotePropertyName experiment_mode `
            -NotePropertyValue $configuration.mode
        $row | Add-Member -NotePropertyName requested_top_k `
            -NotePropertyValue $configuration.top_k
        $combined += $row
    }
    $combined | Export-Csv -LiteralPath `
        (Join-Path $rootOutput "summary.csv") `
        -NoTypeInformation -Encoding utf8
    Write-Host ("mode complete: {0}; combined runs: {1}" -f `
        $configuration.mode, $combined.Count)
}

Write-Host "GACBS-PC-Corridor Top-K smoke complete"
