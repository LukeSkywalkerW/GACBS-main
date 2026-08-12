param(
    [string]$SourceSummary =
        "results/gacbs-pc-corridor-topk-dense200-k8-60s-seed1/summary.csv",
    [string]$OutputDirectory =
        "results/gacbs-pc-corridor-topk-ranked28-60s-seed1",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$sourcePath = Join-Path $repositoryRoot $SourceSummary
$outputPath = Join-Path $repositoryRoot $OutputDirectory

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Top-K dense-200 summary not found: $sourcePath"
}

$selected = @(
    Import-Csv -LiteralPath $sourcePath |
        Where-Object { [double]$_.corridor_topk_selected_rank_max -gt 1 } |
        Sort-Object map, scenario_type, agents, instance |
        Select-Object map, scenario_type, instance, agents,
            corridor_topk_selected_rank_mean, corridor_topk_selected_rank_max
)
if ($selected.Count -ne 28) {
    throw "Expected 28 rank>1 cases, found $($selected.Count)."
}

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
$manifest = Join-Path $outputPath "selected_rank_gt1_cases.csv"
$selected | Export-Csv -LiteralPath $manifest -NoTypeInformation -Encoding utf8

$configurations = @(
    [PSCustomObject]@{ mode = "gacbs_pc"; algorithm = "gacbs_pc"; top_k = 1 },
    [PSCustomObject]@{ mode = "topk_1"; algorithm = "gacbs_pc_corridor_topk"; top_k = 1 },
    [PSCustomObject]@{ mode = "topk_4"; algorithm = "gacbs_pc_corridor_topk"; top_k = 4 },
    [PSCustomObject]@{ mode = "topk_8"; algorithm = "gacbs_pc_corridor_topk"; top_k = 8 }
)

$combined = @()
foreach ($configuration in $configurations) {
    $modeOutput = Join-Path $OutputDirectory $configuration.mode
    Write-Host ("mode start: {0}; cases: {1}" -f $configuration.mode, $selected.Count)
    & $targetedScript `
        -ManifestPath $manifest `
        -OutputDirectory $modeOutput `
        -Executable $Executable `
        -Algorithm $configuration.algorithm `
        -CorridorTopK $configuration.top_k `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Resume:$Resume
    if (-not $?) {
        throw "Ranked-28 batch failed for $($configuration.mode)."
    }

    $modeSummary = Join-Path $repositoryRoot (Join-Path $modeOutput "summary.csv")
    foreach ($row in (Import-Csv -LiteralPath $modeSummary)) {
        $row | Add-Member -NotePropertyName experiment_mode -NotePropertyValue $configuration.mode
        $row | Add-Member -NotePropertyName requested_top_k -NotePropertyValue $configuration.top_k
        $combined += $row
    }
    $combined | Export-Csv -LiteralPath (Join-Path $outputPath "summary.csv") `
        -NoTypeInformation -Encoding utf8
    Write-Host ("mode complete: {0}; aggregate runs: {1}" -f `
        $configuration.mode, $combined.Count)
}

Write-Host "GACBS-PC-Corridor Top-K rank>1 paired comparison complete"
