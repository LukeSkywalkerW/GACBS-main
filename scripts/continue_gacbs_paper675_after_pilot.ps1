param(
    [Parameter(Mandatory = $true)]
    [int]$PilotProcessId,
    [string]$StatusPath =
        "results/gacbs-paper675-five-mode-20260808-60s-seed1/status.json",
    [string]$RunnerScript =
        "scripts/run_gacbs_five_mode_paper675.ps1"
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepositoryPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return [IO.Path]::GetFullPath((Join-Path $repositoryRoot $Path))
}

$statusFullPath = Resolve-RepositoryPath $StatusPath
$runnerFullPath = Resolve-RepositoryPath $RunnerScript

$pilotProcess = Get-Process -Id $PilotProcessId -ErrorAction SilentlyContinue
if ($null -ne $pilotProcess) {
    Write-Output "Waiting for pilot process $PilotProcessId."
    $pilotProcess | Wait-Process
}

if (-not (Test-Path -LiteralPath $statusFullPath -PathType Leaf)) {
    throw "Pilot status file not found: $statusFullPath"
}
$pilotStatus = Get-Content -LiteralPath $statusFullPath -Raw |
    ConvertFrom-Json
if ($pilotStatus.state -ne "complete" -or
    $pilotStatus.phase -ne "pilot-only") {
    throw "Pilot did not pass: state=$($pilotStatus.state), " +
        "phase=$($pilotStatus.phase), message=$($pilotStatus.current_message)"
}

Write-Output "Pilot accepted; starting the full 675-case five-mode run."
& $runnerFullPath -Resume
if (-not $?) {
    throw "Full paper675 runner failed."
}
