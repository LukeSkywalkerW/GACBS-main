param(
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$OutputDirectory =
        "results/gacbs-pc-corridor-topk-dense200-k8-30s-seed1",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [UInt64]$Seed = 1,
    [double]$TimeLimitSeconds = 30,
    [int]$FirstInstance = 11,
    [int]$LastInstance = 20,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript =
    Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
$datasetPath = Join-Path $repositoryRoot $DatasetRoot
New-Item -ItemType Directory -Force -Path $outputPath | Out-Null

if ($FirstInstance -lt 1 -or $LastInstance -lt $FirstInstance) {
    throw "Instance range must satisfy 1 <= FirstInstance <= LastInstance."
}

# Twenty map/scenario/agent groups x ten previously unused instance IDs.
# These maps have repeated degree-2 passages or warehouse aisles and are
# deliberately denser than the general cross-map calibration set.
$settings = @(
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "even";
        agents = @(8, 12, 16) }
    [pscustomobject]@{ map = "maze-32-32-2"; scenario = "random";
        agents = @(8, 12, 16) }
    [pscustomobject]@{ map = "room-64-64-16"; scenario = "even";
        agents = @(8, 12, 16, 20) }
    [pscustomobject]@{ map = "room-64-64-16"; scenario = "random";
        agents = @(8, 12, 16, 20) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1";
        scenario = "even"; agents = @(16, 24, 32) }
    [pscustomobject]@{ map = "warehouse-10-20-10-2-1";
        scenario = "random"; agents = @(16, 24, 32) }
)

$cases = @()
foreach ($setting in $settings) {
    foreach ($agentCount in $setting.agents) {
        for ($instanceId = $FirstInstance;
             $instanceId -le $LastInstance; ++$instanceId) {
            $instance = "$agentCount-$($instanceId.ToString('00')).yaml"
            $casePath = Join-Path $datasetPath `
                (Join-Path $setting.map `
                    (Join-Path $setting.scenario $instance))
            if (-not (Test-Path -LiteralPath $casePath -PathType Leaf)) {
                throw "Dense Top-K case not found: $casePath"
            }
            $cases += [pscustomobject]@{
                map = $setting.map
                scenario_type = $setting.scenario
                agents = $agentCount
                instance = $instance
            }
        }
    }
}

if ($cases.Count -ne 200) {
    throw "Expected exactly 200 dense cases, found $($cases.Count)."
}

$manifestPath = Join-Path $outputPath "selected_cases.csv"
$cases | Export-Csv -LiteralPath $manifestPath `
    -NoTypeInformation -Encoding utf8
Write-Host "selected dense Top-K cases: $($cases.Count)"
Write-Host "instance range: $FirstInstance-$LastInstance"
Write-Host "Top-K: 8; per-case limit: $TimeLimitSeconds seconds"

& $targetedScript `
    -DatasetRoot $DatasetRoot `
    -ManifestPath $manifestPath `
    -OutputDirectory $OutputDirectory `
    -Executable $Executable `
    -Algorithm "gacbs_pc_corridor_topk" `
    -CorridorTopK 8 `
    -Seed $Seed `
    -TimeLimitSeconds $TimeLimitSeconds `
    -Repetitions 1 `
    -Resume:$Resume
if (-not $?) {
    throw "GACBS-PC-Corridor Top-K dense-200 screen failed."
}

Write-Host "GACBS-PC-Corridor Top-K dense-200 screen complete"
