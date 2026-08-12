param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory =
        "results/gacbs-corridor-dense-pilot-60s-seed1-10inst",
    [string]$Executable = "build/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 60,
    [int]$FirstInstance = 1,
    [int]$LastInstance = 10,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
New-Item -ItemType Directory -Force -Path $outputPath | Out-Null
if ($FirstInstance -lt 1 -or $LastInstance -lt $FirstInstance) {
    throw "Instance range must satisfy 1 <= FirstInstance <= LastInstance."
}

$settings = @(
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "even";
        agents = @(8, 10, 12) }
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "random";
        agents = @(8, 12, 16, 20) }
    [pscustomobject]@{ map = "random-32-32-20"; scenario = "even";
        agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "random-32-32-20"; scenario = "random";
        agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1"; scenario = "even";
        agents = @(20, 24, 28, 32) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1"; scenario = "random";
        agents = @(20, 24, 28, 32) }
)

$cases = @()
foreach ($setting in $settings) {
    foreach ($agentCount in $setting.agents) {
        for ($instanceId = $FirstInstance; $instanceId -le $LastInstance;
             ++$instanceId) {
            $cases += [pscustomobject]@{
                map = $setting.map
                scenario_type = $setting.scenario
                agents = $agentCount
                instance = "$agentCount-$($instanceId.ToString('00')).yaml"
            }
        }
    }
}
 $expectedCaseCount = 23 * ($LastInstance - $FirstInstance + 1)
if ($cases.Count -ne $expectedCaseCount) {
    throw "Expected $expectedCaseCount pilot cases, found $($cases.Count)."
}

$manifestPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $manifestPath -NoTypeInformation -Encoding utf8
Write-Host "selected dense pilot cases: $($cases.Count)"

foreach ($algorithm in @(
    "gacbs",
    "gacbs_corridor_screen",
    "gacbs_corridor",
    "gacbs_pc"
)) {
    Write-Host "dense pilot mode: $algorithm"
    & $targetedScript `
        -DatasetRoot $DatasetRoot `
        -ManifestPath $manifestPath `
        -OutputDirectory (Join-Path $OutputDirectory $algorithm) `
        -Executable $Executable `
        -Algorithm $algorithm `
        -Seed $Seed `
        -TimeLimitSeconds $TimeLimitSeconds `
        -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) {
        throw "Dense corridor pilot failed for: $algorithm"
    }
}

Write-Host "GACBS dense corridor pilot complete"
