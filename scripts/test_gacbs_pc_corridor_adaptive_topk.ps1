param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$InputCase =
        ".\dataset_sample\corridor\adaptive-topk-four-pairs-8.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-pc-corridor-adaptive-topk-regression",
    [int]$TopK = 8,
    [int]$TimeLimitSeconds = 30,
    [UInt64]$Seed = 1
)

$ErrorActionPreference = "Stop"

function Read-YamlScalar {
    param([string]$Path, [string]$Key)
    $match = Select-String -LiteralPath $Path `
        -Pattern "^\s*${Key}:\s*(.+)\s*$" | Select-Object -First 1
    if ($null -eq $match) { throw "Missing key '$Key' in $Path" }
    return $match.Matches[0].Groups[1].Value.Trim()
}

function Invoke-GACBS {
    param([string]$Algorithm, [string]$Stem)
    $diagnostics = Join-Path $OutputDirectory "$Stem-diagnostics.yaml"
    & $Executable --input $InputCase `
        --output (Join-Path $OutputDirectory "$Stem-solution.yaml") `
        --algorithm $Algorithm --gacbs-corridor-top-k $TopK `
        --gacbs-seed $Seed --gacbs-time-limit $TimeLimitSeconds `
        --gacbs-diagnostics $diagnostics `
        1> (Join-Path $OutputDirectory "$Stem-stdout.log") `
        2> (Join-Path $OutputDirectory "$Stem-stderr.log")
    if ($LASTEXITCODE -ne 0) { throw "$Algorithm failed" }
    return $diagnostics
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$pc = Invoke-GACBS "gacbs_pc" "pc"
$topkDiagnostics = Invoke-GACBS "gacbs_pc_corridor_topk" "topk"

$pcCost = [int](Read-YamlScalar $pc "final_cost")
$topkCost = [int](Read-YamlScalar $topkDiagnostics "final_cost")
if ($pcCost -ne $topkCost) {
    throw "Adaptive Top-K cost mismatch: PC=$pcCost Top-K=$topkCost"
}
$ranked = [int](Read-YamlScalar $topkDiagnostics `
    "corridor_topk_candidates_ranked")
$selected = [int](Read-YamlScalar $topkDiagnostics `
    "corridor_topk_candidates_selected")
$skipped = [int](Read-YamlScalar $topkDiagnostics `
    "corridor_topk_adaptive_candidates_skipped")
$truncated = [int](Read-YamlScalar $topkDiagnostics `
    "corridor_topk_adaptive_nodes_truncated")
$effectiveMax = [int](Read-YamlScalar $topkDiagnostics `
    "corridor_topk_effective_k_max")
if ($ranked -le $selected -or $skipped -lt 1 -or $truncated -lt 1) {
    throw "Adaptive Top-K did not truncate the ranked candidate pool"
}
if ($effectiveMax -ge $TopK) {
    throw "Effective K did not stay below the configured upper bound"
}

Write-Host "GACBS adaptive Top-K regression passed"
Write-Host "optimal cost: $topkCost"
Write-Host "ranked=$ranked selected=$selected skipped=$skipped maxK=$effectiveMax"
