param(
    [string]$Executable = ".\build_pc_corridor\Release\main.exe",
    [string]$InputCase =
        ".\dataset_sample\corridor\corridor-start-inside-2.yaml",
    [string]$OutputDirectory =
        ".\tmp\gacbs-pc-corridor-start-inside-regression",
    [int]$TopK = 4,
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
    param([string]$Algorithm, [string]$Stem)
    $diagnostics = Join-Path $OutputDirectory "$Stem-diagnostics.yaml"
    $stdout = Join-Path $OutputDirectory "$Stem-stdout.log"
    $stderr = Join-Path $OutputDirectory "$Stem-stderr.log"
    & $Executable --input $InputCase `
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

$pcDiagnostics = Invoke-GACBS -Algorithm "gacbs_pc" -Stem "pc"
$topkDiagnostics = Invoke-GACBS `
    -Algorithm "gacbs_pc_corridor_topk" -Stem "topk"

if ((Read-YamlScalar $pcDiagnostics "final_success") -ne "true" -or
    (Read-YamlScalar $topkDiagnostics "final_success") -ne "true") {
    throw "PC and Top-K must both solve the start-inside case"
}

$pcCost = [int](Read-YamlScalar $pcDiagnostics "final_cost")
$topkCost = [int](Read-YamlScalar $topkDiagnostics "final_cost")
if ($pcCost -ne $topkCost) {
    throw "Start-inside cost mismatch: PC=$pcCost Top-K=$topkCost"
}
if ([int](Read-YamlScalar $topkDiagnostics `
        "corridor_topk_selected_start_inside") -lt 1) {
    throw "Top-K did not select a start-inside corridor candidate"
}
if ([int](Read-YamlScalar $topkDiagnostics `
        "corridor_topk_nodes_with_acceptance") -lt 1) {
    throw "Top-K accepted no start-inside corridor candidate"
}
if ([int](Read-YamlScalar $topkDiagnostics `
        "corridor_constraints_materialized") -lt 2) {
    throw "Start-inside candidate did not materialize corridor constraints"
}

Write-Host "GACBS start-inside corridor regression passed"
Write-Host "optimal cost: $topkCost"
Write-Host "selected start-inside candidates: $(Read-YamlScalar `
    $topkDiagnostics 'corridor_topk_selected_start_inside')"
