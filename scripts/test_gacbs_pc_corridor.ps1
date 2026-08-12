param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$Case = ".\dataset_sample\corridor\corridor-swap-2.yaml",
    [string]$OutputDirectory = ".\tmp\gacbs-pc-corridor-regression",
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

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$baselineDiagnostics = Join-Path $OutputDirectory "baseline-diagnostics.yaml"
$combinedDiagnostics = Join-Path $OutputDirectory "combined-diagnostics.yaml"

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "baseline-solution.yaml") `
    --algorithm gacbs `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $baselineDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "Baseline GACBS failed with exit code $LASTEXITCODE"
}

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "combined-solution.yaml") `
    --algorithm gacbs_pc_corridor `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $combinedDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "GACBS-PC-Corridor failed with exit code $LASTEXITCODE"
}

$baselineSuccess = Read-YamlScalar $baselineDiagnostics "final_success"
$combinedSuccess = Read-YamlScalar $combinedDiagnostics "final_success"
$baselineCost = [int](Read-YamlScalar $baselineDiagnostics "final_cost")
$combinedCost = [int](Read-YamlScalar $combinedDiagnostics "final_cost")
$pcEnabled = Read-YamlScalar $combinedDiagnostics "pc_prioritization_enabled"
$corridorEnabled = Read-YamlScalar $combinedDiagnostics `
    "corridor_reasoning_enabled"
$corridorPruning = Read-YamlScalar $combinedDiagnostics `
    "corridor_pruning_enabled"
$pcDecisions = [int](Read-YamlScalar $combinedDiagnostics `
    "pc_selection_decisions")
$corridorAccepted = [int](Read-YamlScalar $combinedDiagnostics `
    "corridor_reasoning_accepted")
$corridorConstraints = [int](Read-YamlScalar $combinedDiagnostics `
    "corridor_constraints_materialized")

if ($baselineSuccess -ne "true" -or $combinedSuccess -ne "true") {
    throw "Baseline and combined modes must both solve the regression case"
}
if ($baselineCost -ne $combinedCost) {
    throw "Cost mismatch: baseline=$baselineCost combined=$combinedCost"
}
if ($pcEnabled -ne "true" -or $corridorEnabled -ne "true" -or
    $corridorPruning -ne "true") {
    throw "Combined mode did not enable all PC and corridor components"
}
if ($pcDecisions -lt 1) {
    throw "Combined mode did not execute PC selection"
}
if ($corridorAccepted -lt 1 -or $corridorConstraints -lt 2) {
    throw "Combined mode did not apply a corridor macro split"
}

Write-Host "GACBS-PC-Corridor regression passed"
Write-Host "cost: $combinedCost"
Write-Host "PC decisions: $pcDecisions"
Write-Host "accepted corridor conflicts: $corridorAccepted"
Write-Host "corridor constraints: $corridorConstraints"
