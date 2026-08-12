#pragma once

#include "alg/gpu_cbs/conflict_candidate_pool.cuh"
#include "alg/gpu_cbs/range.cuh"

namespace gpu_cbs {

constexpr int kMaxCorridorTopK = 16;

enum class ConflictProbeResult : int {
  kPending = 0,
  kEqualCostPathExists = 1,
  kNoEqualCostPath = 2,
  kInvalid = 3,
};

enum class ConflictCardinality : int {
  kUnclassified = -1,
  kCardinal = 0,
  kSemiCardinal = 1,
  kNonCardinal = 2,
};

// Corridor annotations intentionally distinguish cheap candidate generation
// from the exact arrival/bypass certificate.  The additional subtypes are
// introduced here so later generalized-corridor stages can share the same
// bounded Top-K pipeline without changing the standard-corridor semantics.
enum class CorridorSubtype : int {
  kStandard = 0,
  kStartInside = 1,
  kPseudo = 2,
  kCertifiedBottleneck = 3,
};

// One primary rejection reason per candidate.  Keeping this value on the
// device makes the screening funnel auditable without affecting the fallback
// to the ordinary PC-selected conflict.
enum class CorridorRejectReason : int {
  kNone = 0,
  kNoCorridor = 1,
  kTerminalOnCorridor = 2,
  kIncompleteTraversal = 3,
  kInternalWait = 4,
  kNotOpposite = 5,
  kEarliestArrivalInvalid = 6,
  kArrivalGapTooLarge = 7,
  kCurrentExitNotEarliest = 8,
  kBypassNotUseful = 9,
  kInvalidRange = 10,
  kCurrentPathNotExcluded = 11,
  kMDDNotUnique = 12,
};

// One side of a standard CBS conflict classification probe. The task carries
// the parent constraint ranges plus one inline vertex/edge constraint. It is
// deliberately audit-only: materializing it must not create an HL node, append
// to a formal constraint pool, or modify the current agent path.
struct ConflictProbeTask {
  unsigned int candidate_id;
  int parent_hl_node_id;
  int branch;
  int agent_id;

  Range vc_range;
  Range ec_range;
  Range cc_range;

  int original_path_cost;
  int max_allowed_cost;
  int time;
  int x1;
  int y1;
  int x2;
  int y2;
  ConflictCandidateType type;

  ConflictProbeResult result;
  int low_level_node_entries;
  int audit_only;

  __device__ bool IsVertexRestricted(int query_time, int x, int y) const {
    return type == ConflictCandidateType::kVertex && time == query_time &&
           x1 == x && y1 == y;
  }

  __device__ bool IsEdgeRestricted(int query_time, int from_x, int from_y,
                                   int to_x, int to_y) const {
    return type == ConflictCandidateType::kEdge && time == query_time &&
           x1 == from_x && y1 == from_y && x2 == to_x && y2 == to_y;
  }

  __device__ bool IsStopRestricted(int query_time, int x, int y) const {
    return type == ConflictCandidateType::kVertex && time >= query_time &&
           x1 == x && y1 == y;
  }
};

// Reused for every expanded CT node. Probe tasks run on a dedicated bounded
// reachability workspace and never write paths or high-level search state.
struct ConflictProbeTaskPool {
  ConflictProbeTask* tasks;
  ConflictCardinality* candidate_classifications;
  int capacity;
  int classification_capacity;
  unsigned int expected_task_count;
  unsigned int task_count;
  unsigned int dropped_task_count;
  unsigned int validation_error_count;
  unsigned int executed_task_count;
  unsigned int equal_cost_path_count;
  unsigned int no_equal_cost_path_count;
  unsigned int invalid_task_count;
  unsigned int classified_candidate_count;
  unsigned int cardinal_candidate_count;
  unsigned int semi_cardinal_candidate_count;
  unsigned int non_cardinal_candidate_count;
  unsigned long long best_candidate_key;
  unsigned int best_candidate_index;
  int original_selected_classification;
  int best_candidate_classification;
  int best_candidate_time;
  int best_candidate_is_vertex;
  int selection_decision_valid;
  int selection_differs_from_original;
  int selection_applied;

  // Candidate-pool-level joint PC/corridor selection. The ordinary PC
  // fields above remain intact so the joint mode can report its decision
  // relative to the independently computed PC baseline at the same CT node.
  unsigned long long joint_best_candidate_key;
  unsigned int joint_best_candidate_index;
  unsigned int joint_geometric_candidate_count;
  unsigned int joint_geometric_cardinal_count;
  unsigned int joint_geometric_semi_cardinal_count;
  unsigned int joint_geometric_non_cardinal_count;
  int joint_best_candidate_classification;
  int joint_best_candidate_time;
  int joint_best_candidate_is_vertex;
  int joint_selection_decision_valid;
  int joint_selection_differs_from_pc;
  int joint_selected_geometric_candidate;
  int joint_selection_applied;

  // Bounded exact corridor screening inside the best PC class. Candidate
  // indices remain device-resident; only aggregate diagnostics are copied
  // back after validation.
  int corridor_topk_requested;
  unsigned int corridor_topk_ranked_count;
  unsigned int corridor_topk_candidate_count;
  unsigned int corridor_topk_adaptive_skipped_count;
  unsigned int corridor_topk_budget_skipped_count;
  unsigned int corridor_topk_marginal_skipped_count;
  unsigned long long corridor_topk_candidate_keys[kMaxCorridorTopK];
  unsigned int corridor_topk_candidate_indices[kMaxCorridorTopK];
  unsigned int corridor_topk_validated_count;
  unsigned int corridor_topk_safe_count;
  unsigned int corridor_topk_accepted_count;
  unsigned int corridor_topk_selected_candidate_index;
  int corridor_topk_selected_rank;
  int corridor_topk_selected_time;
  int corridor_topk_selected_is_vertex;
  int corridor_topk_selected_subtype;
  int corridor_topk_selection_applied;
  int corridor_topk_selection_differs_from_pc;
  int corridor_topk_standard_fallback;
};

}  // namespace gpu_cbs
