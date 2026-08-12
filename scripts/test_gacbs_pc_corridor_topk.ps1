param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$CorridorCase =
        ".\dataset_sample\corridor\corridor-swap-2.yaml",
    [string]$NonCorridorCase =
        ".\dataset_sample\corridor\non-corridor-perpendicular-2.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-pc-corridor-topk-regression",
    [int]$TimeLimitSeconds = 30,
    [UInt64]$Seed = 1
)

$ErrorActionPreference = "Stop"

function Read-YamlScalar {
    param([string]$Path, [string]$Key)
    $match = Select-String -LiteralPath $Path `
        -Pattern "^\s*${Key}:\s*(.+)\s*$" | Select-Object -First 1
    if ($null -eq $match) {
        throw "Missing key '$Key' in $Path"
    }
    return $match.Matches[0].Groups[1].Value.Trim()
}

function Invoke-GACBS {
    param(
        [string]$InputPath,
        [string]$Algorithm,
        [string]$Stem,
        [int]$TopK = 4
    )
    $diagnostics = Join-Path $OutputDirectory "$Stem-diagnostics.yaml"
    $stdout = Join-Path $OutputDirectory "$Stem-stdout.log"
    $stderr = Join-Path $OutputDirectory "$Stem-stderr.log"
    & $Executable --input $InputPath `
        --output (Join-Path $OutputDirectory "$Stem-solution.yaml") `
        --algorithm $Algorithm `
        --gacbs-corridor-top-k $TopK `
        --gacbs-seed $Seed `
        --gacbs-time-limit $TimeLimitSeconds `
        --gacbs-diagnostics $diagnostics 1> $stdout 2> $stderr
    if ($LASTEXITCODE -ne 0) {
        $errorText = Get-Content -LiteralPath $stderr -Raw
        throw ("$Algorithm (K=$TopK) failed with exit code " +
            "$LASTEXITCODE`: $errorText")
    }
    return $diagnostics
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$pcCorridorDiagnostics = Invoke-GACBS `
    -InputPath $CorridorCase -Algorithm "gacbs_pc" `
    -Stem "corridor-pc"
$pcCorridorCost =
    [int](Read-YamlScalar $pcCorridorDiagnostics "final_cost")

foreach ($topK in @(1, 4, 8)) {
    $diagnostics = Invoke-GACBS `
        -InputPath $CorridorCase `
        -Algorithm "gacbs_pc_corridor_topk" `
        -Stem "corridor-topk-$topK" -TopK $topK
    if ((Read-YamlScalar $diagnostics "final_success") -ne "true") {
        throw "Top-K K=$topK did not solve the corridor case"
    }
    $cost = [int](Read-YamlScalar $diagnostics "final_cost")
    if ($cost -ne $pcCorridorCost) {
        throw "Corridor cost mismatch: PC=$pcCorridorCost K=$topK cost=$cost"
    }
    if ((Read-YamlScalar $diagnostics "corridor_topk_enabled") -ne
        "true") {
        throw "Top-K diagnostics are not enabled for K=$topK"
    }
    if ([int](Read-YamlScalar $diagnostics `
            "corridor_topk_requested") -ne $topK) {
        throw "Top-K request was not preserved for K=$topK"
    }
    if ([int](Read-YamlScalar $diagnostics `
            "corridor_topk_nodes_with_acceptance") -lt 1) {
        throw "Top-K K=$topK accepted no corridor candidate"
    }
    if ((Read-YamlScalar $diagnostics `
            "corridor_pruning_enabled") -ne "true") {
        throw "Top-K K=$topK did not enable corridor macro pruning"
    }
    if ([int](Read-YamlScalar $diagnostics `
            "corridor_constraints_materialized") -lt 2) {
        throw "Top-K K=$topK did not materialize corridor macro constraints"
    }
}

$pcFallbackDiagnostics = Invoke-GACBS `
    -InputPath $NonCorridorCase -Algorithm "gacbs_pc" `
    -Stem "fallback-pc"
$topkFallbackDiagnostics = Invoke-GACBS `
    -InputPath $NonCorridorCase `
    -Algorithm "gacbs_pc_corridor_topk" `
    -Stem "fallback-topk-4" -TopK 4

if ((Read-YamlScalar $pcFallbackDiagnostics "final_success") -ne "true" -or
    (Read-YamlScalar $topkFallbackDiagnostics "final_success") -ne "true") {
    throw "PC and Top-K must both solve the fallback case"
}
$pcFallbackCost =
    [int](Read-YamlScalar $pcFallbackDiagnostics "final_cost")
$topkFallbackCost =
    [int](Read-YamlScalar $topkFallbackDiagnostics "final_cost")
if ($pcFallbackCost -ne $topkFallbackCost) {
    throw ("Fallback cost mismatch: PC=$pcFallbackCost " +
        "Top-K=$topkFallbackCost")
}
if ([int](Read-YamlScalar $topkFallbackDiagnostics `
        "corridor_reasoning_accepted") -ne 0) {
    throw "Non-corridor case unexpectedly accepted corridor reasoning"
}
if ([int](Read-YamlScalar $topkFallbackDiagnostics `
        "corridor_topk_standard_fallbacks") -lt 1) {
    throw "Top-K fallback was not recorded"
}

Write-Host "GACBS-PC-Corridor-TopK regression passed"
Write-Host "corridor-pruned optimal cost: $pcCorridorCost"
Write-Host "validated K values: 1, 4, 8"
Write-Host "non-corridor fallback cost: $topkFallbackCost"
