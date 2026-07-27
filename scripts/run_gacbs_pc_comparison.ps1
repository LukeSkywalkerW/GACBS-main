param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory = "results/gacbs-pc-comparison-even-seed1-30s",
    [string]$Executable = "build/Release/main.exe",
    [ValidateSet("even", "random")]
    [string]$ScenarioType = "even",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 30,
    [int[]]$AgentCounts = @(8, 12, 16),
    [int]$InstancesPerAgentCount = 2,
    [string[]]$Maps = @(
        "random-32-32-20",
        "maze-32-32-2",
        "room-64-64-16",
        "warehouse-10-20-10-2-1"
    ),
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0 -or $InstancesPerAgentCount -le 0 -or
    $Maps.Count -eq 0 -or $AgentCounts.Count -eq 0) {
    throw "Time limit, instance count, maps, and agent counts must be positive."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$movingAiScript = Join-Path $PSScriptRoot "run_movingai_conflict_screen.ps1"
$modes = @("gacbs", "gacbs_pc_screen", "gacbs_pc")

foreach ($mode in $modes) {
    $modeOutputDirectory = Join-Path $OutputDirectory $mode
    Write-Host "starting mode: $mode"
    & $movingAiScript `
        -DatasetRoot $DatasetRoot `
        -OutputDirectory $modeOutputDirectory `
        -Executable $Executable `
        -Algorithm $mode `
        -ScenarioType $ScenarioType `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions 1 `
        -AgentCounts $AgentCounts `
        -InstancesPerAgentCount $InstancesPerAgentCount `
        -Maps $Maps `
        -Resume:$Resume
    if (-not $?) {
        throw "Comparison batch failed in mode: $mode"
    }
}

Write-Host "GACBS-PC comparison complete: $(Join-Path $repositoryRoot $OutputDirectory)"
