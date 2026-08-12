param(
    [string]$OutputDirectory =
        "results/gpu-corridor-topk-validation-20260808",
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [string]$EnrichedSourceSummary =
        "results/gacbs-pc-corridor-topk-dense200-k8-60s-seed1/summary.csv",
    [double]$DenseTimeLimitSeconds = 30,
    [double]$EnrichedTimeLimitSeconds = 60,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"
$outputPath = Join-Path $repositoryRoot $OutputDirectory
$datasetPath = Join-Path $repositoryRoot $DatasetRoot
$executablePath = Join-Path $repositoryRoot $Executable
$sourcePath = Join-Path $repositoryRoot $EnrichedSourceSummary
New-Item -ItemType Directory -Force -Path $outputPath | Out-Null

# User-approved exclusion: this case records inconsistent costs between
# different K settings and is treated as a case-data issue. Preserve its raw
# outputs, but exclude it from the cost-agreement gate and final inference.
$excludedCases = @(
    [pscustomobject]@{
        cohort = "enriched28"
        map = "room-64-64-16"
        scenario_type = "random"
        instance = "20-12.yaml"
        seed = 3
        reason = "User-approved case exclusion: inconsistent cost across K."
    }
)

function Write-ExperimentStatus {
    param(
        [string]$State,
        [string]$Phase,
        [string]$Message,
        [int]$CompletedRuns = 0,
        [int]$PlannedRuns = 1136
    )
    [pscustomobject]@{
        state = $State
        phase = $Phase
        message = $Message
        completed_runs = $CompletedRuns
        planned_runs = $PlannedRuns
        progress_fraction = if ($PlannedRuns -gt 0) {
            [Math]::Round($CompletedRuns / $PlannedRuns, 6)
        } else { 0 }
        updated_at = (Get-Date).ToString("o")
        process_id = $PID
    } | ConvertTo-Json | Set-Content -LiteralPath `
        (Join-Path $outputPath "status.json") -Encoding utf8
}

function Add-ModeRows {
    param(
        [System.Collections.ArrayList]$Destination,
        [string]$SummaryPath,
        [string]$Mode,
        [int]$TopK
    )
    foreach ($row in (Import-Csv -LiteralPath $SummaryPath)) {
        $row | Add-Member -NotePropertyName experiment_mode `
            -NotePropertyValue $Mode
        $row | Add-Member -NotePropertyName requested_top_k `
            -NotePropertyValue $TopK
        [void]$Destination.Add($row)
    }
}

function Assert-PairedCostAgreement {
    param([object[]]$Rows, [string]$Cohort)
    $mismatches = @()
    foreach ($group in ($Rows | Group-Object map, scenario_type, instance, seed)) {
        $sample = $group.Group | Select-Object -First 1
        $excluded = @($excludedCases | Where-Object {
            $_.cohort -eq $Cohort -and
            $_.map -eq $sample.map -and
            $_.scenario_type -eq $sample.scenario_type -and
            $_.instance -eq $sample.instance -and
            [string]$_.seed -eq [string]$sample.seed
        }).Count -gt 0
        if ($excluded) { continue }
        $successful = @($group.Group | Where-Object {
            $_.final_success -eq "true" -and
            -not [string]::IsNullOrWhiteSpace($_.final_cost)
        })
        $costs = @($successful | Select-Object -ExpandProperty final_cost -Unique)
        if ($costs.Count -gt 1) {
            $mismatches += [pscustomobject]@{
                cohort = $Cohort
                pair = $group.Name
                costs = ($costs -join ";")
                modes = (($successful | ForEach-Object {
                    "$($_.experiment_mode)=$($_.final_cost)"
                }) -join ";")
            }
        }
    }
    if ($mismatches.Count -gt 0) {
        $mismatchPath = Join-Path $outputPath "$Cohort-cost-mismatches.csv"
        $mismatches | Export-Csv -LiteralPath $mismatchPath `
            -NoTypeInformation -Encoding utf8
        throw "$Cohort contains $($mismatches.Count) paired cost mismatches."
    }
}

function Invoke-TargetedMode {
    param(
        [string]$Manifest,
        [string]$RelativeOutput,
        [string]$Algorithm,
        [int]$TopK,
        [UInt64]$Seed,
        [double]$TimeLimit
    )
    & $targetedScript -DatasetRoot $DatasetRoot -ManifestPath $Manifest `
        -OutputDirectory $RelativeOutput -Executable $Executable `
        -Algorithm $Algorithm -CorridorTopK ([Math]::Max(1, $TopK)) `
        -Seed $Seed -TimeLimitSeconds $TimeLimit -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) { throw "Targeted mode failed: $RelativeOutput" }
}

$completedRuns = 0
try {
    if (-not (Test-Path -LiteralPath $datasetPath -PathType Container)) {
        throw "Dataset root not found: $datasetPath"
    }
    if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
        throw "Executable not found: $executablePath"
    }
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Enriched source summary not found: $sourcePath"
    }

    Write-ExperimentStatus "running" "initialization" `
        "Freezing manifests and recording metadata."

    $excludedCases | Export-Csv -LiteralPath `
        (Join-Path $outputPath "excluded-cases.csv") `
        -NoTypeInformation -Encoding utf8

    $metadata = [pscustomobject]@{
        started_at = (Get-Date).ToString("o")
        executable = $executablePath
        executable_sha256 = (Get-FileHash -LiteralPath $executablePath `
            -Algorithm SHA256).Hash
        enriched_source_summary = $sourcePath
        enriched_source_sha256 = (Get-FileHash -LiteralPath $sourcePath `
            -Algorithm SHA256).Hash
        dense_time_limit_seconds = $DenseTimeLimitSeconds
        enriched_time_limit_seconds = $EnrichedTimeLimitSeconds
        dense_seeds = @(1, 2)
        enriched_seeds = @(1, 2, 3)
        independent_unit = "MAPF instance"
    }
    $metadata | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath `
        (Join-Path $outputPath "run-metadata.json") -Encoding utf8

    $denseSettings = @(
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
    $denseCases = @()
    foreach ($setting in $denseSettings) {
        foreach ($agentCount in $setting.agents) {
            foreach ($instanceId in 11..20) {
                $denseCases += [pscustomobject]@{
                    map = $setting.map
                    scenario_type = $setting.scenario
                    agents = $agentCount
                    instance = "$agentCount-$($instanceId.ToString('00')).yaml"
                }
            }
        }
    }
    if ($denseCases.Count -ne 200) {
        throw "Expected 200 dense cases, found $($denseCases.Count)."
    }
    $denseManifest = Join-Path $outputPath "manifest-dense200.csv"
    $denseCases | Export-Csv -LiteralPath $denseManifest `
        -NoTypeInformation -Encoding utf8

    $enrichedCases = @(
        Import-Csv -LiteralPath $sourcePath |
            Where-Object {
                [double]$_.corridor_topk_selected_rank_max -gt 1
            } |
            Sort-Object map, scenario_type, agents, instance |
            Select-Object map, scenario_type, instance, agents
    )
    if ($enrichedCases.Count -ne 28) {
        throw "Expected 28 enriched cases, found $($enrichedCases.Count)."
    }
    $enrichedManifest = Join-Path $outputPath "manifest-enriched28.csv"
    $enrichedCases | Export-Csv -LiteralPath $enrichedManifest `
        -NoTypeInformation -Encoding utf8

    # Warm up CUDA context and both control paths. These runs are not measured.
    $warmupPath = Join-Path $outputPath "warmup"
    New-Item -ItemType Directory -Force -Path $warmupPath | Out-Null
    foreach ($warmup in @(
        [pscustomobject]@{ mode = "pc"; algorithm = "gacbs_pc"; top_k = 1 },
        [pscustomobject]@{ mode = "topk8";
            algorithm = "gacbs_pc_corridor_topk"; top_k = 8 }
    )) {
        & $executablePath --input (Join-Path $repositoryRoot `
            "dataset_sample/corridor/corridor-swap-2.yaml") `
            --output (Join-Path $warmupPath "$($warmup.mode)-solution.yaml") `
            --algorithm $warmup.algorithm --gacbs-corridor-top-k $warmup.top_k `
            --gacbs-seed 1 --gacbs-time-limit 30 `
            --gacbs-diagnostics (Join-Path $warmupPath `
                "$($warmup.mode)-diagnostics.yaml") `
            1> (Join-Path $warmupPath "$($warmup.mode)-stdout.log") `
            2> (Join-Path $warmupPath "$($warmup.mode)-stderr.log")
        if ($LASTEXITCODE -ne 0) { throw "Warm-up failed: $($warmup.mode)" }
    }

    $denseRows = [System.Collections.ArrayList]::new()
    $denseOrders = @(
        [pscustomobject]@{ seed = 1; modes = @(
            [pscustomobject]@{ name = "gacbs_pc"; algorithm = "gacbs_pc";
                top_k = 0 },
            [pscustomobject]@{ name = "topk_8";
                algorithm = "gacbs_pc_corridor_topk"; top_k = 8 }) },
        [pscustomobject]@{ seed = 2; modes = @(
            [pscustomobject]@{ name = "topk_8";
                algorithm = "gacbs_pc_corridor_topk"; top_k = 8 },
            [pscustomobject]@{ name = "gacbs_pc"; algorithm = "gacbs_pc";
                top_k = 0 }) }
    )
    foreach ($order in $denseOrders) {
        foreach ($mode in $order.modes) {
            Write-ExperimentStatus "running" "dense200" `
                "Running seed $($order.seed), mode $($mode.name)." `
                $completedRuns
            $relative = Join-Path $OutputDirectory `
                (Join-Path "dense200" (Join-Path $mode.name `
                    "seed-$($order.seed)"))
            Invoke-TargetedMode -Manifest $denseManifest `
                -RelativeOutput $relative -Algorithm $mode.algorithm `
                -TopK $mode.top_k -Seed $order.seed `
                -TimeLimit $DenseTimeLimitSeconds
            $summary = Join-Path $repositoryRoot `
                (Join-Path $relative "summary.csv")
            Add-ModeRows $denseRows $summary $mode.name $mode.top_k
            $completedRuns += 200
            $denseRows | Export-Csv -LiteralPath `
                (Join-Path $outputPath "dense200-summary.csv") `
                -NoTypeInformation -Encoding utf8
            Assert-PairedCostAgreement @($denseRows) "dense200"
        }
    }

    $enrichedRows = [System.Collections.ArrayList]::new()
    $baseModes = @(
        [pscustomobject]@{ name = "gacbs_pc"; algorithm = "gacbs_pc";
            top_k = 0 },
        [pscustomobject]@{ name = "topk_1";
            algorithm = "gacbs_pc_corridor_topk"; top_k = 1 },
        [pscustomobject]@{ name = "topk_4";
            algorithm = "gacbs_pc_corridor_topk"; top_k = 4 },
        [pscustomobject]@{ name = "topk_8";
            algorithm = "gacbs_pc_corridor_topk"; top_k = 8 }
    )
    $orders = @(
        @(0, 1, 2, 3),
        @(2, 3, 0, 1),
        @(3, 1, 2, 0)
    )
    foreach ($seedIndex in 0..2) {
        $seed = [UInt64]($seedIndex + 1)
        foreach ($modeIndex in $orders[$seedIndex]) {
            $mode = $baseModes[$modeIndex]
            Write-ExperimentStatus "running" "enriched28" `
                "Running seed $seed, mode $($mode.name)." $completedRuns
            $relative = Join-Path $OutputDirectory `
                (Join-Path "enriched28" (Join-Path $mode.name `
                    "seed-$seed"))
            Invoke-TargetedMode -Manifest $enrichedManifest `
                -RelativeOutput $relative -Algorithm $mode.algorithm `
                -TopK $mode.top_k -Seed $seed `
                -TimeLimit $EnrichedTimeLimitSeconds
            $summary = Join-Path $repositoryRoot `
                (Join-Path $relative "summary.csv")
            Add-ModeRows $enrichedRows $summary $mode.name $mode.top_k
            $completedRuns += 28
            $enrichedRows | Export-Csv -LiteralPath `
                (Join-Path $outputPath "enriched28-summary.csv") `
                -NoTypeInformation -Encoding utf8
            Assert-PairedCostAgreement @($enrichedRows) "enriched28"
        }
    }

    Write-ExperimentStatus "complete" "complete" `
        "All paired batches completed with no detected cost mismatch." `
        $completedRuns
    Write-Host "GPU corridor Top-K validation experiment complete"
} catch {
    Write-ExperimentStatus "failed" "failed" $_.Exception.Message `
        $completedRuns
    throw
}
