param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$Case = ".\dataset_sample\corridor\corridor-swap-2.yaml",
    [string]$NonCorridorCase =
        ".\dataset_sample\conflict_candidate_pool\four-way-crossing-4.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-pc-corridor-joint-regression",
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
$sequentialDiagnostics =
    Join-Path $OutputDirectory "sequential-diagnostics.yaml"
$jointDiagnostics = Join-Path $OutputDirectory "joint-diagnostics.yaml"

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "sequential-solution.yaml") `
    --algorithm gacbs_pc_corridor `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $sequentialDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "Sequential PC-Corridor failed with exit code $LASTEXITCODE"
}

& $Executable --input $Case `
    --output (Join-Path $OutputDirectory "joint-solution.yaml") `
    --algorithm gacbs_pc_corridor_joint `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $jointDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "Joint PC-Corridor failed with exit code $LASTEXITCODE"
}

$sequentialSuccess = Read-YamlScalar $sequentialDiagnostics "final_success"
$jointSuccess = Read-YamlScalar $jointDiagnostics "final_success"
$sequentialCost =
    [int](Read-YamlScalar $sequentialDiagnostics "final_cost")
$jointCost = [int](Read-YamlScalar $jointDiagnostics "final_cost")
$jointEnabled =
    Read-YamlScalar $jointDiagnostics "joint_selection_enabled"
$jointNodes =
    [int](Read-YamlScalar $jointDiagnostics "joint_nodes_evaluated")
$jointGeometry =
    [int](Read-YamlScalar $jointDiagnostics "joint_geometric_candidates")
$jointDecisions =
    [int](Read-YamlScalar $jointDiagnostics "joint_selection_decisions")
$jointApplied =
    [int](Read-YamlScalar $jointDiagnostics "joint_selection_applied")
$selectedGeometry = [int](Read-YamlScalar $jointDiagnostics `
    "joint_selected_geometric_candidates")
$geometryValidations = [int](Read-YamlScalar $jointDiagnostics `
    "joint_selected_geometry_validations")
$safeJointCandidates = [int](Read-YamlScalar $jointDiagnostics `
    "joint_selected_safe_interval_candidates")
$acceptedJointCandidates = [int](Read-YamlScalar $jointDiagnostics `
    "joint_selected_corridor_accepted")
$corridorAccepted =
    [int](Read-YamlScalar $jointDiagnostics "corridor_reasoning_accepted")
$corridorConstraints = [int](Read-YamlScalar $jointDiagnostics `
    "corridor_constraints_materialized")

if ($sequentialSuccess -ne "true" -or $jointSuccess -ne "true") {
    throw "Sequential and joint modes must both solve the regression case"
}
if ($sequentialCost -ne $jointCost) {
    throw "Cost mismatch: sequential=$sequentialCost joint=$jointCost"
}
if ($jointEnabled -ne "true" -or $jointNodes -lt 1) {
    throw "Candidate-pool joint selection was not enabled"
}
if ($jointGeometry -lt 1 -or $selectedGeometry -lt 1) {
    throw "Joint mode did not annotate and select a corridor candidate"
}
if ($geometryValidations -lt 1 -or $safeJointCandidates -lt 1 -or
    $acceptedJointCandidates -lt 1) {
    throw "Joint mode did not complete the corridor validation funnel"
}
if ($jointDecisions -lt 1 -or $jointApplied -lt 1) {
    throw "Joint mode did not apply a candidate-pool decision"
}
if ($corridorAccepted -lt 1 -or $corridorConstraints -lt 2) {
    throw "Joint mode did not apply a validated corridor macro split"
}

$pcFallbackDiagnostics =
    Join-Path $OutputDirectory "pc-fallback-diagnostics.yaml"
$jointFallbackDiagnostics =
    Join-Path $OutputDirectory "joint-fallback-diagnostics.yaml"
& $Executable --input $NonCorridorCase `
    --output (Join-Path $OutputDirectory "pc-fallback-solution.yaml") `
    --algorithm gacbs_pc `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $pcFallbackDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "PC fallback baseline failed with exit code $LASTEXITCODE"
}
& $Executable --input $NonCorridorCase `
    --output (Join-Path $OutputDirectory "joint-fallback-solution.yaml") `
    --algorithm gacbs_pc_corridor_joint `
    --gacbs-seed $Seed `
    --gacbs-time-limit $TimeLimitSeconds `
    --gacbs-diagnostics $jointFallbackDiagnostics
if ($LASTEXITCODE -ne 0) {
    throw "Joint fallback case failed with exit code $LASTEXITCODE"
}
$pcFallbackSuccess =
    Read-YamlScalar $pcFallbackDiagnostics "final_success"
$jointFallbackSuccess =
    Read-YamlScalar $jointFallbackDiagnostics "final_success"
$pcFallbackCost =
    [int](Read-YamlScalar $pcFallbackDiagnostics "final_cost")
$jointFallbackCost =
    [int](Read-YamlScalar $jointFallbackDiagnostics "final_cost")
$fallbackGeometry = [int](Read-YamlScalar $jointFallbackDiagnostics `
    "joint_geometric_candidates")
$fallbackCorridorAccepted = [int](Read-YamlScalar `
    $jointFallbackDiagnostics "corridor_reasoning_accepted")
$fallbackJointApplied = [int](Read-YamlScalar $jointFallbackDiagnostics `
    "joint_selection_applied")
if ($pcFallbackSuccess -ne "true" -or $jointFallbackSuccess -ne "true") {
    throw "PC and joint fallback modes must solve the non-corridor case"
}
if ($pcFallbackCost -ne $jointFallbackCost) {
    throw ("Fallback cost mismatch: PC=$pcFallbackCost " +
        "joint=$jointFallbackCost")
}
if ($fallbackGeometry -ne 0 -or $fallbackCorridorAccepted -ne 0) {
    throw "Non-corridor case unexpectedly accepted corridor reasoning"
}
if ($fallbackJointApplied -lt 1) {
    throw "Joint mode did not apply standard-conflict fallback decisions"
}

Write-Host "GACBS-PC-Corridor-Joint regression passed"
Write-Host "cost: $jointCost"
Write-Host "joint nodes: $jointNodes"
Write-Host "geometric candidates: $jointGeometry"
Write-Host "joint decisions applied: $jointApplied"
Write-Host "selected geometric candidates: $selectedGeometry"
Write-Host "accepted corridor conflicts: $corridorAccepted"
Write-Host "non-corridor fallback cost: $jointFallbackCost"
Write-Host "non-corridor fallback decisions: $fallbackJointApplied"
