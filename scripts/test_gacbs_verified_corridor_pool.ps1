param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$CorridorCase =
        ".\dataset_sample\corridor\corridor-swap-2.yaml",
    [string]$NonCorridorCase =
        ".\dataset_sample\corridor\non-corridor-perpendicular-2.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-verified-corridor-pool-regression",
    [int]$TimeLimitSeconds = 30,
    [int]$TopK = 4,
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

function Invoke-Mode {
    param(
        [string]$InputPath,
        [string]$Algorithm,
        [string]$Stem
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
        throw "$Algorithm failed with exit code $LASTEXITCODE`: $errorText"
    }
    return $diagnostics
}

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$pc = Invoke-Mode $CorridorCase "gacbs_pc" "corridor-pc"
$corridor = Invoke-Mode $CorridorCase `
    "gacbs_corridor_verified" "corridor-verified"
$combined = Invoke-Mode $CorridorCase `
    "gacbs_pc_corridor_verified" "pc-corridor-verified"

$pcCost = [int](Read-YamlScalar $pc "final_cost")
$corridorCost = [int](Read-YamlScalar $corridor "final_cost")
$combinedCost = [int](Read-YamlScalar $combined "final_cost")
if ($pcCost -ne $corridorCost -or $pcCost -ne $combinedCost) {
    throw ("Corridor cost mismatch: PC=$pcCost " +
        "CorridorVerified=$corridorCost Combined=$combinedCost")
}
if ((Read-YamlScalar $corridor "pc_prioritization_enabled") -ne "false") {
    throw "Independent verified corridor pool unexpectedly enabled PC"
}
if ([int](Read-YamlScalar $corridor `
        "same_cost_probe_tasks_executed") -ne 0) {
    throw "Independent verified corridor pool executed PC probe tasks"
}
if ([int](Read-YamlScalar $corridor `
        "corridor_topk_nodes_with_acceptance") -lt 1 -or
    [int](Read-YamlScalar $corridor `
        "corridor_constraints_materialized") -lt 2) {
    throw "Independent verified corridor pool applied no macro split"
}
if ((Read-YamlScalar $combined "pc_prioritization_enabled") -ne "true") {
    throw "Integrated verified pool did not enable PC"
}
if ([int](Read-YamlScalar $combined `
        "same_cost_probe_tasks_executed") -lt 1) {
    throw "Integrated verified pool executed no PC probe tasks"
}
if ([int](Read-YamlScalar $combined `
        "corridor_topk_nodes_with_acceptance") -lt 1 -or
    [int](Read-YamlScalar $combined `
        "corridor_constraints_materialized") -lt 2) {
    throw "Integrated verified pool applied no macro split"
}

$pcFallback = Invoke-Mode $NonCorridorCase "gacbs_pc" "fallback-pc"
$corridorFallback = Invoke-Mode $NonCorridorCase `
    "gacbs_corridor_verified" "fallback-corridor-verified"
$combinedFallback = Invoke-Mode $NonCorridorCase `
    "gacbs_pc_corridor_verified" "fallback-pc-corridor-verified"

$pcFallbackCost = [int](Read-YamlScalar $pcFallback "final_cost")
$corridorFallbackCost =
    [int](Read-YamlScalar $corridorFallback "final_cost")
$combinedFallbackCost =
    [int](Read-YamlScalar $combinedFallback "final_cost")
if ($pcFallbackCost -ne $corridorFallbackCost -or
    $pcFallbackCost -ne $combinedFallbackCost) {
    throw ("Fallback cost mismatch: PC=$pcFallbackCost " +
        "CorridorVerified=$corridorFallbackCost " +
        "Combined=$combinedFallbackCost")
}
if ([int](Read-YamlScalar $corridorFallback `
        "corridor_reasoning_accepted") -ne 0 -or
    [int](Read-YamlScalar $combinedFallback `
        "corridor_reasoning_accepted") -ne 0) {
    throw "Non-corridor fallback unexpectedly accepted a corridor"
}

Write-Host "GACBS verified corridor-pool regression passed"
Write-Host "corridor cost: $corridorCost"
Write-Host "fallback cost: $corridorFallbackCost"
Write-Host "validated K: $TopK"
