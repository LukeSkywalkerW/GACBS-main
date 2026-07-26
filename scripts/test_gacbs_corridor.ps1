param(
    [string]$Executable = ".\build\Release\main.exe",
    [string]$Case = ".\dataset_sample\corridor\corridor-swap-2.yaml",
    [string]$OutputDirectory = ".\tmp\gacbs-corridor-regression",
    [int]$TimeLimitSeconds = 20,
    [UInt64]$Seed = 1
)

$ErrorActionPreference = "Stop"

function Read-YamlScalar {
    param(
        [string]$Path,
        [string]$Key
    )
    $match = Select-String -LiteralPath $Path -Pattern "^\s*${Key}:\s*(.+)\s*$" |
        Select-Object -First 1
    if ($null -eq $match) {
        throw "Missing key '$Key' in $Path"
    }
    return $match.Matches[0].Groups[1].Value.Trim()
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$baselineDiagnostics = Join-Path $OutputDirectory "baseline-diagnostics.yaml"
$corridorDiagnostics = Join-Path $OutputDirectory "corridor-diagnostics.yaml"

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "baseline-solution.yaml") `
    --algorithm gacbs `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $baselineDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "Baseline GACBS process failed with exit code $LASTEXITCODE"
}

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "corridor-solution.yaml") `
    --algorithm gacbs_corridor `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $corridorDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "GACBS-Corridor process failed with exit code $LASTEXITCODE"
}

$baselineSuccess = Read-YamlScalar $baselineDiagnostics "final_success"
$corridorSuccess = Read-YamlScalar $corridorDiagnostics "final_success"
$baselineCost = [int](Read-YamlScalar $baselineDiagnostics "final_cost")
$corridorCost = [int](Read-YamlScalar $corridorDiagnostics "final_cost")
$accepted = [int](Read-YamlScalar $corridorDiagnostics "corridor_reasoning_accepted")
$macroConstraints = [int](Read-YamlScalar $corridorDiagnostics "corridor_constraints_materialized")
$selfComparison = Read-YamlScalar $corridorDiagnostics "self_comparison_passed"

if ($baselineSuccess -ne "true" -or $corridorSuccess -ne "true") {
    throw "Both algorithms must solve the regression case"
}
if ($baselineCost -ne $corridorCost) {
    throw "Cost mismatch: baseline=$baselineCost corridor=$corridorCost"
}
if ($accepted -lt 1) {
    throw "Expected at least one accepted corridor conflict"
}
if ($macroConstraints -lt 2) {
    throw "Expected at least two materialized corridor constraints"
}
if ($selfComparison -ne "true") {
    throw "Exact high-level state self-comparison failed"
}

Write-Host "GACBS-Corridor regression passed."
Write-Host "  optimal cost: $corridorCost"
Write-Host "  accepted corridor conflicts: $accepted"
Write-Host "  materialized corridor constraints: $macroConstraints"
