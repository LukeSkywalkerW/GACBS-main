#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct HighLevelConflictImpactAudit {
  std::uint64_t split_pairs_started = 0;
  std::uint64_t split_pairs_completed = 0;
  std::uint64_t split_pairs_incomplete = 0;
  std::uint64_t child_results_observed = 0;
  std::uint64_t feasible_children = 0;
  std::uint64_t infeasible_children = 0;
  std::uint64_t cost_increase_children = 0;
  std::uint64_t cost_unchanged_children = 0;
  std::uint64_t cost_decrease_children = 0;
  std::uint64_t cardinal_conflicts = 0;
  std::uint64_t semi_cardinal_conflicts = 0;
  std::uint64_t non_cardinal_conflicts = 0;
  std::uint64_t vertex_cardinal_conflicts = 0;
  std::uint64_t vertex_semi_cardinal_conflicts = 0;
  std::uint64_t vertex_non_cardinal_conflicts = 0;
  std::uint64_t edge_cardinal_conflicts = 0;
  std::uint64_t edge_semi_cardinal_conflicts = 0;
  std::uint64_t edge_non_cardinal_conflicts = 0;
  std::uint64_t corridor_cardinal_conflicts = 0;
  std::uint64_t corridor_semi_cardinal_conflicts = 0;
  std::uint64_t corridor_non_cardinal_conflicts = 0;
  std::uint64_t parent_cost_mismatch_results = 0;
  std::uint64_t duplicate_child_results = 0;
  std::uint64_t invalid_child_index_results = 0;
  std::uint64_t orphan_child_results = 0;
};

enum class HighLevelConflictImpactClass : unsigned char {
  kCardinal,
  kSemiCardinal,
  kNonCardinal,
};

// One completed CBS split. Diagnostics retain these labels so later pruning
// experiments can relate cheap conflict features to their realized impact.
struct HighLevelConflictImpactSample {
  int parent_node_id = -1;
  int parent_cost = -1;
  int conflict_time = -1;
  bool is_vertex_conflict = false;
  bool is_corridor_conflict = false;
  bool child_has_path[2] = {false, false};
  int child_cost[2] = {-1, -1};
  HighLevelConflictImpactClass impact_class =
      HighLevelConflictImpactClass::kNonCardinal;
};

struct GACBSCorridorTopologyStats {
  std::uint64_t corridor_count = 0;
  std::uint64_t interior_cell_count = 0;
  std::uint64_t max_length = 0;
};

struct GACBSCorridorReasoningSample {
  int parent_node_id = -1;
  int corridor_id = -1;
  int corridor_length = 0;
  int agent[2] = {-1, -1};
  int entry_time[2] = {-1, -1};
  int exit_time[2] = {-1, -1};
  int earliest_arrival[2] = {-1, -1};
  int bypass_arrival[2] = {-1, -1};
  int range_end[2] = {-1, -1};
};

struct GACBSConflictCandidateEnumeration {
  bool enabled = false;
  bool prioritization_enabled = false;
  bool joint_selection_enabled = false;
  bool corridor_topk_enabled = false;
  bool legacy_gacbs_baseline = false;
  bool baseline_feature_flags_clear = false;
  std::string corridor_topk_policy = "none";
  int corridor_topk_requested = 0;
  std::uint64_t pool_capacity = 0;
  std::uint64_t enumeration_runs = 0;
  std::uint64_t candidates_total = 0;
  std::uint64_t vertex_candidates = 0;
  std::uint64_t edge_candidates = 0;
  std::uint64_t nodes_with_zero_candidates = 0;
  std::uint64_t nodes_with_one_candidate = 0;
  std::uint64_t nodes_with_multiple_candidates = 0;
  std::uint64_t candidates_per_node_max = 0;
  std::uint64_t overflow_nodes = 0;
  std::uint64_t dropped_candidates = 0;
  std::uint64_t selected_candidate_checks = 0;
  std::uint64_t selected_candidate_present = 0;
  std::uint64_t candidates_before_selected_priority = 0;
  std::uint64_t candidates_at_selected_priority = 0;
  std::uint64_t candidates_after_selected_priority = 0;
  std::uint64_t selected_at_earliest_priority = 0;
  std::uint64_t nodes_with_selected_priority_ties = 0;
  std::uint64_t selected_first_in_priority_tie = 0;
  std::uint64_t selected_deterministic_rank_sum = 0;
  std::uint64_t selected_deterministic_rank_max = 0;
  std::uint64_t selected_priority_rank_sum = 0;
  std::uint64_t selected_priority_rank_max = 0;
  std::uint64_t selected_priority_tie_size_sum = 0;
  std::uint64_t selected_priority_tie_size_max = 0;
  std::uint64_t selected_rank_bucket_1 = 0;
  std::uint64_t selected_rank_bucket_2_to_4 = 0;
  std::uint64_t selected_rank_bucket_5_to_8 = 0;
  std::uint64_t selected_rank_bucket_9_plus = 0;
  std::uint64_t same_cost_probe_tasks_expected = 0;
  std::uint64_t same_cost_probe_tasks_materialized = 0;
  std::uint64_t same_cost_probe_tasks_dropped = 0;
  std::uint64_t same_cost_probe_task_validation_errors = 0;
  std::uint64_t same_cost_probe_tasks_executed = 0;
  std::uint64_t same_cost_probe_equal_cost_paths = 0;
  std::uint64_t same_cost_probe_no_equal_cost_paths = 0;
  std::uint64_t same_cost_probe_invalid_tasks = 0;
  std::uint64_t same_cost_probe_classified_candidates = 0;
  std::uint64_t same_cost_probe_cardinal_candidates = 0;
  std::uint64_t same_cost_probe_semi_cardinal_candidates = 0;
  std::uint64_t same_cost_probe_non_cardinal_candidates = 0;
  std::uint64_t pc_selection_decisions = 0;
  std::uint64_t pc_selection_applied = 0;
  std::uint64_t pc_selection_differs_from_original = 0;
  std::uint64_t pc_class_upgrades = 0;
  std::uint64_t pc_upgrades_to_cardinal = 0;
  std::uint64_t original_selected_cardinal = 0;
  std::uint64_t original_selected_semi_cardinal = 0;
  std::uint64_t original_selected_non_cardinal = 0;
  std::uint64_t best_candidate_cardinal = 0;
  std::uint64_t best_candidate_semi_cardinal = 0;
  std::uint64_t best_candidate_non_cardinal = 0;
  std::uint64_t joint_nodes_evaluated = 0;
  std::uint64_t joint_geometric_candidates = 0;
  std::uint64_t joint_nodes_with_geometric_candidates = 0;
  std::uint64_t joint_geometric_cardinal_candidates = 0;
  std::uint64_t joint_geometric_semi_cardinal_candidates = 0;
  std::uint64_t joint_geometric_non_cardinal_candidates = 0;
  std::uint64_t joint_selection_decisions = 0;
  std::uint64_t joint_selection_applied = 0;
  std::uint64_t joint_selection_differs_from_pc = 0;
  std::uint64_t joint_selected_geometric_candidates = 0;
  std::uint64_t joint_selected_geometry_validations = 0;
  std::uint64_t joint_selected_safe_interval_candidates = 0;
  std::uint64_t joint_selected_corridor_accepted = 0;
  std::uint64_t joint_selected_geometry_standard_fallbacks = 0;
  std::uint64_t joint_selected_cardinal = 0;
  std::uint64_t joint_selected_semi_cardinal = 0;
  std::uint64_t joint_selected_non_cardinal = 0;
  std::uint64_t corridor_topk_nodes_evaluated = 0;
  std::uint64_t corridor_topk_candidates_ranked = 0;
  std::uint64_t corridor_topk_candidates_selected = 0;
  std::uint64_t corridor_topk_adaptive_candidates_skipped = 0;
  std::uint64_t corridor_topk_adaptive_nodes_truncated = 0;
  std::uint64_t corridor_topk_budget_candidates_skipped = 0;
  std::uint64_t corridor_topk_budget_nodes_truncated = 0;
  std::uint64_t corridor_topk_marginal_candidates_skipped = 0;
  std::uint64_t corridor_topk_marginal_nodes_truncated = 0;
  std::uint64_t corridor_topk_effective_k_sum = 0;
  std::uint64_t corridor_topk_effective_k_max = 0;
  std::uint64_t corridor_topk_candidates_validated = 0;
  std::uint64_t corridor_topk_safe_candidates = 0;
  std::uint64_t corridor_topk_accepted_candidates = 0;
  std::uint64_t corridor_topk_nodes_with_acceptance = 0;
  std::uint64_t corridor_topk_selected_standard = 0;
  std::uint64_t corridor_topk_selected_start_inside = 0;
  std::uint64_t corridor_topk_selected_pseudo = 0;
  std::uint64_t corridor_topk_standard_fallbacks = 0;
  std::uint64_t corridor_topk_selection_differs_from_pc = 0;
  std::uint64_t corridor_topk_selected_rank_sum = 0;
  std::uint64_t corridor_topk_selected_rank_max = 0;
  std::uint64_t candidate_count_bucket_2_to_4 = 0;
  std::uint64_t candidate_count_bucket_5_to_8 = 0;
  std::uint64_t candidate_count_bucket_9_to_16 = 0;
  std::uint64_t candidate_count_bucket_17_plus = 0;
};

struct GACBSConflictCandidateSample {
  int high_level_node_id = -1;
  int selected_conflict_time = -1;
  bool selected_is_vertex_conflict = false;
  std::uint64_t candidate_count = 0;
  std::uint64_t stored_count = 0;
  std::uint64_t vertex_count = 0;
  std::uint64_t edge_count = 0;
  bool selected_candidate_present = false;
  bool overflow = false;
  int selected_storage_index = -1;
  std::uint64_t candidates_before_selected_priority = 0;
  std::uint64_t candidates_at_selected_priority = 0;
  std::uint64_t candidates_after_selected_priority = 0;
  std::uint64_t selected_deterministic_rank = 0;
  std::uint64_t selected_priority_rank = 0;
  std::uint64_t same_cost_probe_tasks_expected = 0;
  std::uint64_t same_cost_probe_tasks_materialized = 0;
  std::uint64_t same_cost_probe_tasks_dropped = 0;
  std::uint64_t same_cost_probe_task_validation_errors = 0;
  std::uint64_t same_cost_probe_tasks_executed = 0;
  std::uint64_t same_cost_probe_classified_candidates = 0;
  std::uint64_t same_cost_probe_cardinal_candidates = 0;
  std::uint64_t same_cost_probe_semi_cardinal_candidates = 0;
  std::uint64_t same_cost_probe_non_cardinal_candidates = 0;
  int original_selected_classification = -1;
  int best_candidate_classification = -1;
  int best_candidate_time = -1;
  bool best_candidate_is_vertex = false;
  bool pc_selection_decision_valid = false;
  bool pc_selection_differs_from_original = false;
  bool pc_selection_applied = false;
  std::uint64_t joint_geometric_candidate_count = 0;
  std::uint64_t joint_geometric_cardinal_count = 0;
  std::uint64_t joint_geometric_semi_cardinal_count = 0;
  std::uint64_t joint_geometric_non_cardinal_count = 0;
  int joint_best_candidate_classification = -1;
  int joint_best_candidate_time = -1;
  bool joint_best_candidate_is_vertex = false;
  bool joint_selection_decision_valid = false;
  bool joint_selection_differs_from_pc = false;
  bool joint_selected_geometric_candidate = false;
  bool joint_selection_applied = false;
  bool joint_safe_interval_candidate = false;
  bool joint_corridor_accepted = false;
  bool joint_standard_fallback = false;
};

class Statistics {
 public:
  Statistics() { Reset(); }

  // GACBS is normally invoked once per process, but an explicit reset keeps
  // diagnostics correct when a test or embedding invokes it repeatedly.
  void Reset() {
    low_level_search_time_ = 0;
    conflict_time_ = 0;
    initialize_time_ = 0;

    initial_low_level_task_count_ = 0;
    high_level_heap_pop_count_ = 0;
    high_level_buffer_selected_count_ = 0;
    high_level_conflict_check_count_ = 0;
    high_level_conflict_free_count_ = 0;
    high_level_split_count_ = 0;
    high_level_vertex_conflict_count_ = 0;
    high_level_edge_conflict_count_ = 0;
    high_level_corridor_conflict_count_ = 0;
    corridor_reasoning_attempt_count_ = 0;
    corridor_reasoning_geometric_candidate_count_ = 0;
    corridor_reasoning_safe_interval_candidate_count_ = 0;
    corridor_reasoning_accepted_count_ = 0;
    high_level_children_created_count_ = 0;
    high_level_heap_cost_bound_clear_count_ = 0;
    high_level_buffer_cost_bound_skip_count_ = 0;
    first_conflict_time_sum_ = 0;
    first_conflict_time_max_ = 0;

    low_level_replan_task_assigned_count_ = 0;
    low_level_search_batch_count_ = 0;
    low_level_replan_task_completed_count_ = 0;
    low_level_replan_task_succeeded_count_ = 0;
    low_level_replan_task_infeasible_count_ = 0;
    low_level_replan_node_count_ = 0;
    low_level_replan_node_count_max_ = 0;

    high_level_node_pool_size_ = 0;
    agent_constraint_range_pool_size_ = 0;
    agent_path_pool_size_ = 0;
    vertex_constraint_pool_size_ = 0;
    edge_constraint_pool_size_ = 0;
    corridor_constraint_pool_size_ = 0;
    corridor_constraint_self_test_passed_ = false;
    corridor_reasoning_enabled_ = false;
    corridor_pruning_enabled_ = false;
    corridor_reasoning_samples_.clear();

    high_level_state_audit_time_ = 0;
    high_level_state_audit_total_node_count_ = 0;
    high_level_state_audit_unique_state_count_ = 0;
    high_level_state_audit_exact_duplicate_count_ = 0;
    high_level_state_audit_signature_candidate_group_count_ = 0;
    high_level_state_audit_fingerprint_collision_group_count_ = 0;
    high_level_state_audit_fingerprint_collision_node_count_ = 0;
    high_level_state_audit_exact_compare_pair_count_ = 0;
    high_level_state_audit_constraint_atom_sum_ = 0;
    high_level_state_audit_constraint_atom_max_ = 0;
    high_level_state_audit_self_check_passed_ = false;
    high_level_state_audit_distinct_check_performed_ = false;
    high_level_state_audit_distinct_check_passed_ = false;
    high_level_conflict_impact_audit_ = HighLevelConflictImpactAudit{};
    high_level_conflict_impact_samples_.clear();
    gacbs_corridor_topology_stats_ = GACBSCorridorTopologyStats{};
    gacbs_conflict_candidate_enumeration_ =
        GACBSConflictCandidateEnumeration{};
    gacbs_conflict_candidate_samples_.clear();
    gacbs_timed_out_ = false;
    gacbs_out_of_memory_ = false;
    gacbs_out_of_memory_source_ = "none";
    gacbs_out_of_memory_stage_ = "none";
  }

  void AddLowLevelSearchTime(double time) {
    low_level_search_time_+=time;
  }
  void AddConflictTime(double time) {
    conflict_time_+=time;
  }
  void AddInitlizeTime(double time) {
    initialize_time_+=time;
  }

  void SetInitialLowLevelTaskCount(std::uint64_t count) {
    initial_low_level_task_count_ = count;
  }
  void AddHighLevelHeapPop() { ++high_level_heap_pop_count_; }
  void AddHighLevelBufferNodeSelected() {
    ++high_level_buffer_selected_count_;
  }
  void AddHighLevelConflictCheck() { ++high_level_conflict_check_count_; }
  void AddHighLevelConflictFreeNode() { ++high_level_conflict_free_count_; }
  void AddHighLevelSplit(bool is_vertex_conflict, int conflict_time,
                         bool is_corridor_conflict = false) {
    ++high_level_split_count_;
    if (is_corridor_conflict) {
      ++high_level_corridor_conflict_count_;
    } else if (is_vertex_conflict) {
      ++high_level_vertex_conflict_count_;
    } else {
      ++high_level_edge_conflict_count_;
    }
    first_conflict_time_sum_ += static_cast<std::uint64_t>(conflict_time);
    if (static_cast<std::uint64_t>(conflict_time) > first_conflict_time_max_) {
      first_conflict_time_max_ = static_cast<std::uint64_t>(conflict_time);
    }
  }
  void AddCorridorReasoningAttempt(bool geometric_candidate,
                                   bool safe_interval_candidate,
                                   bool accepted) {
    ++corridor_reasoning_attempt_count_;
    if (geometric_candidate) {
      ++corridor_reasoning_geometric_candidate_count_;
    }
    if (safe_interval_candidate) {
      ++corridor_reasoning_safe_interval_candidate_count_;
    }
    if (accepted) ++corridor_reasoning_accepted_count_;
  }
  void AddCorridorReasoningBatch(
      std::uint64_t attempts,
      std::uint64_t geometric_candidates,
      std::uint64_t safe_interval_candidates,
      std::uint64_t accepted) {
    corridor_reasoning_attempt_count_ += attempts;
    corridor_reasoning_geometric_candidate_count_ +=
        geometric_candidates;
    corridor_reasoning_safe_interval_candidate_count_ +=
        safe_interval_candidates;
    corridor_reasoning_accepted_count_ += accepted;
  }
  void AddHighLevelChildrenCreated(std::uint64_t count) {
    high_level_children_created_count_ += count;
  }
  void AddHighLevelHeapCostBoundClear() {
    ++high_level_heap_cost_bound_clear_count_;
  }
  void AddHighLevelBufferCostBoundSkip() {
    ++high_level_buffer_cost_bound_skip_count_;
  }
  void AddLowLevelReplanTaskAssigned() {
    ++low_level_replan_task_assigned_count_;
  }
  void AddLowLevelSearchBatch() { ++low_level_search_batch_count_; }
  void AddLowLevelReplanTaskCompleted(bool has_path, int low_level_node_count) {
    ++low_level_replan_task_completed_count_;
    if (has_path) {
      ++low_level_replan_task_succeeded_count_;
    } else {
      ++low_level_replan_task_infeasible_count_;
    }
    const std::uint64_t node_count =
        low_level_node_count < 0 ? 0 :
        static_cast<std::uint64_t>(low_level_node_count);
    low_level_replan_node_count_ += node_count;
    if (node_count > low_level_replan_node_count_max_) {
      low_level_replan_node_count_max_ = node_count;
    }
  }
  void SetHighLevelResourceUsage(int high_level_node_pool_size,
                                 int agent_constraint_range_pool_size,
                                 int agent_path_pool_size,
                                 int vertex_constraint_pool_size,
                                 int edge_constraint_pool_size,
                                 int corridor_constraint_pool_size) {
    high_level_node_pool_size_ =
        high_level_node_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(high_level_node_pool_size);
    agent_constraint_range_pool_size_ =
        agent_constraint_range_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(agent_constraint_range_pool_size);
    agent_path_pool_size_ = agent_path_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(agent_path_pool_size);
    vertex_constraint_pool_size_ = vertex_constraint_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(vertex_constraint_pool_size);
    edge_constraint_pool_size_ = edge_constraint_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(edge_constraint_pool_size);
    corridor_constraint_pool_size_ =
        corridor_constraint_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(corridor_constraint_pool_size);
  }
  void SetHighLevelStateAudit(
      double audit_time_seconds, std::uint64_t total_node_count,
      std::uint64_t unique_state_count,
      std::uint64_t exact_duplicate_count,
      std::uint64_t signature_candidate_group_count,
      std::uint64_t fingerprint_collision_group_count,
      std::uint64_t fingerprint_collision_node_count,
      std::uint64_t exact_compare_pair_count,
      std::uint64_t constraint_atom_sum,
      std::uint64_t constraint_atom_max,
      bool self_check_passed,
      bool distinct_check_performed,
      bool distinct_check_passed) {
    high_level_state_audit_time_ = audit_time_seconds;
    high_level_state_audit_total_node_count_ = total_node_count;
    high_level_state_audit_unique_state_count_ = unique_state_count;
    high_level_state_audit_exact_duplicate_count_ = exact_duplicate_count;
    high_level_state_audit_signature_candidate_group_count_ =
        signature_candidate_group_count;
    high_level_state_audit_fingerprint_collision_group_count_ =
        fingerprint_collision_group_count;
    high_level_state_audit_fingerprint_collision_node_count_ =
        fingerprint_collision_node_count;
    high_level_state_audit_exact_compare_pair_count_ =
        exact_compare_pair_count;
    high_level_state_audit_constraint_atom_sum_ = constraint_atom_sum;
    high_level_state_audit_constraint_atom_max_ = constraint_atom_max;
    high_level_state_audit_self_check_passed_ = self_check_passed;
    high_level_state_audit_distinct_check_performed_ =
        distinct_check_performed;
    high_level_state_audit_distinct_check_passed_ = distinct_check_passed;
  }
  void SetGACBSTimedOut(bool timed_out) { gacbs_timed_out_ = timed_out; }
  void SetGACBSOutOfMemory(const char* source, const char* stage) {
    gacbs_out_of_memory_ = true;
    gacbs_out_of_memory_source_ = source;
    gacbs_out_of_memory_stage_ = stage;
  }
  void SetGACBSCorridorTopologyStats(int corridor_count,
                                     int interior_cell_count,
                                     int max_length) {
    gacbs_corridor_topology_stats_.corridor_count =
        corridor_count < 0 ? 0 : static_cast<std::uint64_t>(corridor_count);
    gacbs_corridor_topology_stats_.interior_cell_count =
        interior_cell_count < 0 ? 0 :
        static_cast<std::uint64_t>(interior_cell_count);
    gacbs_corridor_topology_stats_.max_length =
        max_length < 0 ? 0 : static_cast<std::uint64_t>(max_length);
  }
  void SetGACBSCorridorConstraintSelfTestPassed(bool passed) {
    corridor_constraint_self_test_passed_ = passed;
  }
  void SetGACBSCorridorReasoningEnabled(bool enabled) {
    corridor_reasoning_enabled_ = enabled;
  }
  void SetGACBSCorridorPruningEnabled(bool enabled) {
    corridor_pruning_enabled_ = enabled;
  }
  void AddGACBSCorridorReasoningSample(
      const GACBSCorridorReasoningSample& sample) {
    corridor_reasoning_samples_.push_back(sample);
  }
  void SetHighLevelConflictImpactAudit(
      const HighLevelConflictImpactAudit& audit) {
    high_level_conflict_impact_audit_ = audit;
  }
  void SetHighLevelConflictImpactSamples(
      const std::vector<HighLevelConflictImpactSample>& samples) {
    high_level_conflict_impact_samples_ = samples;
  }
  void SetGACBSConflictCandidateEnumerationEnabled(
      bool enabled, std::uint64_t pool_capacity,
      bool prioritization_enabled = false) {
    gacbs_conflict_candidate_enumeration_.enabled = enabled;
    gacbs_conflict_candidate_enumeration_.prioritization_enabled =
        enabled && prioritization_enabled;
    gacbs_conflict_candidate_enumeration_.pool_capacity =
        enabled ? pool_capacity : 0;
  }
  void SetGACBSJointCandidateSelectionEnabled(bool enabled) {
    gacbs_conflict_candidate_enumeration_.joint_selection_enabled =
        enabled;
  }
  void SetGACBSCorridorTopKEnabled(bool enabled, int requested,
                                   bool adaptive_policy) {
    gacbs_conflict_candidate_enumeration_.corridor_topk_enabled =
        enabled;
    gacbs_conflict_candidate_enumeration_.corridor_topk_requested =
        enabled ? requested : 0;
    gacbs_conflict_candidate_enumeration_.corridor_topk_policy =
        enabled ? (adaptive_policy ? "adaptive" : "fixed") : "none";
  }
  void SetGACBSBaselineAudit(bool legacy_gacbs_baseline,
                             bool feature_flags_clear) {
    gacbs_conflict_candidate_enumeration_.legacy_gacbs_baseline =
        legacy_gacbs_baseline;
    gacbs_conflict_candidate_enumeration_.baseline_feature_flags_clear =
        feature_flags_clear;
  }
  void AddGACBSConflictCandidateEnumeration(
      int high_level_node_id, int selected_conflict_time,
      bool selected_is_vertex_conflict, std::uint64_t candidate_count,
      std::uint64_t stored_count, std::uint64_t vertex_count,
      std::uint64_t edge_count, bool selected_candidate_present,
      int selected_storage_index,
      std::uint64_t candidates_before_selected_priority,
      std::uint64_t candidates_at_selected_priority,
      std::uint64_t candidates_before_selected_key,
      std::uint64_t candidates_after_selected_priority,
      std::uint64_t same_cost_probe_tasks_expected,
      std::uint64_t same_cost_probe_tasks_materialized,
      std::uint64_t same_cost_probe_tasks_dropped,
      std::uint64_t same_cost_probe_task_validation_errors,
      std::uint64_t same_cost_probe_tasks_executed,
      std::uint64_t same_cost_probe_equal_cost_paths,
      std::uint64_t same_cost_probe_no_equal_cost_paths,
      std::uint64_t same_cost_probe_invalid_tasks,
      std::uint64_t same_cost_probe_classified_candidates,
      std::uint64_t same_cost_probe_cardinal_candidates,
      std::uint64_t same_cost_probe_semi_cardinal_candidates,
      std::uint64_t same_cost_probe_non_cardinal_candidates,
      int original_selected_classification,
      int best_candidate_classification,
      int best_candidate_time,
      bool best_candidate_is_vertex,
      bool pc_selection_decision_valid,
      bool pc_selection_differs_from_original,
      bool pc_selection_applied) {
    GACBSConflictCandidateEnumeration& audit =
        gacbs_conflict_candidate_enumeration_;
    ++audit.enumeration_runs;
    audit.candidates_total += candidate_count;
    audit.vertex_candidates += vertex_count;
    audit.edge_candidates += edge_count;
    if (candidate_count == 0) {
      ++audit.nodes_with_zero_candidates;
    } else if (candidate_count == 1) {
      ++audit.nodes_with_one_candidate;
    } else {
      ++audit.nodes_with_multiple_candidates;
      if (candidate_count <= 4) {
        ++audit.candidate_count_bucket_2_to_4;
      } else if (candidate_count <= 8) {
        ++audit.candidate_count_bucket_5_to_8;
      } else if (candidate_count <= 16) {
        ++audit.candidate_count_bucket_9_to_16;
      } else {
        ++audit.candidate_count_bucket_17_plus;
      }
    }
    if (candidate_count > audit.candidates_per_node_max) {
      audit.candidates_per_node_max = candidate_count;
    }
    const bool overflow = candidate_count > stored_count;
    if (overflow) {
      ++audit.overflow_nodes;
      audit.dropped_candidates += candidate_count - stored_count;
    }
    ++audit.selected_candidate_checks;
    if (selected_candidate_present) {
      ++audit.selected_candidate_present;
    }
    audit.candidates_before_selected_priority +=
        candidates_before_selected_priority;
    audit.candidates_at_selected_priority +=
        candidates_at_selected_priority;
    audit.candidates_after_selected_priority +=
        candidates_after_selected_priority;
    audit.same_cost_probe_tasks_expected +=
        same_cost_probe_tasks_expected;
    audit.same_cost_probe_tasks_materialized +=
        same_cost_probe_tasks_materialized;
    audit.same_cost_probe_tasks_dropped +=
        same_cost_probe_tasks_dropped;
    audit.same_cost_probe_task_validation_errors +=
        same_cost_probe_task_validation_errors;
    audit.same_cost_probe_tasks_executed +=
        same_cost_probe_tasks_executed;
    audit.same_cost_probe_equal_cost_paths +=
        same_cost_probe_equal_cost_paths;
    audit.same_cost_probe_no_equal_cost_paths +=
        same_cost_probe_no_equal_cost_paths;
    audit.same_cost_probe_invalid_tasks +=
        same_cost_probe_invalid_tasks;
    audit.same_cost_probe_classified_candidates +=
        same_cost_probe_classified_candidates;
    audit.same_cost_probe_cardinal_candidates +=
        same_cost_probe_cardinal_candidates;
    audit.same_cost_probe_semi_cardinal_candidates +=
        same_cost_probe_semi_cardinal_candidates;
    audit.same_cost_probe_non_cardinal_candidates +=
        same_cost_probe_non_cardinal_candidates;
    if (pc_selection_decision_valid) {
      ++audit.pc_selection_decisions;
      if (original_selected_classification == 0) {
        ++audit.original_selected_cardinal;
      } else if (original_selected_classification == 1) {
        ++audit.original_selected_semi_cardinal;
      } else if (original_selected_classification == 2) {
        ++audit.original_selected_non_cardinal;
      }
      if (best_candidate_classification == 0) {
        ++audit.best_candidate_cardinal;
      } else if (best_candidate_classification == 1) {
        ++audit.best_candidate_semi_cardinal;
      } else if (best_candidate_classification == 2) {
        ++audit.best_candidate_non_cardinal;
      }
      if (pc_selection_differs_from_original) {
        ++audit.pc_selection_differs_from_original;
      }
      if (best_candidate_classification >= 0 &&
          original_selected_classification >= 0 &&
          best_candidate_classification <
              original_selected_classification) {
        ++audit.pc_class_upgrades;
        if (best_candidate_classification == 0) {
          ++audit.pc_upgrades_to_cardinal;
        }
      }
    }
    if (pc_selection_applied) {
      ++audit.pc_selection_applied;
    }
    if (candidates_before_selected_priority == 0) {
      ++audit.selected_at_earliest_priority;
    }
    if (candidates_at_selected_priority > 1) {
      ++audit.nodes_with_selected_priority_ties;
    }

    std::uint64_t selected_deterministic_rank = 0;
    std::uint64_t selected_priority_rank = 0;
    if (selected_candidate_present) {
      selected_deterministic_rank =
          candidates_before_selected_priority +
          candidates_before_selected_key + 1;
      selected_priority_rank = candidates_before_selected_key + 1;
      audit.selected_deterministic_rank_sum +=
          selected_deterministic_rank;
      audit.selected_priority_rank_sum += selected_priority_rank;
      audit.selected_priority_tie_size_sum +=
          candidates_at_selected_priority;
      if (selected_deterministic_rank >
          audit.selected_deterministic_rank_max) {
        audit.selected_deterministic_rank_max =
            selected_deterministic_rank;
      }
      if (selected_priority_rank > audit.selected_priority_rank_max) {
        audit.selected_priority_rank_max = selected_priority_rank;
      }
      if (candidates_at_selected_priority >
          audit.selected_priority_tie_size_max) {
        audit.selected_priority_tie_size_max =
            candidates_at_selected_priority;
      }
      if (selected_priority_rank == 1) {
        ++audit.selected_first_in_priority_tie;
        ++audit.selected_rank_bucket_1;
      } else if (selected_priority_rank <= 4) {
        ++audit.selected_rank_bucket_2_to_4;
      } else if (selected_priority_rank <= 8) {
        ++audit.selected_rank_bucket_5_to_8;
      } else {
        ++audit.selected_rank_bucket_9_plus;
      }
    }

    constexpr std::size_t kMaxConflictCandidateSamples = 128;
    if (gacbs_conflict_candidate_samples_.size() <
        kMaxConflictCandidateSamples) {
      gacbs_conflict_candidate_samples_.push_back(
          GACBSConflictCandidateSample{
              high_level_node_id, selected_conflict_time,
              selected_is_vertex_conflict, candidate_count, stored_count,
              vertex_count, edge_count, selected_candidate_present,
              overflow, selected_storage_index,
              candidates_before_selected_priority,
              candidates_at_selected_priority,
              candidates_after_selected_priority,
              selected_deterministic_rank, selected_priority_rank,
              same_cost_probe_tasks_expected,
              same_cost_probe_tasks_materialized,
              same_cost_probe_tasks_dropped,
              same_cost_probe_task_validation_errors,
              same_cost_probe_tasks_executed,
              same_cost_probe_classified_candidates,
              same_cost_probe_cardinal_candidates,
              same_cost_probe_semi_cardinal_candidates,
              same_cost_probe_non_cardinal_candidates,
              original_selected_classification,
              best_candidate_classification,
              best_candidate_time,
              best_candidate_is_vertex,
              pc_selection_decision_valid,
              pc_selection_differs_from_original,
              pc_selection_applied});
    }
  }

  void AddGACBSJointCandidateSelection(
      int high_level_node_id,
      std::uint64_t geometric_candidate_count,
      std::uint64_t geometric_cardinal_count,
      std::uint64_t geometric_semi_cardinal_count,
      std::uint64_t geometric_non_cardinal_count,
      int best_candidate_classification,
      int best_candidate_time,
      bool best_candidate_is_vertex,
      bool selection_decision_valid,
      bool selection_differs_from_pc,
      bool selected_geometric_candidate,
      bool selection_applied) {
    GACBSConflictCandidateEnumeration& audit =
        gacbs_conflict_candidate_enumeration_;
    ++audit.joint_nodes_evaluated;
    audit.joint_geometric_candidates += geometric_candidate_count;
    audit.joint_geometric_cardinal_candidates +=
        geometric_cardinal_count;
    audit.joint_geometric_semi_cardinal_candidates +=
        geometric_semi_cardinal_count;
    audit.joint_geometric_non_cardinal_candidates +=
        geometric_non_cardinal_count;
    if (geometric_candidate_count > 0) {
      ++audit.joint_nodes_with_geometric_candidates;
    }
    if (selection_decision_valid) {
      ++audit.joint_selection_decisions;
      if (selection_differs_from_pc) {
        ++audit.joint_selection_differs_from_pc;
      }
      if (selected_geometric_candidate) {
        ++audit.joint_selected_geometric_candidates;
      }
      if (best_candidate_classification == 0) {
        ++audit.joint_selected_cardinal;
      } else if (best_candidate_classification == 1) {
        ++audit.joint_selected_semi_cardinal;
      } else if (best_candidate_classification == 2) {
        ++audit.joint_selected_non_cardinal;
      }
    }
    if (selection_applied) {
      ++audit.joint_selection_applied;
    }

    if (!gacbs_conflict_candidate_samples_.empty()) {
      GACBSConflictCandidateSample& sample =
          gacbs_conflict_candidate_samples_.back();
      if (sample.high_level_node_id == high_level_node_id) {
        sample.joint_geometric_candidate_count =
            geometric_candidate_count;
        sample.joint_geometric_cardinal_count =
            geometric_cardinal_count;
        sample.joint_geometric_semi_cardinal_count =
            geometric_semi_cardinal_count;
        sample.joint_geometric_non_cardinal_count =
            geometric_non_cardinal_count;
        sample.joint_best_candidate_classification =
            best_candidate_classification;
        sample.joint_best_candidate_time = best_candidate_time;
        sample.joint_best_candidate_is_vertex =
            best_candidate_is_vertex;
        sample.joint_selection_decision_valid =
            selection_decision_valid;
        sample.joint_selection_differs_from_pc =
            selection_differs_from_pc;
        sample.joint_selected_geometric_candidate =
            selected_geometric_candidate;
        sample.joint_selection_applied = selection_applied;
      }
    }
  }

  void AddGACBSJointCorridorValidation(
      int high_level_node_id,
      bool selected_geometric_candidate,
      bool safe_interval_candidate,
      bool corridor_accepted) {
    GACBSConflictCandidateEnumeration& audit =
        gacbs_conflict_candidate_enumeration_;
    if (selected_geometric_candidate) {
      ++audit.joint_selected_geometry_validations;
      if (safe_interval_candidate) {
        ++audit.joint_selected_safe_interval_candidates;
      }
      if (corridor_accepted) {
        ++audit.joint_selected_corridor_accepted;
      } else {
        ++audit.joint_selected_geometry_standard_fallbacks;
      }
    }

    if (!gacbs_conflict_candidate_samples_.empty()) {
      GACBSConflictCandidateSample& sample =
          gacbs_conflict_candidate_samples_.back();
      if (sample.high_level_node_id == high_level_node_id) {
        sample.joint_safe_interval_candidate =
            safe_interval_candidate;
        sample.joint_corridor_accepted = corridor_accepted;
        sample.joint_standard_fallback =
            selected_geometric_candidate && !corridor_accepted;
      }
    }
  }

  void AddGACBSCorridorTopKValidation(
      std::uint64_t ranked_candidates,
      std::uint64_t selected_candidates,
      std::uint64_t adaptive_candidates_skipped,
      std::uint64_t budget_candidates_skipped,
      std::uint64_t marginal_candidates_skipped,
      std::uint64_t validated_candidates,
      std::uint64_t safe_candidates,
      std::uint64_t accepted_candidates,
      int selected_rank,
      int selected_subtype,
      bool selection_differs_from_pc,
      bool standard_fallback) {
    GACBSConflictCandidateEnumeration& audit =
        gacbs_conflict_candidate_enumeration_;
    ++audit.corridor_topk_nodes_evaluated;
    audit.corridor_topk_candidates_ranked += ranked_candidates;
    audit.corridor_topk_candidates_selected += selected_candidates;
    audit.corridor_topk_adaptive_candidates_skipped +=
        adaptive_candidates_skipped;
    audit.corridor_topk_budget_candidates_skipped +=
        budget_candidates_skipped;
    audit.corridor_topk_marginal_candidates_skipped +=
        marginal_candidates_skipped;
    audit.corridor_topk_effective_k_sum += selected_candidates;
    audit.corridor_topk_effective_k_max =
        std::max(audit.corridor_topk_effective_k_max,
                 selected_candidates);
    if (adaptive_candidates_skipped > 0) {
      ++audit.corridor_topk_adaptive_nodes_truncated;
    }
    if (budget_candidates_skipped > 0) {
      ++audit.corridor_topk_budget_nodes_truncated;
    }
    if (marginal_candidates_skipped > 0) {
      ++audit.corridor_topk_marginal_nodes_truncated;
    }
    audit.corridor_topk_candidates_validated += validated_candidates;
    audit.corridor_topk_safe_candidates += safe_candidates;
    audit.corridor_topk_accepted_candidates += accepted_candidates;
    if (selected_rank > 0) {
      ++audit.corridor_topk_nodes_with_acceptance;
      audit.corridor_topk_selected_rank_sum +=
          static_cast<std::uint64_t>(selected_rank);
      audit.corridor_topk_selected_rank_max =
          std::max(audit.corridor_topk_selected_rank_max,
                   static_cast<std::uint64_t>(selected_rank));
      if (selected_subtype == 0) {
        ++audit.corridor_topk_selected_standard;
      } else if (selected_subtype == 1) {
        ++audit.corridor_topk_selected_start_inside;
      } else if (selected_subtype == 2) {
        ++audit.corridor_topk_selected_pseudo;
      }
    }
    if (selection_differs_from_pc) {
      ++audit.corridor_topk_selection_differs_from_pc;
    }
    if (standard_fallback) {
      ++audit.corridor_topk_standard_fallbacks;
    }
  }


  static Statistics& GetInstance(void) {
    static Statistics this_singleton;
    return this_singleton;
  }
  double conflict_time() const {return conflict_time_;}
  double low_level_search_time() const {return low_level_search_time_;}
  double initialize_time() const {return initialize_time_;}
  std::uint64_t initial_low_level_task_count() const {
    return initial_low_level_task_count_;
  }
  std::uint64_t high_level_heap_pop_count() const {
    return high_level_heap_pop_count_;
  }
  std::uint64_t high_level_buffer_selected_count() const {
    return high_level_buffer_selected_count_;
  }
  std::uint64_t high_level_conflict_check_count() const {
    return high_level_conflict_check_count_;
  }
  std::uint64_t high_level_conflict_free_count() const {
    return high_level_conflict_free_count_;
  }
  std::uint64_t high_level_split_count() const { return high_level_split_count_; }
  std::uint64_t high_level_vertex_conflict_count() const {
    return high_level_vertex_conflict_count_;
  }
  std::uint64_t high_level_edge_conflict_count() const {
    return high_level_edge_conflict_count_;
  }
  std::uint64_t high_level_corridor_conflict_count() const {
    return high_level_corridor_conflict_count_;
  }
  std::uint64_t corridor_reasoning_attempt_count() const {
    return corridor_reasoning_attempt_count_;
  }
  std::uint64_t corridor_reasoning_accepted_count() const {
    return corridor_reasoning_accepted_count_;
  }
  std::uint64_t corridor_reasoning_geometric_candidate_count() const {
    return corridor_reasoning_geometric_candidate_count_;
  }
  std::uint64_t corridor_reasoning_safe_interval_candidate_count() const {
    return corridor_reasoning_safe_interval_candidate_count_;
  }
  std::uint64_t high_level_children_created_count() const {
    return high_level_children_created_count_;
  }
  std::uint64_t high_level_heap_cost_bound_clear_count() const {
    return high_level_heap_cost_bound_clear_count_;
  }
  std::uint64_t high_level_buffer_cost_bound_skip_count() const {
    return high_level_buffer_cost_bound_skip_count_;
  }
  std::uint64_t first_conflict_time_sum() const {
    return first_conflict_time_sum_;
  }
  std::uint64_t first_conflict_time_max() const {
    return first_conflict_time_max_;
  }
  std::uint64_t low_level_replan_task_assigned_count() const {
    return low_level_replan_task_assigned_count_;
  }
  std::uint64_t low_level_search_batch_count() const {
    return low_level_search_batch_count_;
  }
  std::uint64_t low_level_replan_task_completed_count() const {
    return low_level_replan_task_completed_count_;
  }
  std::uint64_t low_level_replan_task_succeeded_count() const {
    return low_level_replan_task_succeeded_count_;
  }
  std::uint64_t low_level_replan_task_infeasible_count() const {
    return low_level_replan_task_infeasible_count_;
  }
  std::uint64_t low_level_replan_node_count() const {
    return low_level_replan_node_count_;
  }
  std::uint64_t low_level_replan_node_count_max() const {
    return low_level_replan_node_count_max_;
  }
  std::uint64_t high_level_node_pool_size() const {
    return high_level_node_pool_size_;
  }
  std::uint64_t agent_constraint_range_pool_size() const {
    return agent_constraint_range_pool_size_;
  }
  std::uint64_t agent_path_pool_size() const {
    return agent_path_pool_size_;
  }
  std::uint64_t vertex_constraint_pool_size() const {
    return vertex_constraint_pool_size_;
  }
  std::uint64_t edge_constraint_pool_size() const {
    return edge_constraint_pool_size_;
  }
  std::uint64_t corridor_constraint_pool_size() const {
    return corridor_constraint_pool_size_;
  }
  bool corridor_constraint_self_test_passed() const {
    return corridor_constraint_self_test_passed_;
  }
  bool corridor_reasoning_enabled() const {
    return corridor_reasoning_enabled_;
  }
  bool corridor_pruning_enabled() const {
    return corridor_pruning_enabled_;
  }
  const std::vector<GACBSCorridorReasoningSample>&
  corridor_reasoning_samples() const {
    return corridor_reasoning_samples_;
  }
  double high_level_state_audit_time() const {
    return high_level_state_audit_time_;
  }
  std::uint64_t high_level_state_audit_total_node_count() const {
    return high_level_state_audit_total_node_count_;
  }
  std::uint64_t high_level_state_audit_unique_state_count() const {
    return high_level_state_audit_unique_state_count_;
  }
  std::uint64_t high_level_state_audit_exact_duplicate_count() const {
    return high_level_state_audit_exact_duplicate_count_;
  }
  std::uint64_t high_level_state_audit_signature_candidate_group_count()
      const {
    return high_level_state_audit_signature_candidate_group_count_;
  }
  std::uint64_t high_level_state_audit_fingerprint_collision_group_count()
      const {
    return high_level_state_audit_fingerprint_collision_group_count_;
  }
  std::uint64_t high_level_state_audit_fingerprint_collision_node_count()
      const {
    return high_level_state_audit_fingerprint_collision_node_count_;
  }
  std::uint64_t high_level_state_audit_exact_compare_pair_count() const {
    return high_level_state_audit_exact_compare_pair_count_;
  }
  std::uint64_t high_level_state_audit_constraint_atom_sum() const {
    return high_level_state_audit_constraint_atom_sum_;
  }
  std::uint64_t high_level_state_audit_constraint_atom_max() const {
    return high_level_state_audit_constraint_atom_max_;
  }
  bool high_level_state_audit_self_check_passed() const {
    return high_level_state_audit_self_check_passed_;
  }
  bool high_level_state_audit_distinct_check_performed() const {
    return high_level_state_audit_distinct_check_performed_;
  }
  bool high_level_state_audit_distinct_check_passed() const {
    return high_level_state_audit_distinct_check_passed_;
  }
  const HighLevelConflictImpactAudit& high_level_conflict_impact_audit()
      const {
    return high_level_conflict_impact_audit_;
  }
  const std::vector<HighLevelConflictImpactSample>&
  high_level_conflict_impact_samples() const {
    return high_level_conflict_impact_samples_;
  }
  const GACBSCorridorTopologyStats& gacbs_corridor_topology_stats() const {
    return gacbs_corridor_topology_stats_;
  }
  const GACBSConflictCandidateEnumeration&
  gacbs_conflict_candidate_enumeration() const {
    return gacbs_conflict_candidate_enumeration_;
  }
  const std::vector<GACBSConflictCandidateSample>&
  gacbs_conflict_candidate_samples() const {
    return gacbs_conflict_candidate_samples_;
  }
  bool gacbs_timed_out() const { return gacbs_timed_out_; }
  bool gacbs_out_of_memory() const { return gacbs_out_of_memory_; }
  const std::string& gacbs_out_of_memory_source() const {
    return gacbs_out_of_memory_source_;
  }
  const std::string& gacbs_out_of_memory_stage() const {
    return gacbs_out_of_memory_stage_;
  }

 private:
  double low_level_search_time_;
  double conflict_time_;
  double initialize_time_;

  std::uint64_t initial_low_level_task_count_;
  std::uint64_t high_level_heap_pop_count_;
  std::uint64_t high_level_buffer_selected_count_;
  std::uint64_t high_level_conflict_check_count_;
  std::uint64_t high_level_conflict_free_count_;
  std::uint64_t high_level_split_count_;
  std::uint64_t high_level_vertex_conflict_count_;
  std::uint64_t high_level_edge_conflict_count_;
  std::uint64_t high_level_corridor_conflict_count_;
  std::uint64_t corridor_reasoning_attempt_count_;
  std::uint64_t corridor_reasoning_geometric_candidate_count_;
  std::uint64_t corridor_reasoning_safe_interval_candidate_count_;
  std::uint64_t corridor_reasoning_accepted_count_;
  std::uint64_t high_level_children_created_count_;
  std::uint64_t high_level_heap_cost_bound_clear_count_;
  std::uint64_t high_level_buffer_cost_bound_skip_count_;
  std::uint64_t first_conflict_time_sum_;
  std::uint64_t first_conflict_time_max_;

  std::uint64_t low_level_replan_task_assigned_count_;
  std::uint64_t low_level_search_batch_count_;
  std::uint64_t low_level_replan_task_completed_count_;
  std::uint64_t low_level_replan_task_succeeded_count_;
  std::uint64_t low_level_replan_task_infeasible_count_;
  std::uint64_t low_level_replan_node_count_;
  std::uint64_t low_level_replan_node_count_max_;

  std::uint64_t high_level_node_pool_size_;
  std::uint64_t agent_constraint_range_pool_size_;
  std::uint64_t agent_path_pool_size_;
  std::uint64_t vertex_constraint_pool_size_;
  std::uint64_t edge_constraint_pool_size_;
  std::uint64_t corridor_constraint_pool_size_;
  bool corridor_constraint_self_test_passed_;
  bool corridor_reasoning_enabled_;
  bool corridor_pruning_enabled_;
  std::vector<GACBSCorridorReasoningSample> corridor_reasoning_samples_;

  double high_level_state_audit_time_;
  std::uint64_t high_level_state_audit_total_node_count_;
  std::uint64_t high_level_state_audit_unique_state_count_;
  std::uint64_t high_level_state_audit_exact_duplicate_count_;
  std::uint64_t high_level_state_audit_signature_candidate_group_count_;
  std::uint64_t high_level_state_audit_fingerprint_collision_group_count_;
  std::uint64_t high_level_state_audit_fingerprint_collision_node_count_;
  std::uint64_t high_level_state_audit_exact_compare_pair_count_;
  std::uint64_t high_level_state_audit_constraint_atom_sum_;
  std::uint64_t high_level_state_audit_constraint_atom_max_;
  bool high_level_state_audit_self_check_passed_;
  bool high_level_state_audit_distinct_check_performed_;
  bool high_level_state_audit_distinct_check_passed_;
  HighLevelConflictImpactAudit high_level_conflict_impact_audit_;
  std::vector<HighLevelConflictImpactSample>
      high_level_conflict_impact_samples_;
  GACBSCorridorTopologyStats gacbs_corridor_topology_stats_;
  GACBSConflictCandidateEnumeration gacbs_conflict_candidate_enumeration_;
  std::vector<GACBSConflictCandidateSample>
      gacbs_conflict_candidate_samples_;
  bool gacbs_timed_out_;
  bool gacbs_out_of_memory_;
  std::string gacbs_out_of_memory_source_;
  std::string gacbs_out_of_memory_stage_;
};
