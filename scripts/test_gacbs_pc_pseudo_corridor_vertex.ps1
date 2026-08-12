param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$InputCase =
        ".\dataset_sample\corridor\pseudo-corridor-vertex-2.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-pc-pseudo-corridor-vertex-regression",
    [int]$TopK = 4,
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
    throw "Vertex pseudo-corridor cost mismatch: PC=$pcCost Top-K=$topkCost"
}
if ([int](Read-YamlScalar $topkDiagnostics `
        "corridor_topk_selected_pseudo") -lt 1) {
    throw "No MDD-certified vertex pseudo-corridor was selected"
}
if ([int](Read-YamlScalar $topkDiagnostics `
        "corridor_constraints_materialized") -lt 2) {
    throw "Vertex pseudo-corridor generated no range constraints"
}

Write-Host "GACBS cardinal-vertex pseudo-corridor regression passed"
Write-Host "optimal cost: $topkCost"
