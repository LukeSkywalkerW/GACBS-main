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
$screenDiagnostics = Join-Path $OutputDirectory "screen-diagnostics.yaml"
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
    --output (Join-Path $OutputDirectory "screen-solution.yaml") `
    --algorithm gacbs_corridor_screen `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $screenDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "GACBS-Corridor-Screen process failed with exit code $LASTEXITCODE"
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
$screenSuccess = Read-YamlScalar $screenDiagnostics "final_success"
$corridorSuccess = Read-YamlScalar $corridorDiagnostics "final_success"
$baselineCost = [int](Read-YamlScalar $baselineDiagnostics "final_cost")
$screenCost = [int](Read-YamlScalar $screenDiagnostics "final_cost")
$corridorCost = [int](Read-YamlScalar $corridorDiagnostics "final_cost")
$screenGeometric = [int](Read-YamlScalar $screenDiagnostics `
    "corridor_reasoning_geometric_candidates")
$screenSafe = [int](Read-YamlScalar $screenDiagnostics `
    "corridor_reasoning_safe_interval_candidates")
$screenAccepted = [int](Read-YamlScalar $screenDiagnostics `
    "corridor_reasoning_accepted")
$screenMacroConstraints = [int](Read-YamlScalar $screenDiagnostics `
    "corridor_constraints_materialized")
$accepted = [int](Read-YamlScalar $corridorDiagnostics "corridor_reasoning_accepted")
$macroConstraints = [int](Read-YamlScalar $corridorDiagnostics "corridor_constraints_materialized")
$selfComparison = Read-YamlScalar $corridorDiagnostics "self_comparison_passed"

if ($baselineSuccess -ne "true" -or $screenSuccess -ne "true" -or
    $corridorSuccess -ne "true") {
    throw "All three ablation modes must solve the regression case"
}
if ($baselineCost -ne $screenCost -or $baselineCost -ne $corridorCost) {
    throw ("Cost mismatch: baseline=$baselineCost screen=$screenCost " +
        "corridor=$corridorCost")
}
if ($screenGeometric -lt 1 -or $screenSafe -lt 1 -or
    $screenAccepted -lt 1) {
    throw "Screen mode did not complete the corridor validation funnel"
}
if ($screenMacroConstraints -ne 0) {
    throw "Screen mode must not materialize corridor constraints"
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
Write-Host ("  screen funnel: geometric=$screenGeometric safe=$screenSafe " +
    "accepted=$screenAccepted")
Write-Host "  screen materialized corridor constraints: $screenMacroConstraints"
Write-Host "  accepted corridor conflicts: $accepted"
Write-Host "  materialized corridor constraints: $macroConstraints"
