param(
    [switch]$Fresh,
    [ValidateSet("gacbs", "gacbs_pc_screen", "gacbs_pc",
        "gacbs_corridor_screen", "gacbs_corridor", "gacbs_pc_corridor",
        "gacbs_pc_corridor_joint", "gacbs_pc_corridor_topk",
        "cbs", "ecbs",
        "cbs_ta", "ecbs_ta", "sipp", "simple_cbs", "cbsh2",
        "cbsh2_sipp", "cbsh2_basic")]
    [string]$Algorithm = "gacbs",
    [double]$Suboptimality = 1.5,
    [UInt64]$MaxTaskAssignments = 1000000000,
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = "Stop"
if ($PSVersionTable.PSVersion.Major -ge 7) {
    $PSNativeCommandUseErrorActionPreference = $true
}

$repo = Split-Path -Parent $MyInvocation.MyCommand.Path
$build = Join-Path $repo "build"
$vcpkgToolchain = "D:\tools\vcpkg\scripts\buildsystems\vcpkg.cmake"
$sampleInput = "dataset_sample\room-64-64-8\10-0.yaml"
$sampleOutput = "output.yaml"

Write-Host "Deploying GACBS and baselines from: $repo"
Write-Host "Sample algorithm: $Algorithm"

if (-not (Test-Path (Join-Path $repo "CMakeLists.txt"))) {
    throw "CMakeLists.txt not found in $repo"
}

if (-not (Test-Path $vcpkgToolchain)) {
    throw "vcpkg toolchain not found: $vcpkgToolchain"
}

if ($Fresh -and (Test-Path $build)) {
    Write-Host "Removing existing build directory..."
    Remove-Item -LiteralPath $build -Recurse -Force
}

$configureArgs = @(
    "-S", $repo,
    "-B", $build,
    "-A", "x64",
    "-DGRID_DIM=8",
    "-DBLOCK_DIM=512",
    "-DCMAKE_SUPPRESS_REGENERATION=ON",
    "-DCMAKE_TOOLCHAIN_FILE=$vcpkgToolchain",
    "-DCUDA_NVCC_FLAGS=--std=c++14;-arch=sm_60;-allow-unsupported-compiler;-diag-suppress=1388;-diag-suppress=1394;-diag-suppress=940;-Xcompiler=/wd4819"
)

Write-Host "Configuring..."
& cmake @configureArgs
if ($LASTEXITCODE -ne 0) {
    throw "CMake configure failed with exit code $LASTEXITCODE"
}

Write-Host "Building Release..."
& cmake --build $build --config Release
if ($LASTEXITCODE -ne 0) {
    throw "CMake build failed with exit code $LASTEXITCODE"
}

$exeCandidates = @(
    (Join-Path $build "Release\main.exe"),
    (Join-Path $build "main.exe")
)
$exe = $exeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $exe) {
    throw "Build completed, but main.exe was not found under $build"
}

Write-Host "Executable: $exe"

$samplePath = Join-Path $repo $sampleInput
if (Test-Path $samplePath) {
    Write-Host "Running sample: $sampleInput"
    Push-Location $repo
    try {
        $runArgs = @(
            "-i", $sampleInput,
            "-o", $sampleOutput,
            "-a", $Algorithm,
            "-w", $Suboptimality,
            "--max-task-assignments", $MaxTaskAssignments
        ) + $ExtraArgs
        & $exe @runArgs
        if ($LASTEXITCODE -ne 0) {
            throw "Sample run failed with exit code $LASTEXITCODE"
        }
    } finally {
        Pop-Location
    }
    Write-Host "Sample output: $(Join-Path $repo $sampleOutput)"
} else {
    Write-Host "Sample input not found, skipping run: $samplePath"
}

Write-Host "GACBS deployment finished."
