#pragma once

#include "alg/gpu_cbs/conflict_candidate_pool.cuh"
#include "alg/gpu_cbs/range.cuh"

namespace gpu_cbs {

enum class ConflictProbeResult : int {
  kPending = 0,
  kEqualCostPathExists = 1,
  kNoEqualCostPath = 2,
  kInvalid = 3,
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
};

// Reused for every expanded CT node. The first implementation stage only
// materializes and validates tasks. A later stage will schedule them on the
// low-level GPU search without writing paths or high-level search state.
struct ConflictProbeTaskPool {
  ConflictProbeTask* tasks;
  int capacity;
  unsigned int expected_task_count;
  unsigned int task_count;
  unsigned int dropped_task_count;
  unsigned int validation_error_count;
  unsigned int executed_task_count;
};

}  // namespace gpu_cbs
