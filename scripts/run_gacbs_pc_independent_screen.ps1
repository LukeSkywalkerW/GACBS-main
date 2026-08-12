param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory =
        "results/gacbs-pc-independent-screen-60s-seed1",
    [string]$CalibrationSummary =
        "results/gacbs-agent-calibration-60s-seed1/summary.csv",
    [string]$Executable = "build/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$InstancesPerSetting = 5,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
$calibrationPath = Join-Path $repositoryRoot $CalibrationSummary
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

$settings = @(
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "even";
        agents = @(8, 10, 12) }
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "random";
        agents = @(8, 12, 16, 20) }
    [pscustomobject]@{ map = "den312d"; scenario = "even";
        agents = @(8, 12, 16, 20) }
    [pscustomobject]@{ map = "den312d"; scenario = "random";
        agents = @(12, 16, 20, 24) }
    [pscustomobject]@{ map = "random-32-32-20"; scenario = "even";
        agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "random-32-32-20"; scenario = "random";
        agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "room-64-64-16"; scenario = "even";
        agents = @(8, 12, 16, 20, 24) }
    [pscustomobject]@{ map = "room-64-64-16"; scenario = "random";
        agents = @(16, 20, 24, 28, 32) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1";
        scenario = "even"; agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1";
        scenario = "random"; agents = @(20, 24, 28, 32) }
)

$selectedCases = @()
foreach ($setting in $settings) {
    foreach ($agentCount in $setting.agents) {
        for ($instanceId = 1; $instanceId -le $InstancesPerSetting;
            ++$instanceId) {
            $selectedCases += [pscustomobject]@{
                map = $setting.map
                scenario_type = $setting.scenario
                agents = $agentCount
                instance = "$agentCount-$($instanceId.ToString('00')).yaml"
            }
        }
    }
}

$manifestPath = Join-Path $outputPath "selected_cases.csv"
$selectedCases |
    Export-Csv -LiteralPath $manifestPath -NoTypeInformation -Encoding utf8
Write-Host "selected cases: $($selectedCases.Count)"

$mazeTenManifest = Join-Path $outputPath "maze_even_10_baseline_cases.csv"
$selectedCases |
    Where-Object {
        $_.map -eq "maze-32-32-2" -and
        $_.scenario_type -eq "even" -and
        $_.agents -eq 10
    } |
    Export-Csv -LiteralPath $mazeTenManifest -NoTypeInformation -Encoding utf8

$supplementOutput = Join-Path $OutputDirectory "gacbs_supplement"
& $targetedScript `
    -DatasetRoot $DatasetRoot `
    -ManifestPath $mazeTenManifest `
    -OutputDirectory $supplementOutput `
    -Executable $Executable `
    -Algorithm gacbs `
    -Seed $Seed `
    -TimeLimitSeconds $TimeLimitSeconds `
    -Resume:$Resume
if (-not $?) {
    throw "Maze 10-agent GACBS supplement failed."
}

if (-not (Test-Path -LiteralPath $calibrationPath -PathType Leaf)) {
    throw "Calibration summary not found: $calibrationPath"
}
$calibrationRows = @(Import-Csv -LiteralPath $calibrationPath)
$supplementSummary = Join-Path $repositoryRoot (
    Join-Path $supplementOutput "summary.csv"
)
$availableBaseline = @($calibrationRows) +
    @(Import-Csv -LiteralPath $supplementSummary)
$baselineRows = @()
foreach ($case in $selectedCases) {
    $match = @($availableBaseline | Where-Object {
        $_.map -eq $case.map -and
        $_.scenario_type -eq $case.scenario_type -and
        [int]$_.agents -eq [int]$case.agents -and
        $_.instance -eq $case.instance
    })
    if ($match.Count -ne 1) {
        throw ("Expected one baseline row for $($case.map)/" +
            "$($case.scenario_type)/$($case.instance), found $($match.Count).")
    }
    $baselineRows += $match[0]
}
$baselineDirectory = Join-Path $outputPath "gacbs"
New-Item -ItemType Directory -Path $baselineDirectory -Force | Out-Null
$baselineRows |
    Export-Csv -LiteralPath (Join-Path $baselineDirectory "summary.csv") `
        -NoTypeInformation -Encoding utf8
Write-Host "prepared paired GACBS baseline: $($baselineRows.Count) cases"

foreach ($mode in @("gacbs_pc_screen", "gacbs_pc")) {
    $modeOutput = Join-Path $OutputDirectory $mode
    Write-Host "starting mode: $mode"
    & $targetedScript `
        -DatasetRoot $DatasetRoot `
        -ManifestPath $manifestPath `
        -OutputDirectory $modeOutput `
        -Executable $Executable `
        -Algorithm $mode `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Resume:$Resume
    if (-not $?) {
        throw "PC independent screen failed in mode: $mode"
    }
}

Write-Host "GACBS-PC independent screen complete"
Write-Host "results: $outputPath"
