param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory = "results/gacbs-agent-calibration-60s-seed1",
    [string]$Executable = "build/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int[]]$AgentCounts = @(4, 8, 12, 16, 20, 24, 28, 32),
    [int]$InstancesPerAgentCount = 5,
    [string[]]$Maps = @(
        "maze-32-32-2",
        "random-32-32-20",
        "room-64-64-16",
        "warehouse-10-20-10-2-1",
        "den312d"
    ),
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$screenScript = Join-Path $PSScriptRoot "run_movingai_conflict_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

$allRows = @()
foreach ($scenarioType in @("even", "random")) {
    $scenarioOutput = Join-Path $OutputDirectory $scenarioType
    Write-Host "scenario: $scenarioType"
    & $screenScript `
        -DatasetRoot $DatasetRoot `
        -OutputDirectory $scenarioOutput `
        -Executable $Executable `
        -Algorithm gacbs `
        -ScenarioType $scenarioType `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -AgentCounts $AgentCounts `
        -InstancesPerAgentCount $InstancesPerAgentCount `
        -Maps $Maps `
        -Resume:$Resume
    if (-not $?) {
        throw "GACBS calibration failed for scenario type $scenarioType"
    }

    $scenarioSummary = Join-Path $repositoryRoot (
        Join-Path $scenarioOutput "summary.csv"
    )
    $allRows += @(Import-Csv -LiteralPath $scenarioSummary)
    $allRows |
        Export-Csv -LiteralPath (Join-Path $outputPath "summary.csv") `
            -NoTypeInformation -Encoding utf8
    Write-Host "scenario complete: $scenarioType; aggregate cases: $($allRows.Count)"
}

Write-Host "GACBS agent calibration complete"
Write-Host "wrote aggregate summary: $(Join-Path $outputPath 'summary.csv')"
