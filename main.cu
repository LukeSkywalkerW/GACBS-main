#include <fstream>
#include <cstdint>
#include <iostream>
#include <unordered_set>
#include <algorithm>
#include <vector>
#include "alg/gpu_conf.h"
#include "base/statistics.hpp"
#include <boost/functional/hash.hpp>
#include <boost/program_options.hpp>
#include <string>
#include <yaml-cpp/yaml.h>
#include "base/location.hpp"
#include "base/ts_state.hpp"
#include "base/agent.hpp"
#include "env/environment.hpp"
#include "base/timer.hpp"
#include "solver.hpp"
#include "env/utils.hpp"

namespace {
constexpr int kMaximumGACBSCorridorTopK = 16;
}

void GPUMemoryLimitSetting() {
  int device = 0;
  cudaSetDevice(device);

  cudaDeviceProp deviceProp;
  cudaGetDeviceProperties(&deviceProp, device);

  size_t memory_limit = static_cast<size_t>(16) * 1024 * 1024 * 1024;
  cudaError_t status =
      cudaDeviceSetLimit(cudaLimit::cudaLimitMallocHeapSize, memory_limit);
  if (status != cudaSuccess) {
    std::cerr << "Setting GPU Memory Error: " << cudaGetErrorString(status)
              << std::endl;
    return;
  }

  size_t limit;
  status = cudaDeviceGetLimit(&limit, cudaLimit::cudaLimitMallocHeapSize);
  if (status != cudaSuccess) {
    std::cerr << "Setting GPU Memory Error: " << cudaGetErrorString(status)
              << std::endl;
    return;
  }

  std::cout << "Setting GPU Memory: " << (limit / (1024 * 1024 * 1024.0)) << " GB"
            << std::endl;
}

bool IsAllowedValue(const std::string& value,
                    const std::vector<std::string>& allowed) {
  return std::find(allowed.begin(), allowed.end(), value) != allowed.end();
}

bool ValidateChoice(const std::string& name, const std::string& value,
                    const std::vector<std::string>& allowed) {
  if (IsAllowedValue(value, allowed)) {
    return true;
  }
  std::cerr << name << " has unsupported value: " << value << std::endl;
  std::cerr << "Allowed values:";
  for (const auto& item : allowed) {
    std::cerr << " " << item;
  }
  std::cerr << std::endl;
  return false;
}

const char* ConflictImpactClassName(HighLevelConflictImpactClass value) {
  switch (value) {
    case HighLevelConflictImpactClass::kCardinal:
      return "cardinal";
    case HighLevelConflictImpactClass::kSemiCardinal:
      return "semi_cardinal";
    case HighLevelConflictImpactClass::kNonCardinal:
      return "non_cardinal";
  }
  return "unknown";
}

bool WriteGacbsDiagnostics(const std::string& output_file, bool final_success,
                           double runtime_seconds, int final_cost,
                           int final_makespan,
                           const std::string& method_name,
                           unsigned long long random_seed,
                           double time_limit_seconds) {
  std::ofstream out(output_file);
  if (!out.is_open()) {
    std::cerr << "failed to write GACBS diagnostics: " << output_file
              << std::endl;
    return false;
  }

  const Statistics& stats = Statistics::GetInstance();
  out << "schema_version: 2" << std::endl;
  out << "method: " << method_name << std::endl;
  out << "final_success: " << (final_success ? "true" : "false")
      << std::endl;
  out << "final_cost: " << final_cost << std::endl;
  out << "final_makespan: " << final_makespan << std::endl;
  out << "run_configuration:" << std::endl;
  out << "  gacbs_seed: " << random_seed << std::endl;
  out << "  gacbs_time_limit_seconds: ";
  if (time_limit_seconds > 0.0) {
    out << time_limit_seconds;
  } else {
    out << "null";
  }
  out << std::endl;
  out << "termination:" << std::endl;
  out << "  timed_out: " << (stats.gacbs_timed_out() ? "true" : "false")
      << std::endl;
  out << "  out_of_memory: "
      << (stats.gacbs_out_of_memory() ? "true" : "false") << std::endl;
  out << "  out_of_memory_source: " << stats.gacbs_out_of_memory_source()
      << std::endl;
  out << "  out_of_memory_stage: " << stats.gacbs_out_of_memory_stage()
      << std::endl;
  out << "metrics:" << std::endl;
  out << "  timing_seconds:" << std::endl;
  out << "    end_to_end: " << runtime_seconds << std::endl;
  out << "    initialization: " << stats.initialize_time() << std::endl;
  out << "    conflict_detection: " << stats.conflict_time() << std::endl;
  out << "    low_level_search: " << stats.low_level_search_time()
      << std::endl;
  out << "    state_audit: " << stats.high_level_state_audit_time()
      << std::endl;
  out << "  high_level:" << std::endl;
  out << "    heap_pops: " << stats.high_level_heap_pop_count()
      << std::endl;
  out << "    buffer_nodes_selected: "
      << stats.high_level_buffer_selected_count() << std::endl;
  out << "    conflict_checks: " << stats.high_level_conflict_check_count()
      << std::endl;
  out << "    conflict_free_nodes: " << stats.high_level_conflict_free_count()
      << std::endl;
  out << "    split_events: " << stats.high_level_split_count() << std::endl;
  out << "    vertex_conflicts: "
      << stats.high_level_vertex_conflict_count() << std::endl;
  out << "    edge_conflicts: " << stats.high_level_edge_conflict_count()
      << std::endl;
  out << "    corridor_conflicts: "
      << stats.high_level_corridor_conflict_count() << std::endl;
  out << "    corridor_reasoning_attempts: "
      << stats.corridor_reasoning_attempt_count() << std::endl;
  out << "    corridor_reasoning_geometric_candidates: "
      << stats.corridor_reasoning_geometric_candidate_count() << std::endl;
  out << "    corridor_reasoning_safe_interval_candidates: "
      << stats.corridor_reasoning_safe_interval_candidate_count()
      << std::endl;
  out << "    corridor_reasoning_accepted: "
      << stats.corridor_reasoning_accepted_count() << std::endl;
  out << "    corridor_reasoning_enabled: "
      << (stats.corridor_reasoning_enabled() ? "true" : "false")
      << std::endl;
  out << "    corridor_pruning_enabled: "
      << (stats.corridor_pruning_enabled() ? "true" : "false")
      << std::endl;
  out << "    children_materialized: "
      << stats.high_level_children_created_count() << std::endl;
  out << "    heap_cost_bound_clear_events: "
      << stats.high_level_heap_cost_bound_clear_count() << std::endl;
  out << "    buffer_cost_bound_skip_events: "
      << stats.high_level_buffer_cost_bound_skip_count() << std::endl;
  out << "    first_conflict_time_sum: " << stats.first_conflict_time_sum()
      << std::endl;
  out << "    first_conflict_time_max: " << stats.first_conflict_time_max()
      << std::endl;
  const GACBSConflictCandidateEnumeration& candidate_audit =
      stats.gacbs_conflict_candidate_enumeration();
  const double candidates_per_node_mean =
      candidate_audit.enumeration_runs == 0
          ? 0.0
          : static_cast<double>(candidate_audit.candidates_total) /
                candidate_audit.enumeration_runs;
  const double selected_candidate_coverage =
      candidate_audit.selected_candidate_checks == 0
          ? 0.0
          : static_cast<double>(candidate_audit.selected_candidate_present) /
                candidate_audit.selected_candidate_checks;
  const double selected_at_earliest_priority_ratio =
      candidate_audit.selected_candidate_checks == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.selected_at_earliest_priority) /
                candidate_audit.selected_candidate_checks;
  const double selected_deterministic_rank_mean =
      candidate_audit.selected_candidate_present == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.selected_deterministic_rank_sum) /
                candidate_audit.selected_candidate_present;
  const double selected_priority_rank_mean =
      candidate_audit.selected_candidate_present == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.selected_priority_rank_sum) /
                candidate_audit.selected_candidate_present;
  const double selected_priority_tie_size_mean =
      candidate_audit.selected_candidate_present == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.selected_priority_tie_size_sum) /
                candidate_audit.selected_candidate_present;
  const double selected_first_in_priority_tie_ratio =
      candidate_audit.selected_candidate_present == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.selected_first_in_priority_tie) /
                candidate_audit.selected_candidate_present;
  const double same_cost_probe_classification_coverage =
      candidate_audit.candidates_total == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.same_cost_probe_classified_candidates) /
                candidate_audit.candidates_total;
  const double same_cost_probe_cardinal_ratio =
      candidate_audit.same_cost_probe_classified_candidates == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.same_cost_probe_cardinal_candidates) /
                candidate_audit.same_cost_probe_classified_candidates;
  const double same_cost_probe_semi_cardinal_ratio =
      candidate_audit.same_cost_probe_classified_candidates == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.same_cost_probe_semi_cardinal_candidates) /
                candidate_audit.same_cost_probe_classified_candidates;
  const double same_cost_probe_non_cardinal_ratio =
      candidate_audit.same_cost_probe_classified_candidates == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.same_cost_probe_non_cardinal_candidates) /
                candidate_audit.same_cost_probe_classified_candidates;
  const double pc_selection_change_ratio =
      candidate_audit.pc_selection_decisions == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.pc_selection_differs_from_original) /
                candidate_audit.pc_selection_decisions;
  const double pc_class_upgrade_ratio =
      candidate_audit.pc_selection_decisions == 0
          ? 0.0
          : static_cast<double>(candidate_audit.pc_class_upgrades) /
                candidate_audit.pc_selection_decisions;
  const double joint_nodes_with_geometry_ratio =
      candidate_audit.joint_nodes_evaluated == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.joint_nodes_with_geometric_candidates) /
                candidate_audit.joint_nodes_evaluated;
  const double joint_selection_change_ratio =
      candidate_audit.joint_selection_decisions == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.joint_selection_differs_from_pc) /
                candidate_audit.joint_selection_decisions;
  const double joint_selected_geometry_ratio =
      candidate_audit.joint_selection_decisions == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.joint_selected_geometric_candidates) /
                candidate_audit.joint_selection_decisions;
  const double joint_safe_interval_conversion_ratio =
      candidate_audit.joint_selected_geometry_validations == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit
                    .joint_selected_safe_interval_candidates) /
                candidate_audit.joint_selected_geometry_validations;
  const double joint_corridor_acceptance_ratio =
      candidate_audit.joint_selected_geometry_validations == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.joint_selected_corridor_accepted) /
                candidate_audit.joint_selected_geometry_validations;
  const double corridor_topk_acceptance_ratio =
      candidate_audit.corridor_topk_candidates_validated == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.corridor_topk_accepted_candidates) /
                candidate_audit.corridor_topk_candidates_validated;
  const double corridor_topk_node_acceptance_ratio =
      candidate_audit.corridor_topk_nodes_evaluated == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.corridor_topk_nodes_with_acceptance) /
                candidate_audit.corridor_topk_nodes_evaluated;
  const double corridor_topk_selected_rank_mean =
      candidate_audit.corridor_topk_nodes_with_acceptance == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.corridor_topk_selected_rank_sum) /
                candidate_audit.corridor_topk_nodes_with_acceptance;
  const double corridor_topk_effective_k_mean =
      candidate_audit.corridor_topk_nodes_evaluated == 0
          ? 0.0
          : static_cast<double>(
                candidate_audit.corridor_topk_effective_k_sum) /
                candidate_audit.corridor_topk_nodes_evaluated;
  const bool baseline_feature_activity_zero =
      candidate_audit.enumeration_runs == 0 &&
      candidate_audit.same_cost_probe_tasks_executed == 0 &&
      candidate_audit.pc_selection_applied == 0 &&
      candidate_audit.joint_nodes_evaluated == 0 &&
      candidate_audit.corridor_topk_nodes_evaluated == 0 &&
      stats.corridor_reasoning_attempt_count() == 0 &&
      stats.high_level_corridor_conflict_count() == 0;
  const bool baseline_path_verified =
      candidate_audit.legacy_gacbs_baseline &&
      candidate_audit.baseline_feature_flags_clear &&
      baseline_feature_activity_zero;
  const auto conflict_class_name = [](int classification) {
    if (classification == 0) return "cardinal";
    if (classification == 1) return "semi_cardinal";
    if (classification == 2) return "non_cardinal";
    return "unclassified";
  };
  out << "  conflict_candidate_enumeration:" << std::endl;
  out << "    enabled: "
      << (candidate_audit.enabled ? "true" : "false") << std::endl;
  out << "    pc_prioritization_enabled: "
      << (candidate_audit.prioritization_enabled ? "true" : "false")
      << std::endl;
  out << "    joint_selection_enabled: "
      << (candidate_audit.joint_selection_enabled ? "true" : "false")
      << std::endl;
  out << "    corridor_topk_enabled: "
      << (candidate_audit.corridor_topk_enabled ? "true" : "false")
      << std::endl;
  out << "    corridor_topk_policy: "
      << candidate_audit.corridor_topk_policy << std::endl;
  out << "    legacy_gacbs_baseline: "
      << (candidate_audit.legacy_gacbs_baseline ? "true" : "false")
      << std::endl;
  out << "    baseline_feature_flags_clear: "
      << (candidate_audit.baseline_feature_flags_clear ? "true" : "false")
      << std::endl;
  out << "    baseline_feature_activity_zero: "
      << (baseline_feature_activity_zero ? "true" : "false")
      << std::endl;
  out << "    baseline_path_verified: "
      << (baseline_path_verified ? "true" : "false") << std::endl;
  out << "    corridor_topk_requested: "
      << candidate_audit.corridor_topk_requested << std::endl;
  out << "    pool_capacity: " << candidate_audit.pool_capacity
      << std::endl;
  out << "    enumeration_runs: " << candidate_audit.enumeration_runs
      << std::endl;
  out << "    candidates_total: " << candidate_audit.candidates_total
      << std::endl;
  out << "    vertex_candidates: " << candidate_audit.vertex_candidates
      << std::endl;
  out << "    edge_candidates: " << candidate_audit.edge_candidates
      << std::endl;
  out << "    nodes_with_zero_candidates: "
      << candidate_audit.nodes_with_zero_candidates << std::endl;
  out << "    nodes_with_one_candidate: "
      << candidate_audit.nodes_with_one_candidate << std::endl;
  out << "    nodes_with_multiple_candidates: "
      << candidate_audit.nodes_with_multiple_candidates << std::endl;
  out << "    candidates_per_node_mean: " << candidates_per_node_mean
      << std::endl;
  out << "    candidates_per_node_max: "
      << candidate_audit.candidates_per_node_max << std::endl;
  out << "    overflow_nodes: " << candidate_audit.overflow_nodes
      << std::endl;
  out << "    dropped_candidates: "
      << candidate_audit.dropped_candidates << std::endl;
  out << "    selected_candidate_checks: "
      << candidate_audit.selected_candidate_checks << std::endl;
  out << "    selected_candidate_present: "
      << candidate_audit.selected_candidate_present << std::endl;
  out << "    selected_candidate_coverage: "
      << selected_candidate_coverage << std::endl;
  out << "    candidates_before_selected_priority: "
      << candidate_audit.candidates_before_selected_priority << std::endl;
  out << "    candidates_at_selected_priority: "
      << candidate_audit.candidates_at_selected_priority << std::endl;
  out << "    candidates_after_selected_priority: "
      << candidate_audit.candidates_after_selected_priority << std::endl;
  out << "    selected_at_earliest_priority: "
      << candidate_audit.selected_at_earliest_priority << std::endl;
  out << "    selected_at_earliest_priority_ratio: "
      << selected_at_earliest_priority_ratio << std::endl;
  out << "    nodes_with_selected_priority_ties: "
      << candidate_audit.nodes_with_selected_priority_ties << std::endl;
  out << "    selected_deterministic_rank_mean: "
      << selected_deterministic_rank_mean << std::endl;
  out << "    selected_deterministic_rank_sum: "
      << candidate_audit.selected_deterministic_rank_sum << std::endl;
  out << "    selected_deterministic_rank_max: "
      << candidate_audit.selected_deterministic_rank_max << std::endl;
  out << "    selected_priority_rank_mean: "
      << selected_priority_rank_mean << std::endl;
  out << "    selected_priority_rank_sum: "
      << candidate_audit.selected_priority_rank_sum << std::endl;
  out << "    selected_priority_rank_max: "
      << candidate_audit.selected_priority_rank_max << std::endl;
  out << "    selected_priority_tie_size_mean: "
      << selected_priority_tie_size_mean << std::endl;
  out << "    selected_priority_tie_size_sum: "
      << candidate_audit.selected_priority_tie_size_sum << std::endl;
  out << "    selected_priority_tie_size_max: "
      << candidate_audit.selected_priority_tie_size_max << std::endl;
  out << "    selected_first_in_priority_tie: "
      << candidate_audit.selected_first_in_priority_tie << std::endl;
  out << "    selected_first_in_priority_tie_ratio: "
      << selected_first_in_priority_tie_ratio << std::endl;
  out << "    selected_priority_rank_buckets:" << std::endl;
  out << "      rank_1: " << candidate_audit.selected_rank_bucket_1
      << std::endl;
  out << "      rank_2_to_4: "
      << candidate_audit.selected_rank_bucket_2_to_4 << std::endl;
  out << "      rank_5_to_8: "
      << candidate_audit.selected_rank_bucket_5_to_8 << std::endl;
  out << "      rank_9_plus: "
      << candidate_audit.selected_rank_bucket_9_plus << std::endl;
  out << "    same_cost_probe_execution_enabled: "
      << (candidate_audit.enabled ? "true" : "false") << std::endl;
  out << "    same_cost_probe_tasks_expected: "
      << candidate_audit.same_cost_probe_tasks_expected << std::endl;
  out << "    same_cost_probe_tasks_materialized: "
      << candidate_audit.same_cost_probe_tasks_materialized << std::endl;
  out << "    same_cost_probe_tasks_dropped: "
      << candidate_audit.same_cost_probe_tasks_dropped << std::endl;
  out << "    same_cost_probe_task_validation_errors: "
      << candidate_audit.same_cost_probe_task_validation_errors
      << std::endl;
  out << "    same_cost_probe_tasks_executed: "
      << candidate_audit.same_cost_probe_tasks_executed << std::endl;
  out << "    same_cost_probe_equal_cost_paths: "
      << candidate_audit.same_cost_probe_equal_cost_paths << std::endl;
  out << "    same_cost_probe_no_equal_cost_paths: "
      << candidate_audit.same_cost_probe_no_equal_cost_paths << std::endl;
  out << "    same_cost_probe_invalid_tasks: "
      << candidate_audit.same_cost_probe_invalid_tasks << std::endl;
  out << "    same_cost_probe_classified_candidates: "
      << candidate_audit.same_cost_probe_classified_candidates
      << std::endl;
  out << "    same_cost_probe_classification_coverage: "
      << same_cost_probe_classification_coverage << std::endl;
  out << "    same_cost_probe_cardinal_candidates: "
      << candidate_audit.same_cost_probe_cardinal_candidates << std::endl;
  out << "    same_cost_probe_semi_cardinal_candidates: "
      << candidate_audit.same_cost_probe_semi_cardinal_candidates
      << std::endl;
  out << "    same_cost_probe_non_cardinal_candidates: "
      << candidate_audit.same_cost_probe_non_cardinal_candidates
      << std::endl;
  out << "    same_cost_probe_cardinal_ratio: "
      << same_cost_probe_cardinal_ratio << std::endl;
  out << "    same_cost_probe_semi_cardinal_ratio: "
      << same_cost_probe_semi_cardinal_ratio << std::endl;
  out << "    same_cost_probe_non_cardinal_ratio: "
      << same_cost_probe_non_cardinal_ratio << std::endl;
  out << "    pc_selection_decisions: "
      << candidate_audit.pc_selection_decisions << std::endl;
  out << "    pc_selection_applied: "
      << candidate_audit.pc_selection_applied << std::endl;
  out << "    pc_selection_differs_from_original: "
      << candidate_audit.pc_selection_differs_from_original << std::endl;
  out << "    pc_selection_change_ratio: "
      << pc_selection_change_ratio << std::endl;
  out << "    pc_class_upgrades: "
      << candidate_audit.pc_class_upgrades << std::endl;
  out << "    pc_class_upgrade_ratio: "
      << pc_class_upgrade_ratio << std::endl;
  out << "    pc_upgrades_to_cardinal: "
      << candidate_audit.pc_upgrades_to_cardinal << std::endl;
  out << "    original_selected_cardinal: "
      << candidate_audit.original_selected_cardinal << std::endl;
  out << "    original_selected_semi_cardinal: "
      << candidate_audit.original_selected_semi_cardinal << std::endl;
  out << "    original_selected_non_cardinal: "
      << candidate_audit.original_selected_non_cardinal << std::endl;
  out << "    best_candidate_cardinal: "
      << candidate_audit.best_candidate_cardinal << std::endl;
  out << "    best_candidate_semi_cardinal: "
      << candidate_audit.best_candidate_semi_cardinal << std::endl;
  out << "    best_candidate_non_cardinal: "
      << candidate_audit.best_candidate_non_cardinal << std::endl;
  out << "    joint_nodes_evaluated: "
      << candidate_audit.joint_nodes_evaluated << std::endl;
  out << "    joint_geometric_candidates: "
      << candidate_audit.joint_geometric_candidates << std::endl;
  out << "    joint_nodes_with_geometric_candidates: "
      << candidate_audit.joint_nodes_with_geometric_candidates
      << std::endl;
  out << "    joint_nodes_with_geometry_ratio: "
      << joint_nodes_with_geometry_ratio << std::endl;
  out << "    joint_geometric_cardinal_candidates: "
      << candidate_audit.joint_geometric_cardinal_candidates
      << std::endl;
  out << "    joint_geometric_semi_cardinal_candidates: "
      << candidate_audit.joint_geometric_semi_cardinal_candidates
      << std::endl;
  out << "    joint_geometric_non_cardinal_candidates: "
      << candidate_audit.joint_geometric_non_cardinal_candidates
      << std::endl;
  out << "    joint_selection_decisions: "
      << candidate_audit.joint_selection_decisions << std::endl;
  out << "    joint_selection_applied: "
      << candidate_audit.joint_selection_applied << std::endl;
  out << "    joint_selection_differs_from_pc: "
      << candidate_audit.joint_selection_differs_from_pc << std::endl;
  out << "    joint_selection_change_ratio: "
      << joint_selection_change_ratio << std::endl;
  out << "    joint_selected_geometric_candidates: "
      << candidate_audit.joint_selected_geometric_candidates
      << std::endl;
  out << "    joint_selected_geometry_ratio: "
      << joint_selected_geometry_ratio << std::endl;
  out << "    joint_selected_geometry_validations: "
      << candidate_audit.joint_selected_geometry_validations
      << std::endl;
  out << "    joint_selected_safe_interval_candidates: "
      << candidate_audit.joint_selected_safe_interval_candidates
      << std::endl;
  out << "    joint_safe_interval_conversion_ratio: "
      << joint_safe_interval_conversion_ratio << std::endl;
  out << "    joint_selected_corridor_accepted: "
      << candidate_audit.joint_selected_corridor_accepted << std::endl;
  out << "    joint_corridor_acceptance_ratio: "
      << joint_corridor_acceptance_ratio << std::endl;
  out << "    joint_selected_geometry_standard_fallbacks: "
      << candidate_audit.joint_selected_geometry_standard_fallbacks
      << std::endl;
  out << "    joint_selected_cardinal: "
      << candidate_audit.joint_selected_cardinal << std::endl;
  out << "    joint_selected_semi_cardinal: "
      << candidate_audit.joint_selected_semi_cardinal << std::endl;
  out << "    joint_selected_non_cardinal: "
      << candidate_audit.joint_selected_non_cardinal << std::endl;
  out << "    corridor_topk_nodes_evaluated: "
      << candidate_audit.corridor_topk_nodes_evaluated << std::endl;
  out << "    corridor_topk_candidates_ranked: "
      << candidate_audit.corridor_topk_candidates_ranked << std::endl;
  out << "    corridor_topk_candidates_selected: "
      << candidate_audit.corridor_topk_candidates_selected << std::endl;
  out << "    corridor_topk_adaptive_candidates_skipped: "
      << candidate_audit.corridor_topk_adaptive_candidates_skipped
      << std::endl;
  out << "    corridor_topk_adaptive_nodes_truncated: "
      << candidate_audit.corridor_topk_adaptive_nodes_truncated
      << std::endl;
  out << "    corridor_topk_budget_candidates_skipped: "
      << candidate_audit.corridor_topk_budget_candidates_skipped
      << std::endl;
  out << "    corridor_topk_budget_nodes_truncated: "
      << candidate_audit.corridor_topk_budget_nodes_truncated
      << std::endl;
  out << "    corridor_topk_marginal_candidates_skipped: "
      << candidate_audit.corridor_topk_marginal_candidates_skipped
      << std::endl;
  out << "    corridor_topk_marginal_nodes_truncated: "
      << candidate_audit.corridor_topk_marginal_nodes_truncated
      << std::endl;
  out << "    corridor_topk_effective_k_mean: "
      << corridor_topk_effective_k_mean << std::endl;
  out << "    corridor_topk_effective_k_max: "
      << candidate_audit.corridor_topk_effective_k_max << std::endl;
  out << "    corridor_topk_candidates_validated: "
      << candidate_audit.corridor_topk_candidates_validated << std::endl;
  out << "    corridor_topk_safe_candidates: "
      << candidate_audit.corridor_topk_safe_candidates << std::endl;
  out << "    corridor_topk_accepted_candidates: "
      << candidate_audit.corridor_topk_accepted_candidates << std::endl;
  out << "    corridor_topk_acceptance_ratio: "
      << corridor_topk_acceptance_ratio << std::endl;
  out << "    corridor_topk_nodes_with_acceptance: "
      << candidate_audit.corridor_topk_nodes_with_acceptance << std::endl;
  out << "    corridor_topk_selected_standard: "
      << candidate_audit.corridor_topk_selected_standard << std::endl;
  out << "    corridor_topk_selected_start_inside: "
      << candidate_audit.corridor_topk_selected_start_inside << std::endl;
  out << "    corridor_topk_selected_pseudo: "
      << candidate_audit.corridor_topk_selected_pseudo << std::endl;
  out << "    corridor_topk_node_acceptance_ratio: "
      << corridor_topk_node_acceptance_ratio << std::endl;
  out << "    corridor_topk_standard_fallbacks: "
      << candidate_audit.corridor_topk_standard_fallbacks << std::endl;
  out << "    corridor_topk_selection_differs_from_pc: "
      << candidate_audit.corridor_topk_selection_differs_from_pc
      << std::endl;
  out << "    corridor_topk_selected_rank_mean: "
      << corridor_topk_selected_rank_mean << std::endl;
  out << "    corridor_topk_selected_rank_max: "
      << candidate_audit.corridor_topk_selected_rank_max << std::endl;
  out << "    candidate_count_buckets:" << std::endl;
  out << "      zero: " << candidate_audit.nodes_with_zero_candidates
      << std::endl;
  out << "      one: " << candidate_audit.nodes_with_one_candidate
      << std::endl;
  out << "      two_to_four: "
      << candidate_audit.candidate_count_bucket_2_to_4 << std::endl;
  out << "      five_to_eight: "
      << candidate_audit.candidate_count_bucket_5_to_8 << std::endl;
  out << "      nine_to_sixteen: "
      << candidate_audit.candidate_count_bucket_9_to_16 << std::endl;
  out << "      seventeen_plus: "
      << candidate_audit.candidate_count_bucket_17_plus << std::endl;
  const auto& candidate_samples =
      stats.gacbs_conflict_candidate_samples();
  out << "    sample_count: " << candidate_samples.size() << std::endl;
  out << "    samples_truncated: "
      << (candidate_audit.enumeration_runs > candidate_samples.size()
              ? "true"
              : "false")
      << std::endl;
  out << "    records:" << std::endl;
  for (const GACBSConflictCandidateSample& sample : candidate_samples) {
    out << "      - high_level_node_id: " << sample.high_level_node_id
        << std::endl;
    out << "        selected_conflict_time: "
        << sample.selected_conflict_time << std::endl;
    out << "        selected_conflict_type: "
        << (sample.selected_is_vertex_conflict ? "vertex" : "edge")
        << std::endl;
    out << "        candidate_count: " << sample.candidate_count
        << std::endl;
    out << "        stored_count: " << sample.stored_count << std::endl;
    out << "        vertex_count: " << sample.vertex_count << std::endl;
    out << "        edge_count: " << sample.edge_count << std::endl;
    out << "        selected_candidate_present: "
        << (sample.selected_candidate_present ? "true" : "false")
        << std::endl;
    out << "        selected_storage_index: "
        << sample.selected_storage_index << std::endl;
    out << "        candidates_before_selected_priority: "
        << sample.candidates_before_selected_priority << std::endl;
    out << "        candidates_at_selected_priority: "
        << sample.candidates_at_selected_priority << std::endl;
    out << "        candidates_after_selected_priority: "
        << sample.candidates_after_selected_priority << std::endl;
    out << "        selected_deterministic_rank: "
        << sample.selected_deterministic_rank << std::endl;
    out << "        selected_priority_rank: "
        << sample.selected_priority_rank << std::endl;
    out << "        same_cost_probe_tasks_expected: "
        << sample.same_cost_probe_tasks_expected << std::endl;
    out << "        same_cost_probe_tasks_materialized: "
        << sample.same_cost_probe_tasks_materialized << std::endl;
    out << "        same_cost_probe_tasks_dropped: "
        << sample.same_cost_probe_tasks_dropped << std::endl;
    out << "        same_cost_probe_task_validation_errors: "
        << sample.same_cost_probe_task_validation_errors << std::endl;
    out << "        same_cost_probe_tasks_executed: "
        << sample.same_cost_probe_tasks_executed << std::endl;
    out << "        same_cost_probe_classified_candidates: "
        << sample.same_cost_probe_classified_candidates << std::endl;
    out << "        same_cost_probe_cardinal_candidates: "
        << sample.same_cost_probe_cardinal_candidates << std::endl;
    out << "        same_cost_probe_semi_cardinal_candidates: "
        << sample.same_cost_probe_semi_cardinal_candidates << std::endl;
    out << "        same_cost_probe_non_cardinal_candidates: "
        << sample.same_cost_probe_non_cardinal_candidates << std::endl;
    out << "        original_selected_classification: "
        << conflict_class_name(sample.original_selected_classification)
        << std::endl;
    out << "        best_candidate_classification: "
        << conflict_class_name(sample.best_candidate_classification)
        << std::endl;
    out << "        best_candidate_time: "
        << sample.best_candidate_time << std::endl;
    out << "        best_candidate_type: "
        << (sample.best_candidate_time < 0
                ? "unclassified"
                : (sample.best_candidate_is_vertex ? "vertex" : "edge"))
        << std::endl;
    out << "        pc_selection_decision_valid: "
        << (sample.pc_selection_decision_valid ? "true" : "false")
        << std::endl;
    out << "        pc_selection_differs_from_original: "
        << (sample.pc_selection_differs_from_original ? "true" : "false")
        << std::endl;
    out << "        pc_selection_applied: "
        << (sample.pc_selection_applied ? "true" : "false")
        << std::endl;
    out << "        joint_geometric_candidate_count: "
        << sample.joint_geometric_candidate_count << std::endl;
    out << "        joint_geometric_cardinal_count: "
        << sample.joint_geometric_cardinal_count << std::endl;
    out << "        joint_geometric_semi_cardinal_count: "
        << sample.joint_geometric_semi_cardinal_count << std::endl;
    out << "        joint_geometric_non_cardinal_count: "
        << sample.joint_geometric_non_cardinal_count << std::endl;
    out << "        joint_best_candidate_classification: "
        << conflict_class_name(
               sample.joint_best_candidate_classification)
        << std::endl;
    out << "        joint_best_candidate_time: "
        << sample.joint_best_candidate_time << std::endl;
    out << "        joint_best_candidate_type: "
        << (sample.joint_best_candidate_time < 0
                ? "unclassified"
                : (sample.joint_best_candidate_is_vertex
                       ? "vertex"
                       : "edge"))
        << std::endl;
    out << "        joint_selection_decision_valid: "
        << (sample.joint_selection_decision_valid ? "true" : "false")
        << std::endl;
    out << "        joint_selection_differs_from_pc: "
        << (sample.joint_selection_differs_from_pc ? "true" : "false")
        << std::endl;
    out << "        joint_selected_geometric_candidate: "
        << (sample.joint_selected_geometric_candidate ? "true" : "false")
        << std::endl;
    out << "        joint_selection_applied: "
        << (sample.joint_selection_applied ? "true" : "false")
        << std::endl;
    out << "        joint_safe_interval_candidate: "
        << (sample.joint_safe_interval_candidate ? "true" : "false")
        << std::endl;
    out << "        joint_corridor_accepted: "
        << (sample.joint_corridor_accepted ? "true" : "false")
        << std::endl;
    out << "        joint_standard_fallback: "
        << (sample.joint_standard_fallback ? "true" : "false")
        << std::endl;
    out << "        overflow: " << (sample.overflow ? "true" : "false")
        << std::endl;
  }
  out << "  low_level:" << std::endl;
  out << "    initial_tasks: " << stats.initial_low_level_task_count()
      << std::endl;
  out << "    replan_tasks_assigned: "
      << stats.low_level_replan_task_assigned_count() << std::endl;
  out << "    search_batches: " << stats.low_level_search_batch_count()
      << std::endl;
  out << "    replan_tasks_completed: "
      << stats.low_level_replan_task_completed_count() << std::endl;
  out << "    replan_tasks_succeeded: "
      << stats.low_level_replan_task_succeeded_count() << std::endl;
  out << "    replan_tasks_infeasible: "
      << stats.low_level_replan_task_infeasible_count() << std::endl;
  out << "    replan_node_pool_entries_total: "
      << stats.low_level_replan_node_count() << std::endl;
  out << "    replan_node_pool_entries_max: "
      << stats.low_level_replan_node_count_max() << std::endl;
  out << "  resource_usage:" << std::endl;
  out << "    high_level_nodes_materialized: "
      << stats.high_level_node_pool_size() << std::endl;
  out << "    agent_constraint_ranges_materialized: "
      << stats.agent_constraint_range_pool_size() << std::endl;
  out << "    agent_path_ranges_materialized: "
      << stats.agent_path_pool_size() << std::endl;
  out << "    vertex_constraints_materialized: "
      << stats.vertex_constraint_pool_size() << std::endl;
  out << "    edge_constraints_materialized: "
      << stats.edge_constraint_pool_size() << std::endl;
  out << "    corridor_constraints_materialized: "
      << stats.corridor_constraint_pool_size() << std::endl;
  out << "    corridor_constraint_self_test_passed: "
      << (stats.corridor_constraint_self_test_passed() ? "true" : "false")
      << std::endl;
  const GACBSCorridorTopologyStats& corridor_topology =
      stats.gacbs_corridor_topology_stats();
  out << "  static_map:" << std::endl;
  out << "    corridor_count: " << corridor_topology.corridor_count
      << std::endl;
  out << "    corridor_interior_cells: "
      << corridor_topology.interior_cell_count << std::endl;
  out << "    corridor_max_length: " << corridor_topology.max_length
      << std::endl;
  const auto& corridor_samples = stats.corridor_reasoning_samples();
  out << "  corridor_reasoning_samples:" << std::endl;
  out << "    accepted_count: " << corridor_samples.size() << std::endl;
  out << "    records:" << std::endl;
  for (const auto& sample : corridor_samples) {
    out << "      - parent_node_id: " << sample.parent_node_id << std::endl;
    out << "        corridor_id: " << sample.corridor_id << std::endl;
    out << "        corridor_length: " << sample.corridor_length
        << std::endl;
    out << "        agents: [" << sample.agent[0] << ", "
        << sample.agent[1] << "]" << std::endl;
    out << "        entry_times: [" << sample.entry_time[0] << ", "
        << sample.entry_time[1] << "]" << std::endl;
    out << "        exit_times: [" << sample.exit_time[0] << ", "
        << sample.exit_time[1] << "]" << std::endl;
    out << "        earliest_arrivals: [" << sample.earliest_arrival[0]
        << ", " << sample.earliest_arrival[1] << "]" << std::endl;
    out << "        bypass_arrivals: [" << sample.bypass_arrival[0] << ", "
        << sample.bypass_arrival[1] << "]" << std::endl;
    out << "        safe_range_ends: [" << sample.range_end[0] << ", "
        << sample.range_end[1] << "]" << std::endl;
  }
  const std::uint64_t audited_node_count =
      stats.high_level_state_audit_total_node_count();
  const double duplicate_ratio = audited_node_count == 0 ? 0.0 :
      static_cast<double>(stats.high_level_state_audit_exact_duplicate_count()) /
          audited_node_count;
  const double mean_constraint_atom_count = audited_node_count == 0 ? 0.0 :
      static_cast<double>(stats.high_level_state_audit_constraint_atom_sum()) /
          audited_node_count;
  out << "  state_audit:" << std::endl;
  out << "    total_materialized_nodes: " << audited_node_count << std::endl;
  out << "    exact_unique_constraint_states: "
      << stats.high_level_state_audit_unique_state_count() << std::endl;
  out << "    exact_duplicate_nodes: "
      << stats.high_level_state_audit_exact_duplicate_count() << std::endl;
  out << "    exact_duplicate_ratio: " << duplicate_ratio << std::endl;
  out << "    dual_hash_candidate_groups: "
      << stats.high_level_state_audit_signature_candidate_group_count()
      << std::endl;
  out << "    dual_hash_collision_groups: "
      << stats.high_level_state_audit_fingerprint_collision_group_count()
      << std::endl;
  out << "    dual_hash_collision_nodes: "
      << stats.high_level_state_audit_fingerprint_collision_node_count()
      << std::endl;
  out << "    exact_compare_pairs: "
      << stats.high_level_state_audit_exact_compare_pair_count() << std::endl;
  out << "    constraint_atoms_sum: "
      << stats.high_level_state_audit_constraint_atom_sum() << std::endl;
  out << "    constraint_atoms_max: "
      << stats.high_level_state_audit_constraint_atom_max() << std::endl;
  out << "    constraint_atoms_mean: " << mean_constraint_atom_count
      << std::endl;
  out << "    self_comparison_passed: "
      << (stats.high_level_state_audit_self_check_passed() ? "true" : "false")
      << std::endl;
  out << "    distinct_state_check_performed: "
      << (stats.high_level_state_audit_distinct_check_performed() ? "true" :
          "false")
      << std::endl;
  out << "    distinct_state_check_passed: "
      << (stats.high_level_state_audit_distinct_check_passed() ? "true" :
          "false")
      << std::endl;
  const HighLevelConflictImpactAudit& impact_audit =
      stats.high_level_conflict_impact_audit();
  out << "  conflict_impact_audit:" << std::endl;
  out << "    split_pairs_started: " << impact_audit.split_pairs_started
      << std::endl;
  out << "    split_pairs_completed: " << impact_audit.split_pairs_completed
      << std::endl;
  out << "    split_pairs_incomplete: "
      << impact_audit.split_pairs_incomplete << std::endl;
  out << "    child_results_observed: "
      << impact_audit.child_results_observed << std::endl;
  out << "    feasible_children: " << impact_audit.feasible_children
      << std::endl;
  out << "    infeasible_children: " << impact_audit.infeasible_children
      << std::endl;
  out << "    cost_increase_children: "
      << impact_audit.cost_increase_children << std::endl;
  out << "    cost_unchanged_children: "
      << impact_audit.cost_unchanged_children << std::endl;
  out << "    cost_decrease_children: "
      << impact_audit.cost_decrease_children << std::endl;
  out << "    cardinal_conflicts: " << impact_audit.cardinal_conflicts
      << std::endl;
  out << "    semi_cardinal_conflicts: "
      << impact_audit.semi_cardinal_conflicts << std::endl;
  out << "    non_cardinal_conflicts: " << impact_audit.non_cardinal_conflicts
      << std::endl;
  out << "    vertex_cardinal_conflicts: "
      << impact_audit.vertex_cardinal_conflicts << std::endl;
  out << "    vertex_semi_cardinal_conflicts: "
      << impact_audit.vertex_semi_cardinal_conflicts << std::endl;
  out << "    vertex_non_cardinal_conflicts: "
      << impact_audit.vertex_non_cardinal_conflicts << std::endl;
  out << "    edge_cardinal_conflicts: "
      << impact_audit.edge_cardinal_conflicts << std::endl;
  out << "    edge_semi_cardinal_conflicts: "
      << impact_audit.edge_semi_cardinal_conflicts << std::endl;
  out << "    edge_non_cardinal_conflicts: "
      << impact_audit.edge_non_cardinal_conflicts << std::endl;
  out << "    corridor_cardinal_conflicts: "
      << impact_audit.corridor_cardinal_conflicts << std::endl;
  out << "    corridor_semi_cardinal_conflicts: "
      << impact_audit.corridor_semi_cardinal_conflicts << std::endl;
  out << "    corridor_non_cardinal_conflicts: "
      << impact_audit.corridor_non_cardinal_conflicts << std::endl;
  out << "    parent_cost_mismatch_results: "
      << impact_audit.parent_cost_mismatch_results << std::endl;
  out << "    duplicate_child_results: "
      << impact_audit.duplicate_child_results << std::endl;
  out << "    invalid_child_index_results: "
      << impact_audit.invalid_child_index_results << std::endl;
  out << "    orphan_child_results: " << impact_audit.orphan_child_results
      << std::endl;
  const std::vector<HighLevelConflictImpactSample>& impact_samples =
      stats.high_level_conflict_impact_samples();
  out << "  conflict_impact_samples:" << std::endl;
  out << "    completed_pair_count: " << impact_samples.size() << std::endl;
  out << "    records:" << std::endl;
  for (const HighLevelConflictImpactSample& sample : impact_samples) {
    out << "      - parent_node_id: " << sample.parent_node_id << std::endl;
    out << "        parent_cost: " << sample.parent_cost << std::endl;
    out << "        conflict_time: " << sample.conflict_time << std::endl;
    out << "        conflict_type: "
        << (sample.is_corridor_conflict
                ? "corridor"
                : (sample.is_vertex_conflict ? "vertex" : "edge"))
        << std::endl;
    out << "        child0_has_path: "
        << (sample.child_has_path[0] ? "true" : "false") << std::endl;
    out << "        child0_cost: " << sample.child_cost[0] << std::endl;
    out << "        child1_has_path: "
        << (sample.child_has_path[1] ? "true" : "false") << std::endl;
    out << "        child1_cost: " << sample.child_cost[1] << std::endl;
    out << "        impact_class: "
        << ConflictImpactClassName(sample.impact_class) << std::endl;
  }
  return true;
}

int main(int argc, char* argv[]) {
  // GPUMemoryLimitSetting();

  namespace po = boost::program_options;
  po::options_description desc("Allowed options");
  std::string inputFile;
  std::string outputFile;
  std::string gacbs_diagnostics_file;
  std::string alg_name = "gacbs";
  unsigned long long gacbs_seed = 1ULL;
  double gacbs_time_limit = -1.0;
  int gacbs_corridor_top_k = 4;
  std::string gacbs_corridor_topk_policy = "adaptive";
  float suboptimality = 1.5f;
  size_t max_task_assignments = 1000000000u;
  std::string cbsh2_heuristics;
  std::string cbsh2_rectangle;
  std::string cbsh2_corridor;
  bool cbsh2_sipp = false;
  bool cbsh2_prioritize_conflicts = true;
  bool cbsh2_bypass = true;
  bool cbsh2_disjoint_splitting = false;
  bool cbsh2_mutex_reasoning = false;
  bool cbsh2_target_reasoning = true;
  double cbsh2_time_limit = -1.0;
  int cbsh2_node_limit = -1;
  int cbsh2_screen = -1;
  int cbsh2_restarts = -1;
  desc.add_options()("help", "produce help message")(
      "input,i", po::value<std::string>(&inputFile)->required(),
      "input file (YAML)")("output,o",
                           po::value<std::string>(&outputFile)->required(),
                           "output file (YAML)")(
      "gacbs-diagnostics", po::value<std::string>(&gacbs_diagnostics_file),
      "write GACBS baseline diagnostics to this YAML file")(
      "gacbs-seed", po::value<unsigned long long>(&gacbs_seed)
                        ->default_value(1ULL),
      "fixed GACBS random seed for reproducible runs")(
      "gacbs-time-limit", po::value<double>(&gacbs_time_limit),
      "GACBS soft time limit in seconds; checked between GPU batches")(
      "gacbs-corridor-top-k",
      po::value<int>(&gacbs_corridor_top_k)->default_value(4),
      "number of same-PC-class corridor candidates validated in parallel "
      "(1-16; gacbs_pc_corridor_topk only)")(
      "gacbs-corridor-topk-policy",
      po::value<std::string>(&gacbs_corridor_topk_policy)
          ->default_value("adaptive"),
      "corridor Top-K truncation policy: fixed or adaptive "
      "(gacbs_pc_corridor_topk only)")(
      "algorithm,a", po::value<std::string>(&alg_name)->default_value("gacbs"),
      "algorithm: gacbs, gacbs_pc_screen, gacbs_pc, gacbs_corridor_screen, "
      "gacbs_corridor[_experimental], gacbs_pc_corridor[_experimental], "
      "gacbs_pc_corridor_joint[_experimental], "
      "gacbs_corridor_verified, gacbs_pc_corridor_verified, "
      "gacbs_pc_corridor_topk, gacbs_pc_corridor_topk_experimental, cbs, "
      "ecbs, cbs_ta, ecbs_ta, sipp, cpu_cbs, cbsh2, cbsh2_sipp, "
      "cbsh2_basic")(
      "suboptimality,w", po::value<float>(&suboptimality)->default_value(1.5f),
      "suboptimality bound for ECBS/ECBS-TA")(
      "max-task-assignments", po::value<size_t>(&max_task_assignments)
                                  ->default_value(1000000000u),
      "maximum task assignments for CBS-TA/ECBS-TA")(
      "cbsh2-heuristics", po::value<std::string>(&cbsh2_heuristics),
      "CBSH2 high-level heuristic: Zero, CG, DG, WDG")(
      "cbsh2-rectangle", po::value<std::string>(&cbsh2_rectangle),
      "CBSH2 rectangle reasoning: None, R, RM, GR, Disjoint")(
      "cbsh2-corridor", po::value<std::string>(&cbsh2_corridor),
      "CBSH2 corridor reasoning: None, C, PC, STC, GC, Disjoint")(
      "cbsh2-sipp", po::value<bool>(&cbsh2_sipp)->implicit_value(true),
      "CBSH2 use SIPP low-level search: true/false")(
      "cbsh2-prioritize-conflicts",
      po::value<bool>(&cbsh2_prioritize_conflicts)->implicit_value(true),
      "CBSH2 prioritize conflicts: true/false")(
      "cbsh2-bypass", po::value<bool>(&cbsh2_bypass)->implicit_value(true),
      "CBSH2 bypass: true/false")(
      "cbsh2-disjoint-splitting",
      po::value<bool>(&cbsh2_disjoint_splitting)->implicit_value(true),
      "CBSH2 disjoint splitting: true/false")(
      "cbsh2-mutex-reasoning",
      po::value<bool>(&cbsh2_mutex_reasoning)->implicit_value(true),
      "CBSH2 mutex reasoning: true/false")(
      "cbsh2-target-reasoning",
      po::value<bool>(&cbsh2_target_reasoning)->implicit_value(true),
      "CBSH2 target reasoning: true/false")(
      "cbsh2-time-limit", po::value<double>(&cbsh2_time_limit),
      "CBSH2 internal time limit in seconds")(
      "cbsh2-node-limit", po::value<int>(&cbsh2_node_limit),
      "CBSH2 high-level node limit")(
      "cbsh2-screen", po::value<int>(&cbsh2_screen),
      "CBSH2 screen option: 0 none, 1 results, 2 verbose")(
      "cbsh2-restarts", po::value<int>(&cbsh2_restarts),
      "CBSH2 random restart count");

  po::variables_map vm;
  try {
    po::store(po::parse_command_line(argc, argv, desc), vm);
    if (vm.count("help") != 0u) {
      std::cout << desc << "\n";
      return 0;
    }
    po::notify(vm);
  } catch (po::error& e) {
    std::cerr << e.what() << std::endl << std::endl;
    std::cerr << desc << std::endl;
    return 1;
  }

  if (suboptimality < 1.0f) {
    std::cerr << "suboptimality must be >= 1.0" << std::endl;
    return 1;
  }
  if (!gacbs_diagnostics_file.empty() &&
      gacbs_diagnostics_file == outputFile) {
    std::cerr << "gacbs-diagnostics must not overwrite the solution output"
              << std::endl;
    return 1;
  }
  if (vm.count("gacbs-time-limit") != 0u && gacbs_time_limit <= 0.0) {
    std::cerr << "gacbs-time-limit must be > 0" << std::endl;
    return 1;
  }
  if (gacbs_corridor_top_k < 1 ||
      gacbs_corridor_top_k > kMaximumGACBSCorridorTopK) {
    std::cerr << "gacbs-corridor-top-k must be between 1 and "
              << kMaximumGACBSCorridorTopK << std::endl;
    return 1;
  }
  if (!ValidateChoice("gacbs-corridor-topk-policy",
                      gacbs_corridor_topk_policy,
                      {"fixed", "adaptive"})) {
    return 1;
  }

  std::string normalized_algorithm = alg_name;
  std::transform(normalized_algorithm.begin(), normalized_algorithm.end(),
                 normalized_algorithm.begin(),
                 [](unsigned char c) { return std::tolower(c); });
  std::replace(normalized_algorithm.begin(), normalized_algorithm.end(),
               '-', '_');
  const bool is_topk_algorithm =
      normalized_algorithm == "gacbs_pc_corridor_topk" ||
      normalized_algorithm == "gpu_cbs_pc_corridor_topk" ||
      normalized_algorithm == "gacbs_topk" ||
      normalized_algorithm == "gacbs_pc_corridor_topk_experimental" ||
      normalized_algorithm == "gpu_cbs_pc_corridor_topk_experimental" ||
      normalized_algorithm == "gacbs_topk_experimental";
  const bool topk_policy_was_explicit =
      vm.count("gacbs-corridor-topk-policy") != 0u &&
      !vm["gacbs-corridor-topk-policy"].defaulted();
  if (topk_policy_was_explicit && !is_topk_algorithm) {
    std::cerr << "--gacbs-corridor-topk-policy requires algorithm "
                 "gacbs_pc_corridor_topk[_experimental]"
              << std::endl;
    return 1;
  }
  const gpu_cbs::CorridorTopKPolicy corridor_topk_policy =
      gacbs_corridor_topk_policy == "fixed"
          ? gpu_cbs::CorridorTopKPolicy::kFixed
          : gpu_cbs::CorridorTopKPolicy::kAdaptive;

  if (vm.count("cbsh2-heuristics") != 0u &&
      !ValidateChoice("cbsh2-heuristics", cbsh2_heuristics,
                      {"Zero", "CG", "DG", "WDG"})) {
    return 1;
  }
  if (vm.count("cbsh2-rectangle") != 0u &&
      !ValidateChoice("cbsh2-rectangle", cbsh2_rectangle,
                      {"None", "R", "RM", "GR", "Disjoint"})) {
    return 1;
  }
  if (vm.count("cbsh2-corridor") != 0u &&
      !ValidateChoice("cbsh2-corridor", cbsh2_corridor,
                      {"None", "C", "PC", "STC", "GC", "Disjoint"})) {
    return 1;
  }
  if (vm.count("cbsh2-time-limit") != 0u && cbsh2_time_limit <= 0.0) {
    std::cerr << "cbsh2-time-limit must be > 0" << std::endl;
    return 1;
  }
  if (vm.count("cbsh2-node-limit") != 0u && cbsh2_node_limit <= 0) {
    std::cerr << "cbsh2-node-limit must be > 0" << std::endl;
    return 1;
  }
  if (vm.count("cbsh2-screen") != 0u &&
      (cbsh2_screen < 0 || cbsh2_screen > 2)) {
    std::cerr << "cbsh2-screen must be 0, 1, or 2" << std::endl;
    return 1;
  }
  if (vm.count("cbsh2-restarts") != 0u && cbsh2_restarts <= 0) {
    std::cerr << "cbsh2-restarts must be > 0" << std::endl;
    return 1;
  }

  cbsh2_adapter::RuntimeOptions cbsh2_options;
  if (vm.count("cbsh2-heuristics") != 0u) {
    cbsh2_options.heuristics = cbsh2_heuristics;
  }
  if (vm.count("cbsh2-rectangle") != 0u) {
    cbsh2_options.rectangle_reasoning = cbsh2_rectangle;
  }
  if (vm.count("cbsh2-corridor") != 0u) {
    cbsh2_options.corridor_reasoning = cbsh2_corridor;
  }
  if (vm.count("cbsh2-sipp") != 0u) {
    cbsh2_options.use_sipp = cbsh2_sipp ? 1 : 0;
  }
  if (vm.count("cbsh2-prioritize-conflicts") != 0u) {
    cbsh2_options.prioritize_conflicts =
        cbsh2_prioritize_conflicts ? 1 : 0;
  }
  if (vm.count("cbsh2-bypass") != 0u) {
    cbsh2_options.bypass = cbsh2_bypass ? 1 : 0;
  }
  if (vm.count("cbsh2-disjoint-splitting") != 0u) {
    cbsh2_options.disjoint_splitting = cbsh2_disjoint_splitting ? 1 : 0;
  }
  if (vm.count("cbsh2-mutex-reasoning") != 0u) {
    cbsh2_options.mutex_reasoning = cbsh2_mutex_reasoning ? 1 : 0;
  }
  if (vm.count("cbsh2-target-reasoning") != 0u) {
    cbsh2_options.target_reasoning = cbsh2_target_reasoning ? 1 : 0;
  }
  if (vm.count("cbsh2-time-limit") != 0u) {
    cbsh2_options.time_limit = cbsh2_time_limit;
  }
  if (vm.count("cbsh2-node-limit") != 0u) {
    cbsh2_options.node_limit = cbsh2_node_limit;
  }
  if (vm.count("cbsh2-screen") != 0u) {
    cbsh2_options.screen = cbsh2_screen;
  }
  if (vm.count("cbsh2-restarts") != 0u) {
    cbsh2_options.restarts = cbsh2_restarts;
  }

  YAML::Node config = YAML::LoadFile(inputFile);
  std::cout << "load success" << std::endl;
  std::vector<Location> obstacles;
  std::vector<Agent> agents;

  const auto& dim = config["map"]["dimensions"];
  int dimx = dim[0].as<int>();
  int dimy = dim[1].as<int>();
  for (const auto& node : config["map"]["obstacles"]) {
    obstacles.emplace_back(Location(node[0].as<int>(), node[1].as<int>()));
  }
  for (const auto& node : config["agents"]) {
    const auto& agent_name = node["name"];
    const auto& start = node["start"];
    const auto& goal = node["goal"];

    auto start_loc = Location(start[0].as<int>(), start[1].as<int>());
    Location goal_loc(0, 0);
    std::vector<Location> potential_goals;
    if (goal) {
      goal_loc = Location(goal[0].as<int>(), goal[1].as<int>());
    }
    if (node["potentialGoals"]) {
      for (const auto& item : node["potentialGoals"]) {
        potential_goals.emplace_back(item[0].as<int>(), item[1].as<int>());
      }
    }
    if (!goal && !potential_goals.empty()) {
      goal_loc = potential_goals.front();
    }
    if (!goal && potential_goals.empty()) {
      std::cerr << "Agent " << agent_name.as<std::string>()
                << " has neither goal nor potentialGoals." << std::endl;
      return 1;
    }
    if (potential_goals.empty()) {
      potential_goals.push_back(goal_loc);
    }
    agents.emplace_back(Agent(agent_name.as<std::string>(), agents.size(),
                              start_loc, goal_loc));
    agents.back().potential_goals = potential_goals;
  }

  const Environment env(dimx, dimy, obstacles);
  Solver solver(env, alg_name, suboptimality, max_task_assignments,
                cbsh2_options, !gacbs_diagnostics_file.empty(), gacbs_seed,
                gacbs_time_limit, gacbs_corridor_top_k,
                corridor_topk_policy);
  if (!solver.init_succ()) {
    std::cerr << "Unknown algorithm: " << alg_name
              << ". Supported algorithms: gacbs, gacbs_pc_screen, gacbs_pc, "
                 "gacbs_corridor_screen, gacbs_corridor, "
                 "gacbs_corridor_experimental, gacbs_pc_corridor, "
                 "gacbs_pc_corridor_experimental, gacbs_pc_corridor_joint, "
                 "gacbs_pc_corridor_joint_experimental, "
                 "gacbs_corridor_verified, gacbs_pc_corridor_verified, "
                 "gacbs_pc_corridor_topk, "
                 "gacbs_pc_corridor_topk_experimental, cbs, ecbs, "
                 "cbs_ta, ecbs_ta, sipp, cpu_cbs, cbsh2, cbsh2_sipp, "
                 "cbsh2_basic"
              << std::endl;
    return 1;
  }
  alg_name = solver.algorithm_name();
  const bool is_gacbs =
      alg_name == "GACBS" || alg_name == "GACBS-PC-Screen" ||
      alg_name == "GACBS-PC" ||
      alg_name == "GACBS-Corridor-Screen" ||
      alg_name == "GACBS-Corridor" ||
      alg_name == "GACBS-Corridor-Experimental" ||
      alg_name == "GACBS-PC-Corridor" ||
      alg_name == "GACBS-PC-Corridor-Experimental" ||
      alg_name == "GACBS-PC-Corridor-Joint" ||
      alg_name == "GACBS-PC-Corridor-Joint-Experimental" ||
      alg_name == "GACBS-Corridor-Verified" ||
      alg_name == "GACBS-PC-Corridor-Verified" ||
      alg_name == "GACBS-PC-Corridor-TopK" ||
      alg_name == "GACBS-PC-Corridor-TopK-Experimental";
  if (!gacbs_diagnostics_file.empty() && !is_gacbs) {
    std::cerr << "--gacbs-diagnostics requires algorithm gacbs, "
                 "gacbs_pc_screen, gacbs_pc, gacbs_corridor_screen, "
                 "gacbs_corridor, gacbs_pc_corridor, or "
                 "gacbs_pc_corridor_joint, gacbs_corridor_verified, "
                 "gacbs_pc_corridor_verified, gacbs_pc_corridor_topk, or "
                 "gacbs_pc_corridor_topk_experimental"
              << std::endl;
    return 1;
  }
  const bool gacbs_seed_was_explicit =
      vm.count("gacbs-seed") != 0u && !vm["gacbs-seed"].defaulted();
  if (!is_gacbs &&
      (gacbs_seed_was_explicit || vm.count("gacbs-time-limit") != 0u)) {
    std::cerr << "--gacbs-seed and --gacbs-time-limit require algorithm "
                 "gacbs, gacbs_pc_screen, gacbs_pc, "
                 "gacbs_corridor_screen, gacbs_corridor, "
                 "gacbs_pc_corridor, gacbs_pc_corridor_joint, "
                 "gacbs_corridor_verified, gacbs_pc_corridor_verified, or "
                 "gacbs_pc_corridor_topk[_experimental]"
              << std::endl;
    return 1;
  }
  std::cout << "algorithm: " << alg_name << std::endl;

  std::vector<std::vector<Location>> solutions;
  Timer timer;
  bool success = solver.Solve(agents, &solutions);
  timer.Stop();
  Conflict tmp_conflict;
  if (Utils::GetFirstConflict(solutions, &tmp_conflict)) {
    std::cout << "Find conflict in the solutions, check the code." << std::endl;
    if (tmp_conflict.type == Conflict::Type::Vertex) {
      printf("vertex_conflict: Agent %d and %d conflict at (%d, %d, %d)\n",
             static_cast<int>(tmp_conflict.agent1),
             static_cast<int>(tmp_conflict.agent2), tmp_conflict.time,
             tmp_conflict.x1, tmp_conflict.y1);

    } else {
      printf(
          "edge_conflict: Agent %d and %d conflict at (%d, %d, %d, %d, %d)\n",
          static_cast<int>(tmp_conflict.agent1),
          static_cast<int>(tmp_conflict.agent2), tmp_conflict.time,
          tmp_conflict.x1, tmp_conflict.y1, tmp_conflict.x2, tmp_conflict.y2);
    }
    success = false;
  }
  int final_cost = -1;
  int final_makespan = -1;
  if (success) {
    std::cout << "Planning successful! " << std::endl;
    final_cost = 0;
    final_makespan = 0;
    for (const auto& s : solutions) {
      final_cost += Utils::GetCost(s);
      final_makespan = std::max<int>(final_makespan, Utils::GetCost(s));
    }

    std::ofstream out(outputFile);
    out << "method: " << alg_name << std::endl;
    if (is_gacbs) {
      out << "grid_dim: " << GRID_DIM << std::endl;
      out << "block_dim: " << BLOCK_DIM << std::endl;
    }
    if (alg_name == "ECBS" || alg_name == "ECBS-TA") {
      out << "suboptimality: " << suboptimality << std::endl;
    }
    if (alg_name == "CBS-TA" || alg_name == "ECBS-TA") {
      out << "max_task_assignments: " << max_task_assignments << std::endl;
    }
    out << "statistics:" << std::endl;
    out << "  cost: " << final_cost << std::endl;
    out << "  makespan: " << final_makespan << std::endl;
    out << "  runtime: " << timer.ElapsedSeconds() << std::endl;
    if (is_gacbs || alg_name == "CPUCBS") {
      out << "  Part1: " << Statistics::GetInstance().initialize_time()
          << std::endl;
      out << "  Part2: " << Statistics::GetInstance().conflict_time()
          << std::endl;
      out << "  Part3: "
          << Statistics::GetInstance().low_level_search_time() << std::endl;
    }

    out << "schedule:" << std::endl;
    for (size_t a = 0; a < solutions.size(); ++a) {
      out << "  " << agents[a].agent_name << ":" << std::endl;
      for (int t = 0; t < final_makespan+1; t++) {
        int id = std::min(static_cast<int>(solutions[a].size() - 1),
                          static_cast<int>(t));
        out << "    - x: " << solutions[a][id].x << std::endl
            << "      y: " << solutions[a][id].y << std::endl
            << "      t: " << t << std::endl;
      }
    }
  } else {
    std::cout << "Planning NOT successful!" << std::endl;
  }
  if (is_gacbs && !gacbs_diagnostics_file.empty() &&
      !WriteGacbsDiagnostics(gacbs_diagnostics_file, success,
                             timer.ElapsedSeconds(), final_cost,
                             final_makespan, alg_name, gacbs_seed,
                             gacbs_time_limit)) {
    return 1;
  }
  // cudaDeviceReset();
  return 0;
}
