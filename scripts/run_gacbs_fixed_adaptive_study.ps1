param(
    [string]$OutputDirectory =
        "results/gacbs-fixed-adaptive-study-20260808",
    [string]$DatasetRoot = "dataset_sample/movingai/cases",
    [string]$DenseManifest =
        "results/gpu-corridor-topk-validation-20260808/manifest-dense200.csv",
    [string]$ExistingDenseSummary =
        "results/gpu-corridor-topk-validation-20260808/dense200-summary.csv",
    [string]$Executable = "build_pc_corridor/Release/main.exe",
    [double]$TimeLimitSeconds = 30,
    [switch]$Resume
)

$ErrorActionPreference = "Stop"

if ($TimeLimitSeconds -le 0) {
    throw "TimeLimitSeconds must be greater than zero."
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$targetedScript = Join-Path $PSScriptRoot "run_gacbs_targeted_screen.ps1"

function Resolve-RepositoryPath {
    param([string]$Path)
    if ([IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path $repositoryRoot $Path
}

$outputPath = Resolve-RepositoryPath $OutputDirectory
$datasetPath = Resolve-RepositoryPath $DatasetRoot
$denseManifestPath = Resolve-RepositoryPath $DenseManifest
$existingDenseSummaryPath = Resolve-RepositoryPath $ExistingDenseSummary
$executablePath = Resolve-RepositoryPath $Executable
$plannedPilotRuns = 200
$plannedDenseRuns = 1200
$plannedRuns = $plannedPilotRuns + $plannedDenseRuns
$costMismatchRegistryPath = Join-Path $outputPath `
    "excluded-cost-mismatch-cases.csv"

New-Item -ItemType Directory -Force -Path $outputPath | Out-Null

function Write-ExperimentStatus {
    param(
        [string]$State,
        [string]$Phase,
        [string]$Message,
        [int]$CompletedRuns
    )
    $pilotDiagnostics = @(
        Get-ChildItem -LiteralPath (Join-Path $outputPath "pilot200") `
            -Filter "*-diagnostics.yaml" -File -Recurse `
            -ErrorAction SilentlyContinue
    ).Count
    $denseDiagnostics = @(
        Get-ChildItem -LiteralPath (Join-Path $outputPath "dense1200") `
            -Filter "*-diagnostics.yaml" -File -Recurse `
            -ErrorAction SilentlyContinue
    ).Count
    [pscustomobject]@{
        state = $State
        phase = $Phase
        message = $Message
        completed_runs = $CompletedRuns
        diagnostics_completed_estimate = $pilotDiagnostics + $denseDiagnostics
        pilot_completed_estimate = $pilotDiagnostics
        pilot_planned_runs = $plannedPilotRuns
        dense_completed_estimate = $denseDiagnostics
        dense_planned_runs = $plannedDenseRuns
        planned_runs = $plannedRuns
        progress_fraction = [Math]::Round($CompletedRuns / $plannedRuns, 6)
        updated_at = (Get-Date).ToString("o")
        process_id = $PID
    } | ConvertTo-Json | Set-Content -LiteralPath `
        (Join-Path $outputPath "status.json") -Encoding utf8
}

function Get-DiagnosticValue {
    param([string]$Path, [string]$Key)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "" }
    $match = Select-String -LiteralPath $Path `
        -Pattern ("^\s*" + [regex]::Escape($Key) + ":\s*(.*?)\s*$") |
        Select-Object -First 1
    if ($null -eq $match) { return "" }
    return $match.Matches[0].Groups[1].Value.Trim('"', "'")
}

function Invoke-Preflight {
    $preflightPath = Join-Path $outputPath "preflight"
    New-Item -ItemType Directory -Force -Path $preflightPath | Out-Null
    $inputPath = Join-Path $repositoryRoot `
        "dataset_sample/corridor/adaptive-topk-four-pairs-8.yaml"
    $specifications = @(
        [pscustomobject]@{ name = "gacbs"; algorithm = "gacbs";
            policy = "none"; top_k = 1 },
        [pscustomobject]@{ name = "fixed-k8";
            algorithm = "gacbs_pc_corridor_topk";
            policy = "fixed"; top_k = 8 },
        [pscustomobject]@{ name = "adaptive-k8";
            algorithm = "gacbs_pc_corridor_topk";
            policy = "adaptive"; top_k = 8 }
    )
    foreach ($specification in $specifications) {
        $diagnosticsPath = Join-Path $preflightPath `
            "$($specification.name)-diagnostics.yaml"
        if ($Resume -and
            (Test-Path -LiteralPath $diagnosticsPath -PathType Leaf)) {
            continue
        }
        $arguments = @(
            "--input", $inputPath,
            "--output", (Join-Path $preflightPath `
                "$($specification.name)-solution.yaml"),
            "--algorithm", $specification.algorithm,
            "--gacbs-seed", "1",
            "--gacbs-time-limit", "30",
            "--gacbs-corridor-top-k", [string]$specification.top_k,
            "--gacbs-diagnostics", $diagnosticsPath
        )
        if ($specification.policy -ne "none") {
            $arguments += @(
                "--gacbs-corridor-topk-policy", $specification.policy
            )
        }
        & $executablePath @arguments `
            1> (Join-Path $preflightPath "$($specification.name)-stdout.log") `
            2> (Join-Path $preflightPath "$($specification.name)-stderr.log")
        if ($LASTEXITCODE -ne 0) {
            throw "Preflight failed: $($specification.name), exit $LASTEXITCODE."
        }
    }

    $gacbsDiagnostics = Join-Path $preflightPath "gacbs-diagnostics.yaml"
    $fixedDiagnostics = Join-Path $preflightPath "fixed-k8-diagnostics.yaml"
    $adaptiveDiagnostics = Join-Path $preflightPath `
        "adaptive-k8-diagnostics.yaml"
    $costs = @(
        Get-DiagnosticValue $gacbsDiagnostics "final_cost"
        Get-DiagnosticValue $fixedDiagnostics "final_cost"
        Get-DiagnosticValue $adaptiveDiagnostics "final_cost"
    ) | Select-Object -Unique
    if ($costs.Count -ne 1) {
        throw "Preflight cost disagreement: $($costs -join ', ')."
    }
    if ((Get-DiagnosticValue $gacbsDiagnostics "baseline_path_verified") `
        -ne "true") {
        throw "Preflight did not verify the legacy gacbs baseline path."
    }
    if ((Get-DiagnosticValue $fixedDiagnostics "corridor_topk_policy") `
        -ne "fixed") {
        throw "Preflight fixed policy was not recorded."
    }
    foreach ($key in @(
        "corridor_topk_adaptive_candidates_skipped",
        "corridor_topk_budget_candidates_skipped",
        "corridor_topk_marginal_candidates_skipped"
    )) {
        if ([int](Get-DiagnosticValue $fixedDiagnostics $key) -ne 0) {
            throw "Fixed policy unexpectedly truncated candidates: $key."
        }
    }
    $fixedRanked = [int](Get-DiagnosticValue $fixedDiagnostics `
        "corridor_topk_candidates_ranked")
    $fixedSelected = [int](Get-DiagnosticValue $fixedDiagnostics `
        "corridor_topk_candidates_selected")
    if ($fixedRanked -ne $fixedSelected) {
        throw "Fixed policy selected $fixedSelected of $fixedRanked candidates."
    }
    if ((Get-DiagnosticValue $adaptiveDiagnostics "corridor_topk_policy") `
        -ne "adaptive") {
        throw "Preflight adaptive policy was not recorded."
    }
    if ([int](Get-DiagnosticValue $adaptiveDiagnostics `
        "corridor_topk_adaptive_candidates_skipped") -le 0) {
        throw "Preflight did not exercise adaptive truncation."
    }
}

function Invoke-TargetedMode {
    param(
        [string]$Manifest,
        [string]$RelativeOutput,
        [string]$Algorithm,
        [int]$TopK,
        [string]$Policy,
        [UInt64]$Seed
    )
    & $targetedScript -DatasetRoot $DatasetRoot -ManifestPath $Manifest `
        -OutputDirectory $RelativeOutput -Executable $Executable `
        -Algorithm $Algorithm -CorridorTopK $TopK `
        -CorridorTopKPolicy $(if ($Policy -eq "none") {
            "adaptive"
        } else { $Policy }) `
        -Seed $Seed -TimeLimitSeconds $TimeLimitSeconds -Repetitions 1 `
        -Resume:$Resume
    if (-not $?) { throw "Targeted mode failed: $RelativeOutput" }
}

function Add-ModeRows {
    param(
        [System.Collections.ArrayList]$Destination,
        [string]$SummaryPath,
        [string]$Mode,
        [int]$TopK,
        [string]$Policy
    )
    foreach ($row in (Import-Csv -LiteralPath $SummaryPath)) {
        $row | Add-Member -NotePropertyName experiment_mode `
            -NotePropertyValue $Mode -Force
        $row | Add-Member -NotePropertyName requested_top_k `
            -NotePropertyValue $TopK -Force
        $row | Add-Member -NotePropertyName topk_policy `
            -NotePropertyValue $Policy -Force
        [void]$Destination.Add($row)
    }
}

function Assert-PairedCostAgreement {
    param([object[]]$Rows, [string]$Cohort)
    $mismatches = @()
    foreach ($group in ($Rows |
        Group-Object map, scenario_type, instance, seed)) {
        $sample = $group.Group | Select-Object -First 1
        $successful = @($group.Group | Where-Object {
            $_.final_success -eq "true" -and
            -not [string]::IsNullOrWhiteSpace($_.final_cost)
        })
        $costs = @($successful | Select-Object -ExpandProperty final_cost `
            -Unique)
        if ($costs.Count -gt 1) {
            $mismatches += [pscustomobject]@{
                cohort = $Cohort
                map = $sample.map
                scenario_type = $sample.scenario_type
                instance = $sample.instance
                seed = $sample.seed
                pair = $group.Name
                costs = $costs -join ";"
                modes = ($successful | ForEach-Object {
                    "$($_.experiment_mode)=$($_.final_cost)"
                }) -join ";"
                exclusion_scope = "map-scenario-instance-seed"
                reason = "Successful modes returned inconsistent costs."
                detected_at = (Get-Date).ToString("o")
            }
        }
    }
    if ($mismatches.Count -gt 0) {
        $mismatchPath = Join-Path $outputPath "$Cohort-cost-mismatches.csv"
        $mismatches | Export-Csv -LiteralPath $mismatchPath `
            -NoTypeInformation -Encoding utf8

        $registryRows = @()
        if (Test-Path -LiteralPath $costMismatchRegistryPath -PathType Leaf) {
            $registryRows += @(Import-Csv -LiteralPath `
                $costMismatchRegistryPath)
        }
        $registryRows += $mismatches
        $deduplicated = @($registryRows |
            Group-Object map, scenario_type, instance, seed |
            ForEach-Object {
                $_.Group | Sort-Object detected_at -Descending |
                    Select-Object -First 1
            } |
            Sort-Object map, scenario_type, instance, seed)
        $deduplicated | Export-Csv -LiteralPath $costMismatchRegistryPath `
            -NoTypeInformation -Encoding utf8
    }
    return $mismatches.Count
}

function Assert-PilotGate {
    param([object[]]$Rows)
    if ($Rows.Count -ne $plannedPilotRuns) {
        throw "Pilot expected $plannedPilotRuns rows, found $($Rows.Count)."
    }
    $failures = @($Rows | Where-Object {
        $_.exit_code -ne "0" -or $_.out_of_memory -eq "true"
    })
    if ($failures.Count -gt 0) {
        $failures | Export-Csv -LiteralPath `
            (Join-Path $outputPath "pilot-failures.csv") `
            -NoTypeInformation -Encoding utf8
        throw "Pilot contains $($failures.Count) failed or OOM runs."
    }
    $baselineRows = @($Rows | Where-Object {
        $_.experiment_mode -eq "gacbs"
    })
    $invalidBaseline = @($baselineRows | Where-Object {
        $_.baseline_path_verified -ne "true" -or
        [int]$_.candidate_enumeration_runs -ne 0 -or
        [int]$_.pc_selection_applied -ne 0 -or
        [int]$_.corridor_topk_nodes_evaluated -ne 0 -or
        [int]$_.corridor_reasoning_attempts -ne 0
    })
    if ($baselineRows.Count -ne 40 -or $invalidBaseline.Count -gt 0) {
        throw "Pilot legacy gacbs baseline isolation gate failed."
    }
    $fixedRows = @($Rows | Where-Object { $_.topk_policy -eq "fixed" })
    $invalidFixed = @($fixedRows | Where-Object {
        $_.corridor_topk_policy -ne "fixed" -or
        [int]$_.corridor_topk_adaptive_candidates_skipped -ne 0 -or
        [int]$_.corridor_topk_budget_candidates_skipped -ne 0 -or
        [int]$_.corridor_topk_marginal_candidates_skipped -ne 0 -or
        [int]$_.corridor_topk_candidates_selected -ne
            [int]$_.corridor_topk_candidates_ranked
    })
    if ($fixedRows.Count -ne 80 -or $invalidFixed.Count -gt 0) {
        throw "Pilot fixed Top-K strictness gate failed."
    }
    $adaptiveRows = @($Rows | Where-Object {
        $_.topk_policy -eq "adaptive"
    })
    if ($adaptiveRows.Count -ne 40 -or
        @($adaptiveRows | Where-Object {
            $_.corridor_topk_policy -ne "adaptive"
        }).Count -gt 0) {
        throw "Pilot adaptive Top-K policy gate failed."
    }
    $pilotCostMismatchCount = Assert-PairedCostAgreement $Rows "pilot200"

    $gate = [pscustomobject]@{
        accepted = $true
        rows = $Rows.Count
        successful = @($Rows | Where-Object {
            $_.final_success -eq "true"
        }).Count
        timed_out = @($Rows | Where-Object {
            $_.timed_out -eq "true"
        }).Count
        failures = $failures.Count
        cost_mismatches_excluded = $pilotCostMismatchCount
        baseline_rows_verified = $baselineRows.Count
        fixed_rows_verified = $fixedRows.Count
        adaptive_rows_verified = $adaptiveRows.Count
        adaptive_truncations_in_pilot = [int](
            ($adaptiveRows | Measure-Object `
                corridor_topk_adaptive_candidates_skipped -Sum).Sum
        )
        adaptive_truncation_preflight_verified = $true
        accepted_at = (Get-Date).ToString("o")
    }
    $gate | ConvertTo-Json | Set-Content -LiteralPath `
        (Join-Path $outputPath "pilot-gate.json") -Encoding utf8
}

function Export-CombinedCoreSummary {
    param([object[]]$NewRows)
    if (-not (Test-Path -LiteralPath $existingDenseSummaryPath `
        -PathType Leaf)) {
        return
    }
    $coreRows = @()
    foreach ($row in (Import-Csv -LiteralPath $existingDenseSummaryPath)) {
        $mode = if ($row.experiment_mode -eq "gacbs_pc") {
            "gacbs_pc"
        } else { "adaptive_k8" }
        $coreRows += [pscustomobject]@{
            map = $row.map
            scenario_type = $row.scenario_type
            instance = $row.instance
            seed = $row.seed
            experiment_mode = $mode
            topk_policy = if ($mode -eq "adaptive_k8") {
                "adaptive"
            } else { "none" }
            requested_top_k = if ($mode -eq "adaptive_k8") { 8 } else { 0 }
            final_success = $row.final_success
            timed_out = $row.timed_out
            out_of_memory = $row.out_of_memory
            final_cost = $row.final_cost
            wall_seconds = $row.wall_seconds
            source = "existing-dense800"
        }
    }
    foreach ($row in $NewRows) {
        $coreRows += [pscustomobject]@{
            map = $row.map
            scenario_type = $row.scenario_type
            instance = $row.instance
            seed = $row.seed
            experiment_mode = $row.experiment_mode
            topk_policy = $row.topk_policy
            requested_top_k = $row.requested_top_k
            final_success = $row.final_success
            timed_out = $row.timed_out
            out_of_memory = $row.out_of_memory
            final_cost = $row.final_cost
            wall_seconds = $row.wall_seconds
            source = "new-dense1200"
        }
    }
    $coreRows | Export-Csv -LiteralPath `
        (Join-Path $outputPath "dense200-combined-core-summary.csv") `
        -NoTypeInformation -Encoding utf8
    [void](Assert-PairedCostAgreement $coreRows "dense200-combined")
}

$completedRuns = 0
try {
    foreach ($requiredPath in @(
        $datasetPath, $denseManifestPath, $executablePath, $targetedScript
    )) {
        if (-not (Test-Path -LiteralPath $requiredPath)) {
            throw "Required path not found: $requiredPath"
        }
    }

    Write-ExperimentStatus "running" "initialization" `
        "Freezing manifests, executable hash, and experiment contract." 0

    $denseCases = @(Import-Csv -LiteralPath $denseManifestPath |
        Sort-Object map, scenario_type, agents, instance)
    if ($denseCases.Count -ne 200 -or
        @($denseCases | Group-Object map, scenario_type, instance).Count `
            -ne 200) {
        throw "Dense manifest must contain 200 unique MAPF instances."
    }
    $frozenDenseManifest = Join-Path $outputPath "manifest-dense200.csv"
    $denseCases | Export-Csv -LiteralPath $frozenDenseManifest `
        -NoTypeInformation -Encoding utf8

    $pilotCases = @($denseCases |
        Group-Object map, scenario_type, agents |
        ForEach-Object { $_.Group | Sort-Object instance | Select-Object -First 1 } |
        Sort-Object map, scenario_type, agents, instance)
    if ($pilotCases.Count -ne 20) {
        throw "Pilot manifest must contain one case from each of 20 strata."
    }
    $pilotManifest = Join-Path $outputPath "manifest-pilot20.csv"
    $pilotCases | Export-Csv -LiteralPath $pilotManifest `
        -NoTypeInformation -Encoding utf8

    $metadata = [pscustomobject]@{
        started_at = (Get-Date).ToString("o")
        executable = $executablePath
        executable_sha256 = (Get-FileHash -LiteralPath $executablePath `
            -Algorithm SHA256).Hash
        dense_manifest = $frozenDenseManifest
        dense_manifest_sha256 = (Get-FileHash `
            -LiteralPath $frozenDenseManifest -Algorithm SHA256).Hash
        pilot_manifest = $pilotManifest
        pilot_manifest_sha256 = (Get-FileHash `
            -LiteralPath $pilotManifest -Algorithm SHA256).Hash
        existing_dense_summary = $existingDenseSummaryPath
        existing_dense_summary_sha256 = if (Test-Path `
            -LiteralPath $existingDenseSummaryPath -PathType Leaf) {
            (Get-FileHash -LiteralPath $existingDenseSummaryPath `
                -Algorithm SHA256).Hash
        } else { "" }
        pilot_design = "20 strata x 2 seeds x 5 modes = 200 runs"
        dense_design = "200 instances x 2 seeds x 3 new modes = 1200 runs"
        pilot_modes = @("gacbs", "gacbs_pc", "fixed_k1",
            "fixed_k8", "adaptive_k8")
        new_dense_modes = @("gacbs", "fixed_k1", "fixed_k8")
        time_limit_seconds = $TimeLimitSeconds
        independent_unit = "MAPF instance"
        cost_mismatch_policy =
            "Preserve raw runs; exclude mismatching map-scenario-instance-seed pairs from paired inference; continue execution."
    }
    $metadata | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath `
        (Join-Path $outputPath "run-metadata.json") -Encoding utf8

    Write-ExperimentStatus "running" "preflight" `
        "Checking baseline isolation and strict fixed/adaptive semantics." 0
    Invoke-Preflight

    $baseModes = @(
        [pscustomobject]@{ name = "gacbs"; algorithm = "gacbs";
            top_k = 1; policy = "none" },
        [pscustomobject]@{ name = "gacbs_pc"; algorithm = "gacbs_pc";
            top_k = 1; policy = "none" },
        [pscustomobject]@{ name = "fixed_k1";
            algorithm = "gacbs_pc_corridor_topk";
            top_k = 1; policy = "fixed" },
        [pscustomobject]@{ name = "fixed_k8";
            algorithm = "gacbs_pc_corridor_topk";
            top_k = 8; policy = "fixed" },
        [pscustomobject]@{ name = "adaptive_k8";
            algorithm = "gacbs_pc_corridor_topk";
            top_k = 8; policy = "adaptive" }
    )
    $pilotOrders = @(
        [pscustomobject]@{ seed = 1; indices = @(0, 1, 2, 3, 4) },
        [pscustomobject]@{ seed = 2; indices = @(4, 3, 2, 1, 0) }
    )
    $pilotRows = [System.Collections.ArrayList]::new()
    foreach ($order in $pilotOrders) {
        foreach ($index in $order.indices) {
            $mode = $baseModes[$index]
            Write-ExperimentStatus "running" "pilot200" `
                "Running seed $($order.seed), mode $($mode.name)." `
                $completedRuns
            $relativeOutput = Join-Path $OutputDirectory `
                (Join-Path "pilot200" (Join-Path $mode.name `
                    "seed-$($order.seed)"))
            Invoke-TargetedMode -Manifest $pilotManifest `
                -RelativeOutput $relativeOutput -Algorithm $mode.algorithm `
                -TopK $mode.top_k -Policy $mode.policy -Seed $order.seed
            $summaryPath = Join-Path $repositoryRoot `
                (Join-Path $relativeOutput "summary.csv")
            Add-ModeRows $pilotRows $summaryPath $mode.name $mode.top_k `
                $mode.policy
            $completedRuns += 20
            $pilotRows | Export-Csv -LiteralPath `
                (Join-Path $outputPath "pilot200-summary.csv") `
                -NoTypeInformation -Encoding utf8
            [void](Assert-PairedCostAgreement @($pilotRows) `
                "pilot200-partial")
        }
    }

    Write-ExperimentStatus "running" "pilot-gate" `
        "Applying correctness and policy-isolation acceptance gates." `
        $completedRuns
    Assert-PilotGate @($pilotRows)

    Write-ExperimentStatus "running" "dense1200" `
        "Pilot accepted; launching the new dense200 batches." `
        $completedRuns
    $denseModes = @($baseModes[0], $baseModes[2], $baseModes[3])
    $denseOrders = @(
        [pscustomobject]@{ seed = 1; indices = @(0, 1, 2) },
        [pscustomobject]@{ seed = 2; indices = @(2, 1, 0) }
    )
    $denseRows = [System.Collections.ArrayList]::new()
    foreach ($order in $denseOrders) {
        foreach ($index in $order.indices) {
            $mode = $denseModes[$index]
            Write-ExperimentStatus "running" "dense1200" `
                "Running seed $($order.seed), mode $($mode.name)." `
                $completedRuns
            $relativeOutput = Join-Path $OutputDirectory `
                (Join-Path "dense1200" (Join-Path $mode.name `
                    "seed-$($order.seed)"))
            Invoke-TargetedMode -Manifest $frozenDenseManifest `
                -RelativeOutput $relativeOutput -Algorithm $mode.algorithm `
                -TopK $mode.top_k -Policy $mode.policy -Seed $order.seed
            $summaryPath = Join-Path $repositoryRoot `
                (Join-Path $relativeOutput "summary.csv")
            Add-ModeRows $denseRows $summaryPath $mode.name $mode.top_k `
                $mode.policy
            $completedRuns += 200
            $denseRows | Export-Csv -LiteralPath `
                (Join-Path $outputPath "dense1200-summary.csv") `
                -NoTypeInformation -Encoding utf8
            [void](Assert-PairedCostAgreement @($denseRows) `
                "dense1200-partial")
        }
    }

    if ($denseRows.Count -ne $plannedDenseRuns) {
        throw "Dense experiment expected $plannedDenseRuns rows, " +
            "found $($denseRows.Count)."
    }
    if (@($denseRows | Where-Object {
        $_.exit_code -ne "0" -or $_.out_of_memory -eq "true"
    }).Count -gt 0) {
        throw "Dense experiment contains failed or OOM runs."
    }
    [void](Assert-PairedCostAgreement @($denseRows) "dense1200")
    Export-CombinedCoreSummary @($denseRows)

    $excludedMismatchCount = if (Test-Path -LiteralPath `
        $costMismatchRegistryPath -PathType Leaf) {
        @(Import-Csv -LiteralPath $costMismatchRegistryPath).Count
    } else { 0 }
    Write-ExperimentStatus "complete" "complete" `
        ("Pilot accepted and all 1200 new dense200 runs completed; " +
        "$excludedMismatchCount cost-mismatch pairs were listed and excluded.") `
        $completedRuns
    Write-Host "GACBS fixed/adaptive study complete."
} catch {
    Write-ExperimentStatus "failed" "failed" $_.Exception.Message `
        $completedRuns
    throw
}
