
#define PATH_CAPACITY 2048

#ifndef GACBS_POOL_SCALE
#define GACBS_POOL_SCALE 1.0
#endif
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <unordered_map>
#include <vector>

#include "alg/gpu_conf.h"
#include "alg/gpu_cbs/conflict_candidate_pool.cuh"
#include "alg/gpu_cbs/conflict_probe_task.cuh"
#include "alg/gpu_cbs/gpu_cbs.cuh"
#include "alg/gpu_cbs/hl_constraint_state.cuh"
#include "base/statistics.hpp"
namespace gpu_cbs {

constexpr int kConflictCandidatePoolCapacity = 65536;
constexpr int kConflictProbeTaskPoolCapacity =
    2 * kConflictCandidatePoolCapacity;
constexpr int kConflictProbeBatchCapacity = 256;

__global__ void SetupRandomSeed(unsigned long long seed, curandState* states) {
  int thread_id = blockIdx.x * blockDim.x + threadIdx.x;
  curand_init(seed, thread_id, 0, &states[thread_id]);
}

struct GACBSResourceUsage {
  int high_level_node_pool_size;
  int agent_constraint_range_pool_size;
  int agent_path_pool_size;
  int vertex_constraint_pool_size;
  int edge_constraint_pool_size;
  int corridor_constraint_pool_size;
};

// Written by PushHLHeap after one child has completed its already-scheduled
// low-level replanning task. This is copied to the host only in diagnostics
// mode, after the existing completion synchronization.
struct HLSplitChildReplanResult {
  int parent_node_id;
  int parent_cost;
  int child_node_id;
  int child_index;
  int child_cost;
  int replan_agent_id;
  int split_conflict_time;
  bool split_is_vertex_conflict;
  bool split_is_corridor_conflict;
  bool has_path;
};

__global__ void SnapshotGACBSResourceUsage(GPUCBSData *data,
                                            GACBSResourceUsage *usage) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  usage->high_level_node_pool_size = data->hl_node_pool->GetSize();
  usage->agent_constraint_range_pool_size =
      data->agent_constraint_range_pool->GetSize();
  usage->agent_path_pool_size = data->agent_path_pool->GetSize();
  usage->vertex_constraint_pool_size = data->vertex_constraints_pool->size();
  usage->edge_constraint_pool_size = data->edge_constraints_pool->size();
  usage->corridor_constraint_pool_size =
      data->corridor_constraints_pool->size();
}

__global__ void TestCorridorConstraintPrimitive(GPUCBSData *data,
                                                bool *passed) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  CorridorConstraintsPool *pool = data->corridor_constraints_pool;
  pool->SetSize(2);
  pool->SetData(0, 3, 1, 2, 5, 8);
  pool->SetData(1, 4, 1, 2, 10, 12);
  const bool restriction_checks =
      !pool->IsRestricted(0, 1, 4, 1, 2) &&
      pool->IsRestricted(0, 1, 5, 1, 2) &&
      pool->IsRestricted(0, 1, 8, 1, 2) &&
      !pool->IsRestricted(0, 1, 9, 1, 2) &&
      pool->IsRestricted(0, 1, 10, 1, 2) &&
      pool->IsRestricted(0, 1, 12, 1, 2) &&
      !pool->IsRestricted(0, 1, 13, 1, 2) &&
      !pool->IsRestricted(0, 1, 6, 2, 1);
  const bool stop_checks =
      pool->IsStopRestricted(0, 1, 7, 1, 2) &&
      pool->IsStopRestricted(0, 1, 9, 1, 2) &&
      !pool->IsStopRestricted(0, 1, 13, 1, 2);
  const bool insertion_checks =
      pool->FindLargeID(0, 1, 3, 1, 2, 5, 8) == -2 &&
      pool->FindLargeID(0, 1, 9, 1, 2, 9, 9) == 1;
  *passed = restriction_checks && stop_checks && insertion_checks;
  pool->SetSize(0);
}

struct CorridorTraversal {
  int entry_x;
  int entry_y;
  int exit_x;
  int exit_y;
  int entry_time;
  int exit_time;
  int move_count;
  int starts_inside;
};

struct CorridorConflictCandidate {
  int valid;
  int geometric_candidate;
  int safe_interval_candidate;
  CorridorSubtype subtype;
  CorridorRejectReason reject_reason;
  int mdd_validation_pending;
  int predicted_benefit;
  int predicted_validation_cost;
  unsigned long long canonical_key;
  int corridor_id;
  int agent[2];
  CorridorTraversal traversal[2];
  int corridor_length;
  int blocked_x1;
  int blocked_y1;
  int blocked_x2;
  int blocked_y2;
  int earliest_arrival[2];
  int bypass_arrival[2];
  int range_end[2];
};

__device__ void SetCorridorBenefitCostEstimate(
    CorridorConflictCandidate *candidate) {
  const int arrival_gap = abs(candidate->traversal[0].exit_time -
                              candidate->traversal[1].exit_time);
  const int overlap = max(0, candidate->corridor_length - arrival_gap);
  int confidence = 2;
  if (candidate->subtype == CorridorSubtype::kStandard) {
    confidence = 4;
  } else if (candidate->subtype == CorridorSubtype::kStartInside) {
    confidence = 3;
  }
  candidate->predicted_benefit =
      8 * (candidate->corridor_length + 1) * confidence +
      8 * (overlap + 1);
  candidate->predicted_validation_cost =
      max(1, 2 * (candidate->traversal[0].exit_time +
                  candidate->traversal[1].exit_time +
                  2 * candidate->corridor_length + 2));
  if (candidate->mdd_validation_pending != 0) {
    candidate->predicted_validation_cost +=
        4 * (max(candidate->traversal[0].exit_time,
                 candidate->traversal[1].exit_time) + 2);
  }
}

__device__ bool SameLocation(int x1, int y1, int x2, int y2) {
  return x1 == x2 && y1 == y2;
}

__device__ unsigned long long StandardCorridorCanonicalKey(
    int corridor_id, const int agents[2],
    const CorridorTraversal traversals[2], int endpoint_ax,
    int endpoint_ay) {
  const int first_agent_index = agents[0] <= agents[1] ? 0 : 1;
  const unsigned int first_agent =
      static_cast<unsigned int>(agents[first_agent_index]) & 0xFFFFu;
  const unsigned int second_agent =
      static_cast<unsigned int>(agents[1 - first_agent_index]) & 0xFFFFu;
  const unsigned long long normalized_corridor =
      static_cast<unsigned long long>(
          static_cast<unsigned int>(corridor_id) & 0x7FFFFFFFu);
  const unsigned long long first_agent_exits_at_a =
      SameLocation(traversals[first_agent_index].exit_x,
                   traversals[first_agent_index].exit_y,
                   endpoint_ax, endpoint_ay)
          ? 1ULL
          : 0ULL;
  return (normalized_corridor << 33) |
         (static_cast<unsigned long long>(first_agent) << 17) |
         (static_cast<unsigned long long>(second_agent) << 1) |
         first_agent_exits_at_a;
}

__device__ unsigned long long PseudoCorridorCanonicalKey(
    const GPUCBSData *data, const int agents[2], int x1, int y1,
    int x2, int y2) {
  const unsigned int cell1 =
      static_cast<unsigned int>(data->env->GetID(x1, y1));
  const unsigned int cell2 =
      static_cast<unsigned int>(data->env->GetID(x2, y2));
  const unsigned int first_cell = min(cell1, cell2) & 0x7FFFFu;
  const unsigned int second_cell = max(cell1, cell2) & 0x7FFFFu;
  const int first_agent_index = agents[0] <= agents[1] ? 0 : 1;
  const unsigned int first_agent =
      static_cast<unsigned int>(min(agents[0], agents[1])) & 0xFFFu;
  const unsigned int second_agent =
      static_cast<unsigned int>(max(agents[0], agents[1])) & 0xFFFu;
  const unsigned int first_agent_exit_cell =
      first_agent_index == 0 ? cell2 : cell1;
  const unsigned long long first_agent_exits_at_first_cell =
      first_agent_exit_cell == first_cell ? 1ULL : 0ULL;
  return (1ULL << 63) |
         (static_cast<unsigned long long>(first_cell) << 44) |
         (static_cast<unsigned long long>(second_cell) << 25) |
         (static_cast<unsigned long long>(first_agent) << 13) |
         (static_cast<unsigned long long>(second_agent) << 1) |
         first_agent_exits_at_first_cell;
}

// Corridor-target conflicts need a different constraint-set construction and
// remain outside the current GPU mode.  Starts, however, are allowed inside a
// maximal degree-two corridor and are handled by the start-aware MustCross
// test below.
__device__ bool IsAgentGoalOnCorridor(
    GPUCBSData *data, int agent_id, int corridor_id, int endpoint_ax,
    int endpoint_ay, int endpoint_bx, int endpoint_by) {
  const int goal_x = data->agent_list->goal_x(agent_id);
  const int goal_y = data->agent_list->goal_y(agent_id);
  const bool goal_is_endpoint =
      SameLocation(goal_x, goal_y, endpoint_ax, endpoint_ay) ||
      SameLocation(goal_x, goal_y, endpoint_bx, endpoint_by);
  return goal_is_endpoint ||
         data->corridor_topology->CorridorId(goal_x, goal_y) ==
             corridor_id;
}

__device__ void GetPathLocation(PathPool *path_pool, const Range &path_range,
                                int time, int *x, int *y) {
  const int id = min(path_range.l + time, path_range.r);
  *x = path_pool->GetX(id);
  *y = path_pool->GetY(id);
}

__device__ bool ReadCorridorTraversal(
    GPUCBSData *data, const HLNode &node, int agent_id, int corridor_id,
    int conflict_time, int endpoint_ax, int endpoint_ay, int endpoint_bx,
    int endpoint_by, int corridor_length, CorridorTraversal *traversal) {
  const Range path_range = data->agent_path_pool->GetData(
      node.agent_path_range.l + agent_id);
  const int path_length = path_range.Length();
  if (path_length <= 1 || conflict_time < 0 ||
      conflict_time >= path_length) {
    return false;
  }

  int anchor_time = -1;
  for (int offset = 0; offset <= 1; ++offset) {
    const int time = conflict_time + offset;
    if (time >= path_length) continue;
    int x;
    int y;
    GetPathLocation(data->path_pool, path_range, time, &x, &y);
    if (data->corridor_topology->CorridorId(x, y) == corridor_id) {
      anchor_time = time;
      break;
    }
  }
  if (anchor_time < 0) return false;

  int entry_time = -1;
  int entry_x = -1;
  int entry_y = -1;
  int starts_inside = 0;
  for (int time = anchor_time; time >= 0; --time) {
    int x;
    int y;
    GetPathLocation(data->path_pool, path_range, time, &x, &y);
    if (SameLocation(x, y, endpoint_ax, endpoint_ay) ||
        SameLocation(x, y, endpoint_bx, endpoint_by)) {
      entry_time = time;
      entry_x = x;
      entry_y = y;
      break;
    }
    if (time == 0 &&
        data->corridor_topology->CorridorId(x, y) == corridor_id) {
      entry_time = 0;
      entry_x = x;
      entry_y = y;
      starts_inside = 1;
      break;
    }
    if (data->corridor_topology->CorridorId(x, y) != corridor_id) {
      return false;
    }
  }
  if (entry_time < 0) return false;

  int exit_time = -1;
  int exit_x = -1;
  int exit_y = -1;
  for (int time = anchor_time; time < path_length; ++time) {
    int x;
    int y;
    GetPathLocation(data->path_pool, path_range, time, &x, &y);
    if (SameLocation(x, y, endpoint_ax, endpoint_ay) ||
        SameLocation(x, y, endpoint_bx, endpoint_by)) {
      exit_time = time;
      exit_x = x;
      exit_y = y;
      break;
    }
    if (data->corridor_topology->CorridorId(x, y) != corridor_id) {
      return false;
    }
  }
  if (exit_time < 0 ||
      SameLocation(entry_x, entry_y, exit_x, exit_y)) {
    return false;
  }

  int move_count = 0;
  for (int time = entry_time; time < exit_time; ++time) {
    int x1;
    int y1;
    int x2;
    int y2;
    GetPathLocation(data->path_pool, path_range, time, &x1, &y1);
    GetPathLocation(data->path_pool, path_range, time + 1, &x2, &y2);
    if (SameLocation(x1, y1, x2, y2)) continue;
    if (abs(x1 - x2) + abs(y1 - y2) != 1) return false;
    ++move_count;
  }
  if ((!starts_inside && move_count != corridor_length) ||
      (starts_inside && (move_count <= 0 || move_count > corridor_length))) {
    return false;
  }

  traversal->entry_x = entry_x;
  traversal->entry_y = entry_y;
  traversal->exit_x = exit_x;
  traversal->exit_y = exit_y;
  traversal->entry_time = entry_time;
  traversal->exit_time = exit_time;
  traversal->move_count = move_count;
  traversal->starts_inside = starts_inside;
  return true;
}

__device__ bool MustCrossInsideCorridor(
    const CorridorTopology *topology, int corridor_id,
    const CorridorTraversal traversals[2]) {
  const int first_begin = topology->Position(
      corridor_id, traversals[0].entry_x, traversals[0].entry_y);
  const int second_begin = topology->Position(
      corridor_id, traversals[1].entry_x, traversals[1].entry_y);
  const int first_end = topology->Position(
      corridor_id, traversals[0].exit_x, traversals[0].exit_y);
  const int second_end = topology->Position(
      corridor_id, traversals[1].exit_x, traversals[1].exit_y);
  if (first_begin < 0 || second_begin < 0 || first_end < 0 ||
      second_end < 0 || first_begin == second_begin ||
      first_end == second_end) {
    return false;
  }
  const int begin_order = second_begin - first_begin;
  const int end_order = second_end - first_end;
  return (begin_order < 0) != (end_order < 0);
}

__device__ void DetectCorridorConflictForStandardCandidate(
    GPUCBSData *data, int current_node_id, int agent1, int agent2,
    int conflict_time, int x1, int y1, int x2, int y2,
    bool is_edge_conflict, CorridorConflictCandidate *candidate) {
  candidate->valid = 0;
  candidate->geometric_candidate = 0;
  candidate->safe_interval_candidate = 0;
  candidate->subtype = CorridorSubtype::kStandard;
  candidate->reject_reason = CorridorRejectReason::kNoCorridor;
  candidate->mdd_validation_pending = 0;
  candidate->canonical_key = ~0ULL;
  candidate->corridor_id = -1;

  int corridor_id = data->corridor_topology->CorridorId(x1, y1);
  if (corridor_id < 0 && is_edge_conflict) {
    corridor_id = data->corridor_topology->CorridorId(x2, y2);
  }
  if (corridor_id < 0) return;

  const int endpoint_a =
      data->corridor_topology->EndpointA(corridor_id);
  const int endpoint_b =
      data->corridor_topology->EndpointB(corridor_id);
  const int corridor_length =
      data->corridor_topology->Length(corridor_id);
  if (endpoint_a < 0 || endpoint_b < 0 || corridor_length < 2) return;

  const int endpoint_ax = data->corridor_topology->CellX(endpoint_a);
  const int endpoint_ay = data->corridor_topology->CellY(endpoint_a);
  const int endpoint_bx = data->corridor_topology->CellX(endpoint_b);
  const int endpoint_by = data->corridor_topology->CellY(endpoint_b);
  if (IsAgentGoalOnCorridor(data, agent1, corridor_id, endpoint_ax,
                            endpoint_ay, endpoint_bx, endpoint_by) ||
      IsAgentGoalOnCorridor(data, agent2, corridor_id, endpoint_ax,
                            endpoint_ay, endpoint_bx, endpoint_by)) {
    candidate->reject_reason = CorridorRejectReason::kTerminalOnCorridor;
    return;
  }
  const HLNode &node =
      data->hl_node_pool->GetData(current_node_id);
  candidate->agent[0] = agent1;
  candidate->agent[1] = agent2;
  if (!ReadCorridorTraversal(
          data, node, candidate->agent[0], corridor_id, conflict_time,
          endpoint_ax, endpoint_ay, endpoint_bx, endpoint_by,
          corridor_length, &candidate->traversal[0]) ||
      !ReadCorridorTraversal(
          data, node, candidate->agent[1], corridor_id, conflict_time,
          endpoint_ax, endpoint_ay, endpoint_bx, endpoint_by,
          corridor_length, &candidate->traversal[1])) {
    candidate->reject_reason = CorridorRejectReason::kIncompleteTraversal;
    return;
  }

  // Keep only uninterrupted traversals.  A start-aware traversal can cover a
  // strict suffix of the maximal corridor, so compare elapsed time with its
  // actual move count rather than the map-level corridor length.
  if (candidate->traversal[0].exit_time -
          candidate->traversal[0].entry_time !=
          candidate->traversal[0].move_count ||
      candidate->traversal[1].exit_time -
          candidate->traversal[1].entry_time !=
          candidate->traversal[1].move_count) {
    candidate->reject_reason = CorridorRejectReason::kInternalWait;
    return;
  }

  if (!MustCrossInsideCorridor(data->corridor_topology, corridor_id,
                               candidate->traversal)) {
    candidate->reject_reason = CorridorRejectReason::kNotOpposite;
    return;
  }

  const Range first_path_range = data->agent_path_pool->GetData(
      node.agent_path_range.l + candidate->agent[0]);
  int blocked_time = candidate->traversal[0].entry_time;
  int blocked_x1;
  int blocked_y1;
  int blocked_x2;
  int blocked_y2;
  GetPathLocation(data->path_pool, first_path_range, blocked_time,
                  &blocked_x1, &blocked_y1);
  do {
    ++blocked_time;
    if (blocked_time > candidate->traversal[0].exit_time) return;
    GetPathLocation(data->path_pool, first_path_range, blocked_time,
                    &blocked_x2, &blocked_y2);
  } while (SameLocation(blocked_x1, blocked_y1, blocked_x2, blocked_y2));

  candidate->corridor_id = corridor_id;
  candidate->subtype =
      candidate->traversal[0].starts_inside != 0 ||
              candidate->traversal[1].starts_inside != 0
          ? CorridorSubtype::kStartInside
          : CorridorSubtype::kStandard;
  candidate->corridor_length = corridor_length;
  candidate->blocked_x1 = blocked_x1;
  candidate->blocked_y1 = blocked_y1;
  candidate->blocked_x2 = blocked_x2;
  candidate->blocked_y2 = blocked_y2;
  candidate->earliest_arrival[0] = INT_MAX;
  candidate->earliest_arrival[1] = INT_MAX;
  candidate->bypass_arrival[0] = INT_MAX;
  candidate->bypass_arrival[1] = INT_MAX;
  candidate->range_end[0] = -1;
  candidate->range_end[1] = -1;
  candidate->canonical_key = StandardCorridorCanonicalKey(
      corridor_id, candidate->agent, candidate->traversal,
      endpoint_ax, endpoint_ay);
  SetCorridorBenefitCostEstimate(candidate);
  candidate->reject_reason = CorridorRejectReason::kNone;
  candidate->geometric_candidate = 1;
  candidate->valid = 1;
}

// For an edge conflict, exact PC cardinality already provides the MDD
// certificate required by Algorithm 2 of generalized corridor reasoning:
// forbidding either timed directed edge leaves no equal-cost path, so both
// endpoint layers are singletons for both agents.  The later earliest-arrival
// and bypass probes still decide whether the two range constraints are safe
// and exclude the current paths.
__device__ void DetectPseudoCorridorForCardinalEdge(
    GPUCBSData *data, const ConflictCandidate &conflict,
    ConflictCardinality classification,
    CorridorConflictCandidate *candidate) {
  if (conflict.type != ConflictCandidateType::kEdge ||
      classification != ConflictCardinality::kCardinal) {
    return;
  }
  if (data->corridor_topology->CorridorId(conflict.x1, conflict.y1) >= 0 ||
      data->corridor_topology->CorridorId(conflict.x2, conflict.y2) >= 0 ||
      abs(conflict.x1 - conflict.x2) +
              abs(conflict.y1 - conflict.y2) !=
          1) {
    return;
  }

  const int agents[2] = {conflict.agent1, conflict.agent2};
  for (int index = 0; index < 2; ++index) {
    const int goal_x = data->agent_list->goal_x(agents[index]);
    const int goal_y = data->agent_list->goal_y(agents[index]);
    if (SameLocation(goal_x, goal_y, conflict.x1, conflict.y1) ||
        SameLocation(goal_x, goal_y, conflict.x2, conflict.y2)) {
      candidate->reject_reason =
          CorridorRejectReason::kTerminalOnCorridor;
      return;
    }
  }

  candidate->agent[0] = conflict.agent1;
  candidate->agent[1] = conflict.agent2;
  candidate->traversal[0] = {
      conflict.x1, conflict.y1, conflict.x2, conflict.y2,
      conflict.time, conflict.time + 1, 1, 0};
  candidate->traversal[1] = {
      conflict.x2, conflict.y2, conflict.x1, conflict.y1,
      conflict.time, conflict.time + 1, 1, 0};
  candidate->corridor_id = -1;
  candidate->corridor_length = 1;
  candidate->blocked_x1 = conflict.x1;
  candidate->blocked_y1 = conflict.y1;
  candidate->blocked_x2 = conflict.x2;
  candidate->blocked_y2 = conflict.y2;
  candidate->earliest_arrival[0] = INT_MAX;
  candidate->earliest_arrival[1] = INT_MAX;
  candidate->bypass_arrival[0] = INT_MAX;
  candidate->bypass_arrival[1] = INT_MAX;
  candidate->range_end[0] = -1;
  candidate->range_end[1] = -1;
  candidate->subtype = CorridorSubtype::kPseudo;
  candidate->mdd_validation_pending = 0;
  candidate->canonical_key = PseudoCorridorCanonicalKey(
      data, candidate->agent, conflict.x1, conflict.y1,
      conflict.x2, conflict.y2);
  SetCorridorBenefitCostEstimate(candidate);
  candidate->reject_reason = CorridorRejectReason::kNone;
  candidate->safe_interval_candidate = 0;
  candidate->geometric_candidate = 1;
  candidate->valid = 1;
}

// A cardinal vertex conflict proves that the conflict layer t is a singleton
// in both MDDs.  Algorithm 2 additionally requires singleton layers t-1 and
// t+1.  This function performs only the cheap path-geometry prefilter and
// marks the candidate for four bounded same-cost probes after Top-K reduction.
__device__ void PreparePseudoCorridorForCardinalVertex(
    GPUCBSData *data, int current_node_id,
    const ConflictCandidate &conflict,
    ConflictCardinality classification,
    CorridorConflictCandidate *candidate) {
  if (conflict.type != ConflictCandidateType::kVertex ||
      classification != ConflictCardinality::kCardinal ||
      conflict.time <= 0 ||
      data->corridor_topology->CorridorId(conflict.x1, conflict.y1) >= 0) {
    return;
  }

  const HLNode &node = data->hl_node_pool->GetData(current_node_id);
  const int agents[2] = {conflict.agent1, conflict.agent2};
  int previous_x[2];
  int previous_y[2];
  int next_x[2];
  int next_y[2];
  for (int index = 0; index < 2; ++index) {
    const Range path_range = data->agent_path_pool->GetData(
        node.agent_path_range.l + agents[index]);
    if (conflict.time + 1 >= path_range.Length()) return;
    GetPathLocation(data->path_pool, path_range, conflict.time - 1,
                    &previous_x[index], &previous_y[index]);
    GetPathLocation(data->path_pool, path_range, conflict.time + 1,
                    &next_x[index], &next_y[index]);
  }

  // Both agents must traverse the same length-one pseudo corridor in
  // opposite directions around the vertex conflict.
  if (!SameLocation(previous_x[0], previous_y[0],
                    next_x[1], next_y[1]) ||
      !SameLocation(previous_x[1], previous_y[1],
                    next_x[0], next_y[0]) ||
      abs(previous_x[0] - conflict.x1) +
              abs(previous_y[0] - conflict.y1) !=
          1 ||
      abs(previous_x[1] - conflict.x1) +
              abs(previous_y[1] - conflict.y1) !=
          1 ||
      data->corridor_topology->CorridorId(previous_x[0],
                                           previous_y[0]) >= 0) {
    return;
  }

  for (int index = 0; index < 2; ++index) {
    const int goal_x = data->agent_list->goal_x(agents[index]);
    const int goal_y = data->agent_list->goal_y(agents[index]);
    if (SameLocation(goal_x, goal_y, conflict.x1, conflict.y1) ||
        SameLocation(goal_x, goal_y, previous_x[0], previous_y[0])) {
      candidate->reject_reason =
          CorridorRejectReason::kTerminalOnCorridor;
      return;
    }
  }

  candidate->agent[0] = conflict.agent1;
  candidate->agent[1] = conflict.agent2;
  candidate->traversal[0] = {
      previous_x[0], previous_y[0], conflict.x1, conflict.y1,
      conflict.time - 1, conflict.time, 1, 0};
  candidate->traversal[1] = {
      conflict.x1, conflict.y1, previous_x[0], previous_y[0],
      conflict.time, conflict.time + 1, 1, 0};
  candidate->corridor_id = -1;
  candidate->corridor_length = 1;
  candidate->blocked_x1 = previous_x[0];
  candidate->blocked_y1 = previous_y[0];
  candidate->blocked_x2 = conflict.x1;
  candidate->blocked_y2 = conflict.y1;
  candidate->earliest_arrival[0] = INT_MAX;
  candidate->earliest_arrival[1] = INT_MAX;
  candidate->bypass_arrival[0] = INT_MAX;
  candidate->bypass_arrival[1] = INT_MAX;
  candidate->range_end[0] = -1;
  candidate->range_end[1] = -1;
  candidate->subtype = CorridorSubtype::kPseudo;
  candidate->mdd_validation_pending = 1;
  candidate->canonical_key = PseudoCorridorCanonicalKey(
      data, candidate->agent, previous_x[0], previous_y[0],
      conflict.x1, conflict.y1);
  SetCorridorBenefitCostEstimate(candidate);
  candidate->reject_reason = CorridorRejectReason::kNone;
  candidate->safe_interval_candidate = 0;
  candidate->geometric_candidate = 1;
  candidate->valid = 0;
}

__global__ void DetectCorridorConflict(GPUCBSData *data,
                                       int current_node_id,
                                       CorridorConflictCandidate *candidate) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  candidate->valid = 0;
  candidate->geometric_candidate = 0;
  candidate->safe_interval_candidate = 0;
  candidate->corridor_id = -1;
  if (data->conflict_state != ConflictState::kVertexConflict &&
      data->conflict_state != ConflictState::kEdgeConflict) {
    return;
  }
  DetectCorridorConflictForStandardCandidate(
      data, current_node_id, data->conflict[0], data->conflict[1],
      data->conflict[2], data->conflict[3], data->conflict[4],
      data->conflict[5], data->conflict[6],
      data->conflict_state == ConflictState::kEdgeConflict, candidate);
}

__global__ void PrepareJointCorridorConflict(
    GPUCBSData *data, int current_node_id,
    const ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    CorridorConflictCandidate *candidate) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  const unsigned int selected_index =
      probe_pool->joint_best_candidate_index;
  if (probe_pool->joint_selection_applied != 0 &&
      selected_index <
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    *candidate = corridor_annotations[selected_index];
    return;
  }

  // Overflow or incomplete PC classification keeps the original CBS
  // conflict. Preserve the ordinary corridor fallback in that case.
  candidate->valid = 0;
  candidate->geometric_candidate = 0;
  candidate->safe_interval_candidate = 0;
  candidate->corridor_id = -1;
  if (data->conflict_state != ConflictState::kVertexConflict &&
      data->conflict_state != ConflictState::kEdgeConflict) {
    return;
  }
  DetectCorridorConflictForStandardCandidate(
      data, current_node_id, data->conflict[0], data->conflict[1],
      data->conflict[2], data->conflict[3], data->conflict[4],
      data->conflict[5], data->conflict[6],
      data->conflict_state == ConflictState::kEdgeConflict, candidate);
}

__global__ void ProbeCorridorTravelTimes(
    GPUCBSData *data, int current_node_id,
    const CorridorConflictCandidate *candidates, int candidate_count,
    bool block_corridor_edge, int dimx, int dimy, int cell_count,
    int *reachability,
    const int *unblocked_arrival, int *result) {
  const int candidate_id = blockIdx.x / 2;
  const int probe_id = blockIdx.x % 2;
  if (candidate_id >= candidate_count) return;
  const CorridorConflictCandidate *candidate =
      candidates + candidate_id;
  const int result_id = 2 * candidate_id + probe_id;
  const int tid = threadIdx.x;
  int *current =
      reachability + (candidate_id * 4 + probe_id * 2) * cell_count;
  int *next = current + cell_count;
  for (int cell = tid; cell < cell_count; cell += blockDim.x) {
    current[cell] = 0;
    next[cell] = 0;
  }
  if (tid == 0) result[result_id] = -1;
  __syncthreads();

  if (candidate->valid == 0) {
    if (tid == 0) result[result_id] = INT_MAX;
    return;
  }

  const int agent_id = candidate->agent[probe_id];
  const HLNode &node = data->hl_node_pool->GetData(current_node_id);
  const ConstraintRange ranges =
      data->agent_constraint_range_pool->GetData(
          node.agent_constraint_range.l + agent_id);
  const int start_x = data->agent_list->start_x(agent_id);
  const int start_y = data->agent_list->start_y(agent_id);
  const int target_x = candidate->traversal[probe_id].exit_x;
  const int target_y = candidate->traversal[probe_id].exit_y;
  int horizon = candidate->traversal[probe_id].exit_time;
  if (block_corridor_edge) {
    const int other_arrival =
        unblocked_arrival[2 * candidate_id + 1 - probe_id];
    horizon = other_arrival == INT_MAX
                  ? -1
                  : other_arrival + candidate->corridor_length;
  }
  if (horizon < 0) {
    if (tid == 0) result[result_id] = INT_MAX;
    return;
  }

  if (tid == 0) {
    const bool start_restricted =
        data->vertex_constraints_pool->IsVcRestricted(
            ranges.vc.l, ranges.vc.r, 0, start_x, start_y) ||
        data->corridor_constraints_pool->IsRestricted(
            ranges.cc.l, ranges.cc.r, 0, start_x, start_y);
    if (start_restricted) {
      result[result_id] = INT_MAX;
    } else {
      current[start_x * dimy + start_y] = 1;
      if (SameLocation(start_x, start_y, target_x, target_y)) {
        result[result_id] = 0;
      }
    }
  }
  __syncthreads();
  if (result[result_id] != -1) return;

  const int direction_x[5] = {1, 0, 0, -1, 0};
  const int direction_y[5] = {0, 1, -1, 0, 0};
  for (int time = 0; time < horizon; ++time) {
    for (int cell = tid; cell < cell_count; cell += blockDim.x) {
      next[cell] = 0;
    }
    __syncthreads();

    for (int cell = tid; cell < cell_count; cell += blockDim.x) {
      if (current[cell] == 0) continue;
      const int x = cell / dimy;
      const int y = cell % dimy;
      for (int direction = 0; direction < 5; ++direction) {
        const int next_x = x + direction_x[direction];
        const int next_y = y + direction_y[direction];
        if (next_x < 0 || next_x >= dimx ||
            next_y < 0 || next_y >= dimy ||
            !data->env->LocationVaild(next_x, next_y)) {
          continue;
        }
        if (data->vertex_constraints_pool->IsVcRestricted(
                ranges.vc.l, ranges.vc.r, time + 1, next_x, next_y) ||
            data->edge_constraints_pool->IsEcRestricted(
                ranges.ec.l, ranges.ec.r, time, x, y, next_x, next_y) ||
            data->corridor_constraints_pool->IsRestricted(
                ranges.cc.l, ranges.cc.r, time + 1, next_x, next_y)) {
          continue;
        }
        if (block_corridor_edge &&
            ((SameLocation(x, y, candidate->blocked_x1,
                           candidate->blocked_y1) &&
              SameLocation(next_x, next_y, candidate->blocked_x2,
                           candidate->blocked_y2)) ||
             (SameLocation(x, y, candidate->blocked_x2,
                           candidate->blocked_y2) &&
              SameLocation(next_x, next_y, candidate->blocked_x1,
                           candidate->blocked_y1)))) {
          continue;
        }
        atomicExch(next + next_x * dimy + next_y, 1);
      }
    }
    __syncthreads();
    if (tid == 0 && next[target_x * dimy + target_y] != 0) {
      result[result_id] = time + 1;
    }
    __syncthreads();
    int *swap = current;
    current = next;
    next = swap;
    if (result[result_id] != -1) break;
  }
  if (tid == 0 && result[result_id] == -1) {
    result[result_id] = INT_MAX;
  }
}

__global__ void FinalizeCorridorConflict(
    GPUCBSData *data, CorridorConflictCandidate *candidates,
    int candidate_count,
    const int *earliest_arrival, const int *bypass_arrival,
    bool apply_corridor_pruning, ConflictProbeTaskPool *probe_pool) {
  const int candidate_id = blockIdx.x * blockDim.x + threadIdx.x;
  if (candidate_id >= candidate_count) return;
  CorridorConflictCandidate *candidate = candidates + candidate_id;
  if (candidate->valid == 0) return;
  if (probe_pool != nullptr) {
    atomicAdd(&probe_pool->corridor_topk_validated_count, 1u);
  }
  const int first = earliest_arrival[2 * candidate_id];
  const int second = earliest_arrival[2 * candidate_id + 1];
  if (first == INT_MAX || second == INT_MAX) {
    candidate->reject_reason =
        CorridorRejectReason::kEarliestArrivalInvalid;
    candidate->valid = 0;
    return;
  }
  if (abs(first - second) > candidate->corridor_length) {
    candidate->reject_reason = CorridorRejectReason::kArrivalGapTooLarge;
    candidate->valid = 0;
    return;
  }
  // Conservative optimality certificate: the standard corridor instance
  // uses current shortest paths that reach their respective exit endpoints
  // at the exact constrained earliest-arrival times.  If a goal-shortest path
  // reaches an exit later than the independently probed earliest arrival, the
  // situation is left to the ordinary CBS split instead of treating it as a
  // base corridor case.
  if (candidate->traversal[0].exit_time != first ||
      candidate->traversal[1].exit_time != second) {
    candidate->reject_reason =
        CorridorRejectReason::kCurrentExitNotEarliest;
    candidate->valid = 0;
    return;
  }
  const int first_bypass = bypass_arrival[2 * candidate_id];
  const int second_bypass = bypass_arrival[2 * candidate_id + 1];
  if (first_bypass <= first || second_bypass <= second) {
    candidate->reject_reason = CorridorRejectReason::kBypassNotUseful;
    candidate->valid = 0;
    return;
  }

  const int first_pair_bound = second + candidate->corridor_length;
  const int second_pair_bound = first + candidate->corridor_length;
  const int first_range_end =
      first_bypass == INT_MAX ? first_pair_bound
                              : min(first_bypass - 1, first_pair_bound);
  const int second_range_end =
      second_bypass == INT_MAX ? second_pair_bound
                               : min(second_bypass - 1, second_pair_bound);
  if (first_range_end < 0 || second_range_end < 0 ||
      first_range_end == INT_MAX || second_range_end == INT_MAX) {
    candidate->reject_reason = CorridorRejectReason::kInvalidRange;
    candidate->valid = 0;
    return;
  }
  candidate->safe_interval_candidate = 1;
  if (probe_pool != nullptr) {
    atomicAdd(&probe_pool->corridor_topk_safe_count, 1u);
  }
  if (candidate->traversal[0].exit_time > first_range_end ||
      candidate->traversal[1].exit_time > second_range_end) {
    candidate->reject_reason =
        CorridorRejectReason::kCurrentPathNotExcluded;
    candidate->valid = 0;
    return;
  }

  candidate->earliest_arrival[0] = first;
  candidate->earliest_arrival[1] = second;
  candidate->bypass_arrival[0] = first_bypass;
  candidate->bypass_arrival[1] = second_bypass;
  candidate->range_end[0] = first_range_end;
  candidate->range_end[1] = second_range_end;
  candidate->reject_reason = CorridorRejectReason::kNone;
  if (probe_pool != nullptr) {
    atomicAdd(&probe_pool->corridor_topk_accepted_count, 1u);
  }
  if (apply_corridor_pruning && candidate_count == 1) {
    data->conflict_state = ConflictState::kCorridorConflict;
  }
}

namespace {

enum class GACBSMemoryFailure {
  kNone,
  kAlgorithmPool,
  kCudaRuntime,
};

GACBSMemoryFailure CheckGACBSMemoryFailure(bool* gpu_is_out_of_memory) {
  bool cpu_is_out_of_memory = false;
  const cudaError_t status = cudaMemcpy(
      &cpu_is_out_of_memory, gpu_is_out_of_memory,
      sizeof(cpu_is_out_of_memory), cudaMemcpyDeviceToHost);
  if (status == cudaErrorMemoryAllocation) {
    // Clear the asynchronous CUDA error before freeing the run's resources.
    cudaGetLastError();
    return GACBSMemoryFailure::kCudaRuntime;
  }
  CHECK(status);
  return cpu_is_out_of_memory ? GACBSMemoryFailure::kAlgorithmPool
                              : GACBSMemoryFailure::kNone;
}

void RecordGACBSMemoryFailure(GACBSMemoryFailure failure,
                              const char* stage) {
  if (failure == GACBSMemoryFailure::kNone) return;
  Statistics::GetInstance().SetGACBSOutOfMemory(
      failure == GACBSMemoryFailure::kCudaRuntime ? "cuda_runtime"
                                                   : "algorithm_pool",
      stage);
}

struct HostHLStateFingerprint {
  unsigned long long primary;
  unsigned long long secondary;
  int constraint_atom_count;
  int node_id;
};

struct HLStateFingerprintGroup {
  size_t begin;
  size_t end;
  size_t first_pair_offset;
};

bool SameFingerprint(const HostHLStateFingerprint &lhs,
                     const HostHLStateFingerprint &rhs) {
  return lhs.primary == rhs.primary && lhs.secondary == rhs.secondary &&
         lhs.constraint_atom_count == rhs.constraint_atom_count;
}

bool FingerprintLess(const HostHLStateFingerprint &lhs,
                     const HostHLStateFingerprint &rhs) {
  if (lhs.primary != rhs.primary) return lhs.primary < rhs.primary;
  if (lhs.secondary != rhs.secondary) return lhs.secondary < rhs.secondary;
  if (lhs.constraint_atom_count != rhs.constraint_atom_count) {
    return lhs.constraint_atom_count < rhs.constraint_atom_count;
  }
  return lhs.node_id < rhs.node_id;
}

std::vector<unsigned char> CompareExactHLStatePairs(
    GPUCBSData *data, const std::vector<HLStatePair> &pairs) {
  std::vector<unsigned char> same_state(pairs.size(), 0);
  if (pairs.empty()) return same_state;

  HLStatePair *gpu_pairs;
  unsigned char *gpu_same_state;
  CHECK(cudaMalloc(&gpu_pairs, pairs.size() * sizeof(HLStatePair)));
  CHECK(cudaMalloc(&gpu_same_state, pairs.size() * sizeof(unsigned char)));
  CHECK(cudaMemcpy(gpu_pairs, pairs.data(),
                   pairs.size() * sizeof(HLStatePair),
                   cudaMemcpyHostToDevice));
  constexpr int kAuditBlockSize = 256;
  const int grid_size = static_cast<int>(
      (pairs.size() + kAuditBlockSize - 1) / kAuditBlockSize);
  CompareHLConstraintStatePairs<<<grid_size, kAuditBlockSize>>>(
      data, gpu_pairs, static_cast<int>(pairs.size()), gpu_same_state);
  CHECK(cudaMemcpy(same_state.data(), gpu_same_state,
                   pairs.size() * sizeof(unsigned char),
                   cudaMemcpyDeviceToHost));
  CHECK(cudaFree(gpu_pairs));
  CHECK(cudaFree(gpu_same_state));
  return same_state;
}

void AuditExactHLConstraintStates(GPUCBSData *data, int node_count) {
  const auto audit_start = std::chrono::steady_clock::now();
  std::uint64_t exact_unique_state_count = 0;
  std::uint64_t exact_duplicate_count = 0;
  std::uint64_t signature_candidate_group_count = 0;
  std::uint64_t fingerprint_collision_group_count = 0;
  std::uint64_t fingerprint_collision_node_count = 0;
  std::uint64_t exact_compare_pair_count = 0;
  std::uint64_t constraint_atom_sum = 0;
  std::uint64_t constraint_atom_max = 0;
  bool self_check_passed = false;
  bool distinct_check_performed = false;
  bool distinct_check_passed = false;

  if (node_count > 0) {
    HLStateFingerprint *gpu_fingerprints;
    CHECK(cudaMalloc(&gpu_fingerprints,
                     static_cast<size_t>(node_count) *
                         sizeof(HLStateFingerprint)));
    constexpr int kAuditBlockSize = 256;
    const int grid_size = (node_count + kAuditBlockSize - 1) /
                          kAuditBlockSize;
    ComputeHLStateFingerprints<<<grid_size, kAuditBlockSize>>>(
        data, gpu_fingerprints, node_count);

    std::vector<HLStateFingerprint> gpu_fingerprint_values(node_count);
    CHECK(cudaMemcpy(gpu_fingerprint_values.data(), gpu_fingerprints,
                     static_cast<size_t>(node_count) *
                         sizeof(HLStateFingerprint),
                     cudaMemcpyDeviceToHost));
    CHECK(cudaFree(gpu_fingerprints));

    const std::vector<unsigned char> self_check = CompareExactHLStatePairs(
        data, std::vector<HLStatePair>{HLStatePair{0, 0}});
    self_check_passed = self_check.size() == 1 && self_check[0] != 0;
    for (int node_id = 1; node_id < node_count; ++node_id) {
      const HLStateFingerprint &first = gpu_fingerprint_values[0];
      const HLStateFingerprint &candidate =
          gpu_fingerprint_values[node_id];
      if (first.primary == candidate.primary &&
          first.secondary == candidate.secondary &&
          first.constraint_atom_count == candidate.constraint_atom_count) {
        continue;
      }
      const std::vector<unsigned char> distinct_check =
          CompareExactHLStatePairs(
              data, std::vector<HLStatePair>{HLStatePair{0, node_id}});
      distinct_check_performed = true;
      distinct_check_passed =
          distinct_check.size() == 1 && distinct_check[0] == 0;
      break;
    }

    std::vector<HostHLStateFingerprint> fingerprints;
    fingerprints.reserve(node_count);
    for (int node_id = 0; node_id < node_count; ++node_id) {
      const HLStateFingerprint fingerprint = gpu_fingerprint_values[node_id];
      fingerprints.push_back(HostHLStateFingerprint{
          fingerprint.primary, fingerprint.secondary,
          fingerprint.constraint_atom_count, node_id});
      const std::uint64_t atom_count =
          fingerprint.constraint_atom_count < 0 ? 0 :
          static_cast<std::uint64_t>(fingerprint.constraint_atom_count);
      constraint_atom_sum += atom_count;
      constraint_atom_max = std::max(constraint_atom_max, atom_count);
    }
    std::sort(fingerprints.begin(), fingerprints.end(), FingerprintLess);

    std::vector<HLStateFingerprintGroup> candidate_groups;
    std::vector<HLStatePair> first_pass_pairs;
    for (size_t begin = 0; begin < fingerprints.size();) {
      size_t end = begin + 1;
      while (end < fingerprints.size() &&
             SameFingerprint(fingerprints[begin], fingerprints[end])) {
        ++end;
      }
      if (end - begin > 1) {
        const size_t pair_offset = first_pass_pairs.size();
        const int first_node_id = fingerprints[begin].node_id;
        for (size_t index = begin + 1; index < end; ++index) {
          first_pass_pairs.push_back(
              HLStatePair{first_node_id, fingerprints[index].node_id});
        }
        candidate_groups.push_back(
            HLStateFingerprintGroup{begin, end, pair_offset});
      }
      begin = end;
    }

    exact_unique_state_count = static_cast<std::uint64_t>(node_count);
    signature_candidate_group_count = candidate_groups.size();
    exact_compare_pair_count = first_pass_pairs.size();
    const std::vector<unsigned char> first_pass_results =
        CompareExactHLStatePairs(data, first_pass_pairs);

    for (const HLStateFingerprintGroup &group : candidate_groups) {
      std::vector<int> unresolved_nodes;
      const size_t candidate_count = group.end - group.begin - 1;
      for (size_t offset = 0; offset < candidate_count; ++offset) {
        const int node_id = fingerprints[group.begin + offset + 1].node_id;
        if (first_pass_results[group.first_pair_offset + offset] != 0) {
          ++exact_duplicate_count;
        } else {
          unresolved_nodes.push_back(node_id);
        }
      }
      if (unresolved_nodes.empty()) continue;

      ++fingerprint_collision_group_count;
      fingerprint_collision_node_count += unresolved_nodes.size();
      std::vector<int> residual_representatives;
      for (const int node_id : unresolved_nodes) {
        if (residual_representatives.empty()) {
          residual_representatives.push_back(node_id);
          continue;
        }

        std::vector<HLStatePair> residual_pairs;
        residual_pairs.reserve(residual_representatives.size());
        for (const int representative : residual_representatives) {
          residual_pairs.push_back(HLStatePair{representative, node_id});
        }
        exact_compare_pair_count += residual_pairs.size();
        const std::vector<unsigned char> residual_results =
            CompareExactHLStatePairs(data, residual_pairs);
        bool is_duplicate = false;
        for (const unsigned char is_same : residual_results) {
          if (is_same != 0) {
            is_duplicate = true;
            break;
          }
        }
        if (is_duplicate) {
          ++exact_duplicate_count;
        } else {
          residual_representatives.push_back(node_id);
        }
      }
    }
    exact_unique_state_count -= exact_duplicate_count;
  }

  const auto audit_end = std::chrono::steady_clock::now();
  const double audit_time_seconds =
      std::chrono::duration_cast<std::chrono::duration<double>>(
          audit_end - audit_start)
          .count();
  Statistics::GetInstance().SetHighLevelStateAudit(
      audit_time_seconds, node_count < 0 ? 0 :
      static_cast<std::uint64_t>(node_count), exact_unique_state_count,
      exact_duplicate_count, signature_candidate_group_count,
      fingerprint_collision_group_count, fingerprint_collision_node_count,
      exact_compare_pair_count, constraint_atom_sum, constraint_atom_max,
      self_check_passed, distinct_check_performed, distinct_check_passed);
}

struct HLSplitImpactPair {
  int parent_cost;
  bool is_vertex_conflict;
  bool is_corridor_conflict;
  int conflict_time;
  bool child_seen[2] = {false, false};
  bool child_has_path[2] = {false, false};
  int child_cost[2] = {-1, -1};
  bool classified = false;
};

class HLSplitImpactCollector {
 public:
  void RegisterSplit(int parent_node_id, int parent_cost,
                     bool is_vertex_conflict, bool is_corridor_conflict,
                     int conflict_time) {
    const auto inserted = splits_.emplace(
        parent_node_id,
        HLSplitImpactPair{parent_cost, is_vertex_conflict,
                          is_corridor_conflict, conflict_time});
    if (!inserted.second) {
      // A high-level node is split at most once. Keep the original record if
      // an unexpected duplicate is encountered, without perturbing search.
      ++audit_.orphan_child_results;
      return;
    }
    ++audit_.split_pairs_started;
  }

  void RecordChild(const HLSplitChildReplanResult& result) {
    const auto split = splits_.find(result.parent_node_id);
    if (split == splits_.end()) {
      ++audit_.orphan_child_results;
      return;
    }
    HLSplitImpactPair& pair = split->second;
    if (result.child_index < 0 || result.child_index > 1) {
      ++audit_.invalid_child_index_results;
      return;
    }
    if (pair.child_seen[result.child_index]) {
      ++audit_.duplicate_child_results;
      return;
    }
    if (result.parent_cost != pair.parent_cost ||
        result.split_is_vertex_conflict != pair.is_vertex_conflict ||
        result.split_is_corridor_conflict != pair.is_corridor_conflict ||
        result.split_conflict_time != pair.conflict_time) {
      ++audit_.parent_cost_mismatch_results;
    }

    const int child_index = result.child_index;
    pair.child_seen[child_index] = true;
    pair.child_has_path[child_index] = result.has_path;
    pair.child_cost[child_index] = result.child_cost;
    ++audit_.child_results_observed;
    if (!result.has_path) {
      ++audit_.infeasible_children;
    } else {
      ++audit_.feasible_children;
      if (result.child_cost > pair.parent_cost) {
        ++audit_.cost_increase_children;
      } else if (result.child_cost == pair.parent_cost) {
        ++audit_.cost_unchanged_children;
      } else {
        ++audit_.cost_decrease_children;
      }
    }

    if (pair.child_seen[0] && pair.child_seen[1] && !pair.classified) {
      pair.classified = true;
      ++audit_.split_pairs_completed;
      const bool first_increases_or_fails =
          !pair.child_has_path[0] || pair.child_cost[0] > pair.parent_cost;
      const bool second_increases_or_fails =
          !pair.child_has_path[1] || pair.child_cost[1] > pair.parent_cost;
      HighLevelConflictImpactClass impact_class;
      if (first_increases_or_fails && second_increases_or_fails) {
        impact_class = HighLevelConflictImpactClass::kCardinal;
        ++audit_.cardinal_conflicts;
        if (pair.is_corridor_conflict) {
          ++audit_.corridor_cardinal_conflicts;
        } else if (pair.is_vertex_conflict) {
          ++audit_.vertex_cardinal_conflicts;
        } else {
          ++audit_.edge_cardinal_conflicts;
        }
      } else if (first_increases_or_fails || second_increases_or_fails) {
        impact_class = HighLevelConflictImpactClass::kSemiCardinal;
        ++audit_.semi_cardinal_conflicts;
        if (pair.is_corridor_conflict) {
          ++audit_.corridor_semi_cardinal_conflicts;
        } else if (pair.is_vertex_conflict) {
          ++audit_.vertex_semi_cardinal_conflicts;
        } else {
          ++audit_.edge_semi_cardinal_conflicts;
        }
      } else {
        impact_class = HighLevelConflictImpactClass::kNonCardinal;
        ++audit_.non_cardinal_conflicts;
        if (pair.is_corridor_conflict) {
          ++audit_.corridor_non_cardinal_conflicts;
        } else if (pair.is_vertex_conflict) {
          ++audit_.vertex_non_cardinal_conflicts;
        } else {
          ++audit_.edge_non_cardinal_conflicts;
        }
      }
      samples_.push_back(HighLevelConflictImpactSample{
          result.parent_node_id, pair.parent_cost, pair.conflict_time,
          pair.is_vertex_conflict, pair.is_corridor_conflict,
          {pair.child_has_path[0], pair.child_has_path[1]},
          {pair.child_cost[0], pair.child_cost[1]}, impact_class});
    }
  }

  HighLevelConflictImpactAudit Finalize() const {
    HighLevelConflictImpactAudit result = audit_;
    result.split_pairs_incomplete =
        result.split_pairs_started - result.split_pairs_completed;
    return result;
  }

  const std::vector<HighLevelConflictImpactSample>& samples() const {
    return samples_;
  }

 private:
  std::unordered_map<int, HLSplitImpactPair> splits_;
  HighLevelConflictImpactAudit audit_;
  std::vector<HighLevelConflictImpactSample> samples_;
};

}  // namespace

bool GPUCBS::Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) {
  const bool topk_configuration_valid =
      !enable_corridor_topk_selection_ ||
      (enable_corridor_reasoning_ && enable_corridor_pruning_ &&
       enable_conflict_candidate_enumeration_ &&
       (!corridor_topk_requires_pc_classification_ ||
        enable_conflict_prioritization_));
  if (!topk_configuration_valid) {
    return false;
  }
  Statistics::GetInstance().Reset();
  Statistics::GetInstance().SetInitialLowLevelTaskCount(agents.size());
  Statistics::GetInstance().SetGACBSCorridorReasoningEnabled(
      enable_corridor_reasoning_);
  Statistics::GetInstance().SetGACBSCorridorPruningEnabled(
      enable_corridor_pruning_);
  Statistics::GetInstance().SetGACBSConflictCandidateEnumerationEnabled(
      enable_conflict_candidate_enumeration_,
      enable_conflict_candidate_enumeration_
          ? kConflictCandidatePoolCapacity
          : 0,
      enable_conflict_prioritization_);
  Statistics::GetInstance().SetGACBSJointCandidateSelectionEnabled(
      enable_joint_candidate_selection_);
  Statistics::GetInstance().SetGACBSCorridorTopKEnabled(
      enable_corridor_topk_selection_, corridor_top_k_,
      corridor_topk_policy_ == CorridorTopKPolicy::kAdaptive);
  const bool legacy_gacbs_baseline =
      !enable_corridor_reasoning_ && !enable_corridor_pruning_ &&
      !enable_conflict_candidate_enumeration_ &&
      !enable_conflict_prioritization_ &&
      !enable_joint_candidate_selection_ &&
      !enable_corridor_topk_selection_;
  Statistics::GetInstance().SetGACBSBaselineAudit(
      legacy_gacbs_baseline, legacy_gacbs_baseline);

  int grid_dim = GRID_DIM;
  int block_dim = BLOCK_DIM;
  int path_capacity = PATH_CAPACITY;

  const double pool_scale = static_cast<double>(GACBS_POOL_SCALE);
  const auto scale_capacity = [pool_scale](int capacity) {
    return std::max(capacity,
                    static_cast<int>(capacity * pool_scale + 0.5));
  };

  int hl_max_node_num = scale_capacity(100000);

  int task_num = std::max(static_cast<int>(agents.size()), GRID_DIM);

  int ll_heap_size = scale_capacity(2e9/(grid_dim*block_dim));
  int ll_node_pool_size = scale_capacity(2e8/(grid_dim));
  int average_constraint_size = 20;
  int average_corridor_constraint_size = 4;
  int ll_hash_fun_num = 3;
  int ll_hash_num = scale_capacity(1003001);

  GPUCBSData cpu_data;

  NEW1(HLHeap, cpu_data, hl_heap, hl_max_node_num);
  NEW1(HLNodePool, cpu_data, hl_node_pool, hl_max_node_num);

  NEW3(VertexOccupancy, cpu_data, vertex_occupancy, grid_dim, env_.dimx(),
       env_.dimy());
  NEW4(EdgeOccupancy, cpu_data, edge_occupancy, grid_dim, env_.dimx(),
       env_.dimy(), 5);

  NEW1(TaskList, cpu_data, task_list, task_num);
  NEW_ENV(cpu_data, env, env_);
  CorridorTopology cpu_corridor_topology(
      env_.dimx(), env_.dimy(), env_.is_obstacle());
  CHECK(cudaMalloc(&cpu_data.corridor_topology, sizeof(CorridorTopology)));
  CHECK(cudaMemcpy(cpu_data.corridor_topology, &cpu_corridor_topology,
                   sizeof(CorridorTopology), cudaMemcpyHostToDevice));
  Statistics::GetInstance().SetGACBSCorridorTopologyStats(
      cpu_corridor_topology.corridor_count(),
      cpu_corridor_topology.interior_cell_count(),
      cpu_corridor_topology.max_length());
  NEW1(AgentList, cpu_data, agent_list, agents);

  NEW1(AgentPathPool, cpu_data, agent_path_pool,
       hl_max_node_num * agents.size());
  NEW1(PathPool, cpu_data, path_pool,
       (hl_max_node_num + agents.size()) * path_capacity);
  NEW2(TmpPathList, cpu_data, tmp_path_list, grid_dim, path_capacity);
  NEW1(AgentConstraintRangePool, cpu_data, agent_constraint_range_pool,
       hl_max_node_num * agents.size());
  NEW1(VertexConstraintsPool, cpu_data, vertex_constraints_pool,
       average_constraint_size * hl_max_node_num);
  NEW1(EdgeConstraintsPool, cpu_data, edge_constraints_pool,
       average_constraint_size * hl_max_node_num);
  NEW1(CorridorConstraintsPool, cpu_data, corridor_constraints_pool,
       average_corridor_constraint_size * hl_max_node_num);

  NEW3(LLHeapSet, cpu_data, ll_heap_set, grid_dim, block_dim, ll_heap_size);
  NEW2(LLNodePool, cpu_data, ll_node_pool, grid_dim, ll_node_pool_size);
  NEW2(LLNodePool, cpu_data, ll_tmp_node_pool, grid_dim, block_dim*5);
  NEW3(LLHashSet, cpu_data, ll_hash_set, grid_dim, ll_hash_fun_num,
       ll_hash_num);
  NEW3(LLExpandList, cpu_data, ll_expand_list, grid_dim, block_dim, 5);

  NEW_CURAND_STATES(cpu_data, curand_states, grid_dim*block_dim);
  SetupRandomSeed<<<grid_dim, block_dim>>>(random_seed_,
                                             cpu_data.curand_states);

  NEW_GPU_CBS_DATA(GPUCBSData, gpu_data, cpu_data);

  if (collect_diagnostics_) {
    bool corridor_constraint_self_test_passed = false;
    bool *gpu_corridor_constraint_self_test_passed;
    CHECK(cudaMalloc(&gpu_corridor_constraint_self_test_passed, sizeof(bool)));
    TestCorridorConstraintPrimitive<<<1, 1>>>(
        gpu_data, gpu_corridor_constraint_self_test_passed);
    CHECK(cudaMemcpy(&corridor_constraint_self_test_passed,
                     gpu_corridor_constraint_self_test_passed, sizeof(bool),
                     cudaMemcpyDeviceToHost));
    CHECK(cudaFree(gpu_corridor_constraint_self_test_passed));
    Statistics::GetInstance().SetGACBSCorridorConstraintSelfTestPassed(
        corridor_constraint_self_test_passed);
  }

  bool res = CoreSearch(agents, solution, gpu_data);

  if (collect_diagnostics_ &&
      !Statistics::GetInstance().gacbs_out_of_memory()) {
    GACBSResourceUsage cpu_resource_usage;
    GACBSResourceUsage *gpu_resource_usage;
    CHECK(cudaMalloc(&gpu_resource_usage, sizeof(GACBSResourceUsage)));
    SnapshotGACBSResourceUsage<<<1, 1>>>(gpu_data, gpu_resource_usage);
    CHECK(cudaMemcpy(&cpu_resource_usage, gpu_resource_usage,
                     sizeof(GACBSResourceUsage), cudaMemcpyDeviceToHost));
    Statistics::GetInstance().SetHighLevelResourceUsage(
        cpu_resource_usage.high_level_node_pool_size,
        cpu_resource_usage.agent_constraint_range_pool_size,
        cpu_resource_usage.agent_path_pool_size,
        cpu_resource_usage.vertex_constraint_pool_size,
        cpu_resource_usage.edge_constraint_pool_size,
        cpu_resource_usage.corridor_constraint_pool_size);
    // Candidate screening already performs bounded probes for every retained
    // conflict. Skip the unrelated post-search full CT duplicate audit in
    // this mode so its temporary comparison buffers do not compete for the
    // same diagnostic memory budget.
    if (!enable_conflict_candidate_enumeration_) {
      AuditExactHLConstraintStates(
          gpu_data, cpu_resource_usage.high_level_node_pool_size);
    }
    CHECK(cudaFree(gpu_resource_usage));
  }

  cudaFree(cpu_data.hl_heap);
  cudaFree(cpu_data.hl_node_pool);
  cudaFree(cpu_data.vertex_occupancy);
  cudaFree(cpu_data.edge_occupancy);
  cudaFree(cpu_data.task_list);
  cudaFree(cpu_data.agent_list);
  cudaFree(cpu_data.env);
  cudaFree(cpu_data.corridor_topology);
  cudaFree(cpu_data.agent_path_pool);
  cudaFree(cpu_data.path_pool);
  cudaFree(cpu_data.tmp_path_list);
  cudaFree(cpu_data.agent_constraint_range_pool);
  cudaFree(cpu_data.vertex_constraints_pool);
  cudaFree(cpu_data.edge_constraints_pool);
  cudaFree(cpu_data.corridor_constraints_pool);
  cudaFree(cpu_data.ll_heap_set);
  cudaFree(cpu_data.ll_node_pool);
  cudaFree(cpu_data.ll_hash_set);
  cudaFree(cpu_data.ll_tmp_node_pool);
  cudaFree(cpu_data.curand_states);
  cudaFree(gpu_data);
  return res;
}

__device__ void PrefixSum(int size, int *prefix_sum, int *temp) {
  int thread_num = blockDim.x;
  int tid = threadIdx.x;
  int base = 0;
  for (int base_id = 0; base_id < size; base_id += 2 * thread_num) {
    int n = min(size - base_id, 2 * thread_num);
    if (tid * 2 < n)
      temp[tid * 2] = prefix_sum[base_id+tid*2];
    else
      temp[tid * 2] = 0;
    if (tid * 2 + 1 < n)
      temp[tid * 2 + 1] = prefix_sum[base_id+tid*2+1];
    else
      temp[tid * 2 + 1] = 0;

    __syncthreads();

    for (unsigned int stride = 1; stride <= thread_num; stride *= 2) {
      int index = (tid + 1) * stride * 2 - 1;
      if (index < 2 * thread_num) temp[index] += temp[index - stride];
      __syncthreads();
    }

    for (unsigned int stride = thread_num / 2; stride > 0; stride /= 2) {
      int index = (threadIdx.x + 1) * stride * 2 - 1;
      if (index + stride < 2 * thread_num) temp[index + stride] += temp[index];
      __syncthreads();
    }
    if (tid * 2 < n)
      prefix_sum[base_id + tid * 2] = base + temp[tid * 2];
    if (tid * 2 + 1 < n)
      prefix_sum[base_id + tid * 2 + 1] = base + temp[tid * 2 + 1];
    base = base + temp[2 * thread_num - 1];
    __syncthreads();
  }
}

__device__ void Deduplicate(int original_size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  int bid = blockIdx.x;
  int thread_id = bid * blockDim.x + tid;
  auto *node_pool = data->ll_node_pool;
  auto *hash_set = data->ll_hash_set;
  auto *curand_states = data->curand_states;
  int size = node_pool->GetSize(bid);
  int func_num = hash_set->func_num();
  int exchange_node_id = -1;
  for (int i = original_size + tid; i < size; i += thread_num) {
    exchange_node_id = -1;
    auto *current_node = node_pool->GetDataPtr(bid, i);
    bool need_evit = true;
    for (int j = 0; j < func_num; j++) {
      int hash_pos = hash_set->GetHashVal(bid, j, *current_node);
      int id = hash_set->GetData(bid, j, hash_pos);
      if (id == -1 || node_pool->GetData(bid, id).is_deleted) {
        exchange_node_id = hash_set->SetVal(bid, j, hash_pos, i);
        need_evit = false;
        break;
      }
      auto *hash_node = node_pool->GetDataPtr(bid, id);
      if (hash_node->StateEq(*current_node)) {
        current_node->is_deleted = true;
        need_evit = false;
        break;
      }
    }
    if (need_evit) {
      float random_float = curand_uniform(&curand_states[thread_id]);
      int j = floor(random_float * (func_num));
      int hash_pos = hash_set->GetHashVal(bid, j, *current_node);
      exchange_node_id = hash_set->SetVal(bid, j, hash_pos, i);
    }
    if (exchange_node_id >= 0) {
      auto *node_current = node_pool->GetDataPtr(bid, i);
      auto *node_exchange = node_pool->GetDataPtr(bid, exchange_node_id);
      if (node_current->StateEq(*node_exchange)) {
        node_exchange->is_deleted = true;
      }
    }
  }
}

__device__ void UndoHash(int original_size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *hash_set = data->ll_hash_set;
  auto *tmp_node_pool = data->ll_tmp_node_pool;
  int size = node_pool->GetSize(bid);
  int func_num = hash_set->func_num();
  if (tid == 0) {
     tmp_node_pool->SetSize(bid, size - original_size);
  }
  for (int i = original_size + tid; i < size; i += thread_num) {
    const LLNode &node = node_pool->GetData(bid, i);
    tmp_node_pool->SetData(bid, i - original_size, node);
    for (int j = 0; j < func_num; j++) {
      int hash_pos = hash_set->GetHashVal(bid, j, node);
      int id = hash_set->GetData(bid, j, hash_pos);
      if (id == i) {
        hash_set->SetVal(bid, j, hash_pos, -1);
        break;
      }
    }
  }
}
__device__ void CompactNodePool(int original_size, int *prefix_sum,
                                GPUCBSData *data) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *tmp_node_pool = data->ll_tmp_node_pool;
  int size = tmp_node_pool->GetSize(bid);
  for (int i = tid; i < size; i += thread_num) {
    auto &node = tmp_node_pool->GetData(bid, i);
    if (!node.is_deleted) {
      node_pool->SetData(bid, original_size + prefix_sum[i] - 1,
                         node);
    }
  }
  if (tid == 0 && size>0) {
    node_pool->SetSize(bid, original_size + prefix_sum[size - 1]);
  }
}

__device__ void Compact(int original_size, int *prefix_sum,
                        int *prefix_sum_temp, GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *ll_tmp_node_pool = data->ll_tmp_node_pool;
  UndoHash(original_size, data);
  __syncthreads();
  int size = ll_tmp_node_pool->GetSize(bid);
  for (int i = tid; i < size; i+=thread_num)
    if (!(ll_tmp_node_pool->GetData(bid, i).is_deleted))
      prefix_sum[i] = 1;
    else
      prefix_sum[i] = 0;
  __syncthreads();
  PrefixSum(size, prefix_sum, prefix_sum_temp);
  __syncthreads();
  CompactNodePool(original_size, prefix_sum, data);
  __syncthreads();
  Deduplicate(original_size, data);  // Redo Hash
}

__device__ void PushToHeap(int original_size, GPUCBSData *data,
                           bool *is_out_of_memory) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *heap_set = data->ll_heap_set;
  int size = node_pool->GetSize(bid);
  int heap_num = heap_set->heap_num();
  // printf("size:%d %d\n", original_size, size);
  for (int i = original_size + tid; i < size; i += thread_num) {
    const LLNode &t1 = node_pool->GetData(bid, i);
    if (!(t1.is_deleted)) {
      bool is_ok = heap_set->Push(node_pool, bid, i % heap_num, i);
      if (!is_ok) {
        *is_out_of_memory = true;
        printf("heap_set is out of memory\n");
        return;
      }
    }
  }
}

__device__ void AddNodePool(LLExpandList *expand_list,
                            int *prefix_sum,
                            int *original_size, GPUCBSData *data,
                            bool *is_out_of_memory) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  if (node_pool->GetSize(bid) + prefix_sum[thread_num - 1] >
      node_pool->capacity()) {
    if (tid == 0) {
      printf("node_pool is out of memory\n");
      *is_out_of_memory = true;
    }
    return;
  }

  int current_max_id = node_pool->GetSize(bid) + prefix_sum[tid];
  int size = expand_list->GetSize(bid, tid);
  for (int i = 0; i < size; i++) {
    node_pool
        ->SetData(bid, current_max_id - i - 1,
                  expand_list->GetData(bid, tid,  size - i - 1));
  }
  __syncthreads();
  if (tid == 0) {
    *original_size = node_pool->GetSize(bid);
    node_pool->SetSize(bid, *original_size + prefix_sum[thread_num - 1]);
  }
}

__device__ void Expand(int current_node_id, int goal_node_cost,
                       const Task &task, int *dirx, int *diry,
                       LLExpandList *expand_list, GPUCBSData *data) {
  if (current_node_id == -1) return;
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *node_pool = data->ll_node_pool;
  auto *env = data->env;
  auto *vc_pool = data->vertex_constraints_pool;
  auto *ec_pool = data->edge_constraints_pool;
  auto *cc_pool = data->corridor_constraints_pool;
  auto *agent_list = data->agent_list;
  const Range &vc_range = task.vc_range;
  const Range &ec_range = task.ec_range;
  const Range &cc_range = task.cc_range;
  int goal_x = agent_list->goal_x(task.agent_id);
  int goal_y = agent_list->goal_y(task.agent_id);

  auto &current_node = node_pool->GetData(bid, current_node_id);
  if (current_node.is_deleted) return;
  if (current_node.f < goal_node_cost) {
    for (int k = 0; k < 5; k++) {
      int next_t = current_node.t + 1;
      int next_x = current_node.x + dirx[k];
      int next_y = current_node.y + diry[k];
      if (!env->LocationVaild(next_x, next_y)) continue;
      if (vc_pool->IsVcRestricted(vc_range.l, vc_range.r, next_t,
                                  next_x, next_y))
        continue;
      if (ec_pool->IsEcRestricted(ec_range.l, ec_range.r, current_node.t,
                                  current_node.x, current_node.y, next_x,
                                  next_y)) {
        continue;
      }
      if (task.inline_constraint.IsVertexRestricted(next_t, next_x,
                                                     next_y) ||
          task.inline_constraint.IsEdgeRestricted(
              current_node.t, current_node.x, current_node.y, next_x,
              next_y)) {
        continue;
      }
      if (cc_pool->IsRestricted(cc_range.l, cc_range.r, next_t, next_x,
                                next_y)) {
        continue;
      }
      int f = next_t + (std::abs(goal_x - next_x) + std::abs(goal_y - next_y));
      expand_list->PushBack(
          bid, tid, LLNode(next_t, next_x, next_y, f, current_node_id, false));
    }
  }
}

__device__ int PopHeap(Task *task,
                       GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *agent_list = data->agent_list;
  int goal_x = agent_list->goal_x(task->agent_id);
  int goal_y = agent_list->goal_y(task->agent_id);
  auto* node_pool = data->ll_node_pool;
  auto* heap_set = data->ll_heap_set;
  int current_node_id = heap_set->Pop(node_pool, bid, tid);
  auto &vc_range = task->vc_range;
  auto* vc_pool = data->vertex_constraints_pool;
  auto &cc_range = task->cc_range;
  auto* cc_pool = data->corridor_constraints_pool;
  if (current_node_id >= 0) {
    auto &current_node = node_pool->GetData(bid, current_node_id);
    if (current_node.x == goal_x && current_node.y == goal_y &&
        !vc_pool->IsStopRestricted(vc_range.l, vc_range.r, current_node.t,
                                   current_node.x, current_node.y) &&
        !cc_pool->IsStopRestricted(cc_range.l, cc_range.r, current_node.t,
                                   current_node.x, current_node.y) &&
        !task->inline_constraint.IsStopRestricted(current_node.t,
                                                  current_node.x,
                                                  current_node.y)) {
      int id = atomicAdd(&(task->goal_node_num), 1);
      task->goal_node_ids[id] = current_node_id;
    }
  }
  return current_node_id;
}

__device__ void ReduceGoalList(int goal_node_num, int *goal_node_ids,
                               GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *node_pool = data->ll_node_pool;
  for (unsigned int s = (goal_node_num + 1) / 2; s > 0; s = (s + 1) / 2) {
    if (tid + s < goal_node_num) {
      int id1 = goal_node_ids[tid];
      int id2 = goal_node_ids[tid + s];
      if (node_pool->GetData(bid, id1).f > node_pool->GetData(bid, id2).f) {
        goal_node_ids[tid] = id2;
      }
    }
    __syncthreads();
    if (s == 1) break;
  }
}

__device__ void GetPath(GPUCBSData *data,
                        Task *task,
                        bool *is_out_of_memory) {
  __shared__ int path_pool_base;
  __shared__ int path_size;
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *path_pool = data->path_pool;
  auto *tmp_path_list = data->tmp_path_list;
  int hl_node_id = task->hl_node_id;
  auto *hl_node = data->hl_node_pool->GetDataPtr(hl_node_id);
  if (tid == 0) {
    auto *ll_node_pool = data->ll_node_pool;
    int id = task->goal_node_ids[0];
    tmp_path_list->SetSize(bid, 0);
    while (id >= 0) {
      if (tmp_path_list->GetSize(bid) >
       PATH_CAPACITY) {
        *is_out_of_memory = true;
        printf("tmp path is out of memory.\n");
        break;
      }
      auto &node = ll_node_pool->GetData(bid, id);
      tmp_path_list->PushBack(bid, node.x, node.y);
      id = node.from_id;
    }
    path_size = tmp_path_list->GetSize(bid);
    path_pool_base = path_pool->AddSize(path_size);
    if (path_pool_base + path_size > path_pool->capacity()) {
      printf("path pool is out of memory.\n");
      *is_out_of_memory = true;
    }
    int agent_id = task->agent_id;
    data->agent_path_pool->SetData(
        hl_node->agent_path_range.l + agent_id,
        Range(path_pool_base, path_pool_base + path_size - 1));
    hl_node->max_time = -1;
    hl_node->cost += path_size - 1;
  }
  __syncthreads();
  if (*is_out_of_memory)
    return;
  for (int i = tid; i < path_size; i+= thread_num) {
    data->path_pool->SetData(path_pool_base + i,
                             tmp_path_list->GetX(bid, path_size - i - 1),
                             tmp_path_list->GetY(bid, path_size - i - 1));
  }
  for (int i = hl_node->agent_path_range.l + tid;
       i <= hl_node->agent_path_range.r; i += thread_num) {
    auto &range = data->agent_path_pool->GetData(i);
    atomicMax(&(hl_node->max_time), range.Length());
  }
  __syncthreads();
}


__global__ void InitFirstConflictTime(int *first_conflict_time) {
  *first_conflict_time = INT_MAX;
}
__global__ void InitDataForEachIteration(GPUCBSData *data) {
  data->have_at_least_one_work_finish = false;
}

__global__ void Work(bool is_continue_run, GPUCBSData *data,
                     bool *is_out_of_memory) {
  __shared__ int prefix_sum_temp[BLOCK_DIM*2];
  __shared__ int goal_x, goal_y;

  __shared__ int dirx[5];
  __shared__ int diry[5];
  __shared__ int agent_id;
  __shared__ int original_size;

  __shared__ int prefix_sum[BLOCK_DIM*5];
  __shared__ bool has_smaller_node;
  __shared__ bool is_all_heap_empty;
  

  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  auto *agent_list = data->agent_list;
  auto *node_pool = data->ll_node_pool;
  auto *heap_set = data->ll_heap_set;
  auto *hash_set = data->ll_hash_set;
  auto *vc_pool = data->vertex_constraints_pool;
  auto *cc_pool = data->corridor_constraints_pool;
  auto *task_list = data->task_list;
  auto *expand_list = data->ll_expand_list;
  int task_size = task_list->GetSize();
  
  if (tid == 0) {
    dirx[0] = 1;
    diry[0] = 0;

    dirx[1] = 0;
    diry[1] = 1;

    dirx[2] = 0;
    diry[2] = -1;

    dirx[3] = -1;
    diry[3] = 0;

    dirx[4] = 0;
    diry[4] = 0;
  }
  __syncthreads();
  for (int task_id = bid; task_id < task_size; task_id += block_num) {
    auto *task = task_list->GetDataPtr(task_id);


    if (task->state == TaskState::kIdle ||
        task->state == TaskState::kFinished) {
      continue;
    }
    if (task->state == TaskState::kNotInit) {
      heap_set->Clear(bid, tid);

    }
    __syncthreads();
    if (tid == 0) {
      agent_id = task->agent_id;
      goal_x = agent_list->goal_x(agent_id);
      goal_y = agent_list->goal_y(agent_id);
      if (task->state== TaskState::kNotInit) {
        int start_x = agent_list->start_x(agent_id);
        int start_y = agent_list->start_y(agent_id);
        int f = std::abs(goal_x - start_x) + std::abs(goal_y - start_y);
        node_pool->SetSize(bid, 1);
        node_pool->SetData(bid, 0, LLNode(0, start_x, start_y, f, -1, false));
        heap_set->ClearNonEmptyHeapNum(bid);
        heap_set->Push(node_pool, bid, 0, 0);
        task->goal_node_num = 0;
        task->goal_node_cost = task->max_allowed_cost >= 0
                                   ? task->max_allowed_cost + 1
                                   : INT_MAX;
        if (vc_pool->IsVcRestricted(task->vc_range.l, task->vc_range.r, 0,
                                    start_x, start_y) ||
            cc_pool->IsRestricted(task->cc_range.l, task->cc_range.r, 0,
                                  start_x, start_y) ||
            task->inline_constraint.IsVertexRestricted(0, start_x,
                                                       start_y) ||
            (task->max_allowed_cost >= 0 && f > task->max_allowed_cost)) {
          if (task->mode == TaskMode::kSameCostProbe) {
            task->probe_has_equal_cost_path = 0;
          }
          task->state = TaskState::kFinished;
          data->have_at_least_one_work_finish = true;
        } else {
          task->state = TaskState::kWorking;
          if (task->mode == TaskMode::kReplan) {
            auto *hl_node_pool = data->hl_node_pool;
            auto &hl_node = hl_node_pool->GetData(task->hl_node_id);
            data->agent_path_pool->SetData(
                hl_node.agent_path_range.l + agent_id, Range(-1, -1));
          }
        }
      }
    }
    __syncthreads();
    if (task->state == TaskState::kFinished) {
      data->have_at_least_one_work_finish = true;
      if (is_continue_run)
        continue;
      else
        return;
    }
    int func_num = hash_set->func_num();
    int hash_size = hash_set->hash_size();
    for (int i = 0; i < func_num; i++) {
      for (int j = tid; j < hash_size; j += thread_num) {
        hash_set->SetVal(bid, i, j, -1);
      }
    }
    __syncthreads();
    while (true) {
      if (!is_continue_run && data->have_at_least_one_work_finish) return;
      if (tid == 0) {
        is_all_heap_empty = true;
      }
      __syncthreads();
      int current_node_id = PopHeap(task, data);
      if (current_node_id != -1) {
        is_all_heap_empty = false;
      }
      __syncthreads();
      if (is_all_heap_empty)
        break;
      ReduceGoalList(task->goal_node_num, task->goal_node_ids, data);

      __syncthreads();
      
      if (tid == 0) {
        task->goal_node_num = min(task->goal_node_num, 1);
        if (task->goal_node_num == 1) {
          task->goal_node_cost = node_pool->GetData(bid, task->goal_node_ids[0]).f;
        }
        has_smaller_node = false;
      }
      __syncthreads();
      if (task->goal_node_num == 1 && current_node_id != -1) {
        auto& node = data->ll_node_pool->GetData(bid, current_node_id);
        if (node.f < task->goal_node_cost)
          has_smaller_node = true;
      }
      __syncthreads();
      if (task->goal_node_num == 1 && has_smaller_node == false) {
        if (task->mode == TaskMode::kSameCostProbe) {
          if (tid == 0) {
            task->probe_has_equal_cost_path = 1;
            data->have_at_least_one_work_finish = true;
            task->state = TaskState::kFinished;
          }
        } else {
          GetPath(data, task, is_out_of_memory);
          if (tid == 0) {
            data->have_at_least_one_work_finish = true;
            task->state = TaskState::kFinished;
          }
        }

        #ifdef DELETE_NODE_TEST
        {
          __shared__ int deleted_node_num;
          if (tid == 0) {
            deleted_node_num = 0;
          }
          int node_pool_size = node_pool->GetSize(bid);
          __syncthreads();
          for (int i = tid; i< node_pool_size; i+=thread_num) {
            if (node_pool->GetData(bid,i).is_deleted) {
              atomicAdd(&deleted_node_num, 1);
            }
          }
          __syncthreads();
          if (tid == 0) {
            printf("deleted ratio: %d/%d = %lf\n", deleted_node_num, node_pool_size,  
                                        1.0*deleted_node_num/node_pool_size);
          }
        }
        #endif 

        if (is_continue_run)
          break;
        else
          return;
      }
      if (*is_out_of_memory) return;
      __syncthreads();
      expand_list->Clear(bid, tid);
      Expand(current_node_id, task->goal_node_cost, *task,
               dirx, diry, expand_list, data);

      prefix_sum[tid] = expand_list->GetSize(bid, tid);
      __syncthreads();
      PrefixSum(thread_num, prefix_sum, prefix_sum_temp);
      __syncthreads();
      AddNodePool(expand_list, prefix_sum, &original_size,
                    data, is_out_of_memory);
      __syncthreads();
      if (*is_out_of_memory) return;
      Deduplicate(original_size, data);
      __syncthreads();
      Compact(original_size, prefix_sum, prefix_sum_temp, data);
      __syncthreads();
      PushToHeap(original_size, data, is_out_of_memory);
      __syncthreads();
      if (*is_out_of_memory) return;
      __syncthreads();
    }
    if (task->mode == TaskMode::kSameCostProbe &&
        task->probe_has_equal_cost_path == -1) {
      task->probe_has_equal_cost_path = 0;
    }
    data->have_at_least_one_work_finish = true;
    task->state = TaskState::kFinished;
  }
}

__global__ void SetInitialTask(Task* task, int size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  auto *agent_path_pool = data->agent_path_pool;
  auto *agent_constraint_range_pool = data->agent_constraint_range_pool;
  if (tid == 0) {
    task_list->SetSize(size);
    agent_constraint_range_pool->SetSize(size);
    agent_path_pool->SetSize(size);
    data->have_at_least_one_work_finish = false;
  }
  for (int i = tid; i < size; i += thread_num) {
    task_list->SetData(i, task[i]);
    agent_path_pool->SetData(i, Range(-1, -1));
    agent_constraint_range_pool->SetData(
        i, ConstraintRange(Range(-1, -1), Range(-1, -1), Range(-1, -1)));
  }
}

__global__ void InitFirstNode(GPUCBSData *data) {
  __shared__ int cost_sum[BLOCK_DIM];
  __shared__ int cost_max[BLOCK_DIM];
  __shared__ bool have_low_level_fail;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *hl_node_pool = data->hl_node_pool;
  auto *agent_path_pool = data->agent_path_pool;
  auto *hl_heap = data->hl_heap;
  auto *task_list = data->task_list;
  int task_size = task_list->GetSize();
  for (int i = tid; i < task_size; i += thread_num) {
    task_list->GetDataPtr(tid)->state = TaskState::kIdle;
  }
  if (tid==0) {
    have_low_level_fail = false;
  }
  __syncthreads();
   for (int i = tid; i < task_size; i += thread_num) {
    auto range  = agent_path_pool->GetData(i);
    if (range.l<0)
      have_low_level_fail = true;
  }
  __syncthreads();
  if (have_low_level_fail) {
    if (tid==0) {
      hl_heap->Clear();
      data->buffer_node_id = -1;
    }
    return ;
  }
  
  
  cost_sum[tid] = 0;
  cost_max[tid] = 0;
  for (int i = tid; i < task_size; i += thread_num) {
    auto range  = agent_path_pool->GetData(i);
    // printf("agent %d: %d %d\n", i, range.l,range.r);
    cost_sum[tid] += range.Length() - 1;
    cost_max[tid] = max(cost_max[tid], range.Length() - 1);
  }
  for (unsigned int s = thread_num; s > 0; s = s / 2) {
    if (tid + s < thread_num) {
      cost_sum[tid] += cost_sum[tid + s];
      cost_max[tid] = max(cost_max[tid], cost_sum[tid + s]);
    }
    __syncthreads();
  }
  __syncthreads();
  if (tid == 0) {
    hl_node_pool->SetSize(1);
    auto *first_node = hl_node_pool->GetDataPtr(0);
    first_node->cost = cost_sum[0];
    first_node->max_time = cost_max[0];
    first_node->agent_constraint_range = Range(0, task_size - 1);
    first_node->agent_path_range = Range(0, task_size - 1);
    first_node->replan_agent_id = -1;
    first_node->parent_node_id = -1;
    first_node->parent_cost = first_node->cost;
    first_node->split_child_index = -1;
    first_node->split_is_vertex_conflict = false;
    first_node->split_is_corridor_conflict = false;
    first_node->split_conflict_time = -1;
    hl_heap->Clear();
    hl_heap->Push(hl_node_pool, 0);
    data->buffer_node_id = -1;
  }
  
}

__global__ void ResizeTaskList(GPUCBSData *data) {
  auto *task_list = data->task_list;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  if (tid == 0) {
    task_list->SetSize(GRID_DIM);
  }
  for (int i = tid; i < GRID_DIM; i += thread_num) {
    task_list->GetDataPtr(i)->state = TaskState::kIdle;
  }
}

bool GPUCBS::BuildInitialNode(const std::vector<Agent>& agents,
                              GPUCBSData *data) {
  int size = agents.size();
  auto *cpu_task = new Task[size];
  for (int i = 0; i< agents.size(); i++) {
    cpu_task[i] =
        Task(0, i, Range(-1, -1), Range(-1, -1), Range(-1, -1),
             TaskState::kNotInit);
  }
  Task* gpu_task;
  CHECK(cudaMalloc(&gpu_task, size * sizeof(Task)));
  CHECK(cudaMemcpy(gpu_task, cpu_task, size * sizeof(Task),
                   cudaMemcpyHostToDevice));
  SetInitialTask<<<1, BLOCK_DIM>>>(gpu_task, size, data);
  delete[] cpu_task;
  CHECK(cudaFree(gpu_task));
  NEW_BASE_TYPE(bool, cpu_is_error, gpu_is_error);
  Work<<<GRID_DIM, BLOCK_DIM>>>(true, data, gpu_is_error);
  const GACBSMemoryFailure memory_failure =
      CheckGACBSMemoryFailure(gpu_is_error);
  if (memory_failure != GACBSMemoryFailure::kNone) {
    cudaFree(gpu_is_error);
    RecordGACBSMemoryFailure(memory_failure, "initial_low_level");
    return false;
  }
  InitFirstNode<<<1, BLOCK_DIM>>>(data);
  ERROR_CHECK(cpu_is_error, gpu_is_error, "start is not reachable to goal");
  cudaFree(gpu_is_error);
  ResizeTaskList<<<1, BLOCK_DIM>>>(data);
  return true;
}



__global__ void GetIdleTask(GPUCBSData *data, int *gpu_idle_block_id,
                            bool *gpu_is_have_work_task) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  int size = task_list->GetSize();
  for (int i = tid; i < size; i+= thread_num) {
    auto &task = task_list->GetData(i);
    if (task.state == TaskState::kIdle) {
      (*gpu_idle_block_id) = i;
    } else {
      (*gpu_is_have_work_task) = true;
    }
  }
}

__global__ void GetHLNode(GPUCBSData *data, int *current_cost,
                          int *current_node_id, int *status) {
  auto *hl_node_pool = data->hl_node_pool;
  if (data->buffer_node_id >= 0) {
    (*current_node_id) = data->buffer_node_id;
    data->buffer_node_id = -1;
    (*status) = 2;
  } else {
    auto *hl_heap = data->hl_heap;
    (*current_node_id) = hl_heap->Pop(hl_node_pool);
    if ((*current_node_id) < 0) {
      (*status) = 0;
      return;
    }
    (*status) = 1;
  }
  (*current_cost) = data->hl_node_pool->GetData((*current_node_id)).cost;
  data->conflict_state = ConflictState::kNoConflict;
}

__global__ void ClearHeap(GPUCBSData *data) {
  data->hl_heap->Clear();
}

__global__ void BuildNewHLNode(GPUCBSData *data, int parent_node_id,
                               int *first_child_node_id,
                               bool *is_error,
                               const CorridorConflictCandidate
                                   *corridor_candidate) {
  __shared__ int new_base_id, new_constraint_range_base_id, new_path_base_id;
  __shared__ int larger_id;
  __shared__ int split_tid;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *agent_constraint_range_pool = data->agent_constraint_range_pool;
  auto *hl_node_pool = data->hl_node_pool;
  auto *agent_path_pool = data->agent_path_pool;
  // Each block creates one child.  The parent ID must be a launch value rather
  // than mutable device memory: block 0 writes its child ID while block 1 is
  // still reading the parent, and CUDA provides no grid-wide synchronization.
  auto &current_node = hl_node_pool->GetData(parent_node_id);
  int agent_size = data->agent_list->GetSize();
  int k = blockIdx.x;
  const int split_agent_id =
      data->conflict_state == ConflictState::kCorridorConflict
          ? corridor_candidate->agent[k]
          : data->conflict[k];
  __syncthreads();

  // copy node
  auto &original_agent_constraint_range = current_node.agent_constraint_range;
  auto &original_agent_path_range = current_node.agent_path_range;
  if (tid == 0) {
    new_constraint_range_base_id =
          agent_constraint_range_pool->AddSize(agent_size);
    new_path_base_id = agent_path_pool->AddSize(agent_size);
    auto new_constraint_range =
          Range(new_constraint_range_base_id,
                new_constraint_range_base_id + agent_size - 1);
    auto new_agent_path_range =
          Range(new_path_base_id, new_path_base_id + agent_size - 1);
    int cost = current_node.cost -
                 agent_path_pool
                     ->GetData(original_agent_path_range.l + split_agent_id)
                     .Length() + 1;
    int hl_node_id = hl_node_pool->PushBack(
          HLNode(cost, new_constraint_range, new_agent_path_range,
                 split_agent_id, parent_node_id, current_node.cost, k,
                 data->conflict_state == ConflictState::kVertexConflict,
                 data->conflict_state == ConflictState::kCorridorConflict,
                 data->conflict[2]));
      // printf("Build %d frome %d\n", hl_node_id, original_node_id);
    if (k == 0)
      (*first_child_node_id) = hl_node_id;
    else
      data->buffer_node_id = hl_node_id;
  }
  __syncthreads();
  for (int i = tid; i < agent_size; i += thread_num) {
    agent_path_pool->Copy(original_agent_path_range.l + i,
                          new_path_base_id + i);
    agent_constraint_range_pool->Copy(original_agent_constraint_range.l + i,
                                  new_constraint_range_base_id + i);

  }
  __syncthreads();
  if (data->conflict_state == ConflictState::kVertexConflict) {
    int agent_id = data->conflict[k];
    int t = data->conflict[2];
    int x = data->conflict[3];
    int y = data->conflict[4];
    auto *vc_pool = data->vertex_constraints_pool;
    auto &original_vc_range =
        agent_constraint_range_pool
            ->GetData(original_agent_constraint_range.l + agent_id)
            .vc;
    int original_vc_range_size =
              original_vc_range.Length();

    if (tid == 0) {
      new_base_id = vc_pool->AddSize(original_vc_range_size + 1);
      larger_id = vc_pool->FindLargeID(original_vc_range.l, original_vc_range.r,
                                       t, x, y);
      if (vc_pool->size() > vc_pool->capacity()) {
        printf("vc_pool is out of memory\n");
        (*is_error) = true;
      }
      if (larger_id == -2) {
        int bid = blockIdx.x;
        printf(
            "Error in merging vc_cmp, bid = %d (%d, %d, %d), "
            "vc_range(%d, %d)\n",
            bid, t, x, y, original_vc_range.l, original_vc_range.r);
        (*is_error) = true;
      } else if (larger_id == -1) {
        split_tid = 0;
      } else {
        split_tid = larger_id - original_vc_range.l;
      }
    }

    __syncthreads();
    if (*is_error) {
      return;
    }
    for (int i = tid; i < original_vc_range_size + 1; i += thread_num) {
      if (i < split_tid)
        vc_pool->Copy(original_vc_range.l + i, new_base_id + i);
      else if (i == split_tid)
        vc_pool->SetData(new_base_id + i, t, x, y);
      else
        vc_pool->Copy(original_vc_range.l + i - 1, new_base_id + i);
    }
    if (tid == 0) {
      agent_constraint_range_pool
          ->GetDataPtr(new_constraint_range_base_id + agent_id)
          ->vc =
          Range(new_base_id, new_base_id + (original_vc_range_size + 1) - 1);
    }

  } else if (data->conflict_state ==
             ConflictState::kEdgeConflict) {
    int agent_id = data->conflict[k];
    int t = data->conflict[2];
    int x1 = data->conflict[3 + k * 2];
    int y1 = data->conflict[4 + k * 2];
    int x2 = data->conflict[5 - k * 2];
    int y2 = data->conflict[6 - k * 2];

    auto *ec_pool = data->edge_constraints_pool;
    auto &original_ec_range =
        agent_constraint_range_pool
            ->GetData(original_agent_constraint_range.l + agent_id)
            .ec;

    int original_ec_range_size = original_ec_range.Length();

    if (tid == 0) {
      new_base_id = ec_pool->AddSize(original_ec_range_size + 1);
      larger_id = ec_pool->FindLargeID(original_ec_range.l, original_ec_range.r,
                                       t, x1, y1, x2, y2);
      if (ec_pool->size() > ec_pool->capacity()) {
        printf("ec_pool is out of memory\n");
        (*is_error) = true;
      }
      if (larger_id == -2) {
        int bid = blockIdx.x;
        printf("conflict: %d and %d\n", data->conflict[0], data->conflict[1]);
        printf("original_agent_constraint_range = (%d, %d)\n",
               original_agent_constraint_range.l,
               original_agent_constraint_range.r);
        printf(
            "Error in merging ec_cmp. bid = %d, agent_id = %d (%d, %d, %d, %d, "
            "%d) "
            "ec_range(%d, %d)\n",
            bid, agent_id, t, x1, y1, x2, y2, original_ec_range.l,
            original_ec_range.r);
        (*is_error) = true;
      } else if (larger_id == -1) {
        split_tid = 0;
      } else {
        split_tid = larger_id - original_ec_range.l;
      }
    }

    __syncthreads();
    if (*is_error) {
      return;
    }

    for (int i = tid; i < original_ec_range_size + 1; i += thread_num) {
      if (i < split_tid)
        ec_pool->Copy(original_ec_range.l + i, new_base_id + i);
      else if (i == split_tid)
        ec_pool->SetData(new_base_id + i, t, x1, y1, x2, y2);
      else
        ec_pool->Copy(original_ec_range.l + i - 1, new_base_id + i);
    }
    if (tid == 0) {
      agent_constraint_range_pool
          ->GetDataPtr(new_constraint_range_base_id + agent_id)
          ->ec =
          Range(new_base_id, new_base_id + (original_ec_range_size + 1) - 1);
    }
  } else {  // corridor conflict
    const int agent_id = corridor_candidate->agent[k];
    const int corridor_id = corridor_candidate->corridor_id;
    const int entry_x = corridor_candidate->traversal[k].exit_x;
    const int entry_y = corridor_candidate->traversal[k].exit_y;
    const int time_begin = 0;
    const int time_end = corridor_candidate->range_end[k];
    auto *cc_pool = data->corridor_constraints_pool;
    auto &original_cc_range =
        agent_constraint_range_pool
            ->GetData(original_agent_constraint_range.l + agent_id)
            .cc;
    const int original_cc_range_size = original_cc_range.Length();

    if (tid == 0) {
      new_base_id = cc_pool->AddSize(original_cc_range_size + 1);
      larger_id = cc_pool->FindLargeID(
          original_cc_range.l, original_cc_range.r, corridor_id, entry_x,
          entry_y, time_begin, time_end);
      if (cc_pool->size() > cc_pool->capacity()) {
        printf("corridor constraint pool is out of memory\n");
        (*is_error) = true;
      }
      if (larger_id == -2) {
        printf(
            "Error in merging corridor constraint, agent=%d corridor=%d "
            "entry=(%d,%d) interval=[%d,%d]\n",
            agent_id, corridor_id, entry_x, entry_y, time_begin, time_end);
        (*is_error) = true;
      } else if (larger_id == -1) {
        split_tid = 0;
      } else {
        split_tid = larger_id - original_cc_range.l;
      }
    }

    __syncthreads();
    if (*is_error) return;
    for (int i = tid; i < original_cc_range_size + 1; i += thread_num) {
      if (i < split_tid) {
        cc_pool->Copy(original_cc_range.l + i, new_base_id + i);
      } else if (i == split_tid) {
        cc_pool->SetData(new_base_id + i, corridor_id, entry_x, entry_y,
                         time_begin, time_end);
      } else {
        cc_pool->Copy(original_cc_range.l + i - 1, new_base_id + i);
      }
    }
    if (tid == 0) {
      agent_constraint_range_pool
          ->GetDataPtr(new_constraint_range_base_id + agent_id)
          ->cc =
          Range(new_base_id,
                new_base_id + (original_cc_range_size + 1) - 1);
    }
  }
  __syncthreads();
}


__global__ void GetFinishedTask(GPUCBSData *data, int *finished_task_id) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  int size = task_list->GetSize();
  for (int i = tid; i < size; i+= thread_num) {
    auto task = task_list->GetData(i);
    if (task.state == TaskState::kFinished) {
      (*finished_task_id) = i;
    }
  }
}


__global__ void AssignNodeToTask(GPUCBSData *data, int *idle_block_id,
                                 int *current_node_id) {
  auto agent_constraint_range_pool = data->agent_constraint_range_pool;
  auto *task = data->task_list->GetDataPtr(*idle_block_id);
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  int agent_id = hl_node.replan_agent_id;
  auto &constraint_range = agent_constraint_range_pool->GetData(
      hl_node.agent_constraint_range.l + agent_id);
  task->hl_node_id = *current_node_id;
  task->agent_id = agent_id;
  task->vc_range = constraint_range.vc;
  task->ec_range = constraint_range.ec;
  task->cc_range = constraint_range.cc;
  task->ConfigureForReplan();

  task->state = TaskState::kNotInit;
}

__global__ void PushHLHeap(GPUCBSData *data, int *finish_task_id,
                           bool *is_out_of_memory,
                           int *low_level_node_num,
                           HLSplitChildReplanResult *audit_result) {
  int low_level_node_pool_entries =
      data->ll_node_pool->GetSize(*finish_task_id);
  *low_level_node_num = low_level_node_pool_entries;
  auto *hl_node_pool = data->hl_node_pool;
  auto *task = data->task_list->GetDataPtr(*finish_task_id);
  auto &hl_node = hl_node_pool->GetData(task->hl_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  if (agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).l ==
      -1) {
    // printf("low_level plan not successful\n");
    *low_level_node_num = -low_level_node_pool_entries - 1;
    if (audit_result != nullptr) {
      audit_result->parent_node_id = hl_node.parent_node_id;
      audit_result->parent_cost = hl_node.parent_cost;
      audit_result->child_node_id = task->hl_node_id;
      audit_result->child_index = hl_node.split_child_index;
      audit_result->child_cost = -1;
      audit_result->replan_agent_id = task->agent_id;
      audit_result->split_conflict_time = hl_node.split_conflict_time;
      audit_result->split_is_vertex_conflict =
          hl_node.split_is_vertex_conflict;
      audit_result->split_is_corridor_conflict =
          hl_node.split_is_corridor_conflict;
      audit_result->has_path = false;
    }
    task->state = TaskState::kIdle;
    return;
  }

  auto *hl_heap = data->hl_heap;
  bool res = hl_heap->Push(hl_node_pool, task->hl_node_id);
  // printf(
  //     "push hl_node[%d], max_time = %d , path range(%d, %d)\n",
  //     task->hl_node_id, hl_node_pool->GetData(task->hl_node_id).max_time,
  //     agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).l,
  //     agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).r);
  if (res == false) {
    printf("hl_heap is out of memory");
    *low_level_node_num = -low_level_node_pool_entries - 1;
    *is_out_of_memory = true;
    return;
  }
  if (audit_result != nullptr) {
    audit_result->parent_node_id = hl_node.parent_node_id;
    audit_result->parent_cost = hl_node.parent_cost;
    audit_result->child_node_id = task->hl_node_id;
    audit_result->child_index = hl_node.split_child_index;
    audit_result->child_cost = hl_node.cost;
    audit_result->replan_agent_id = task->agent_id;
    audit_result->split_conflict_time = hl_node.split_conflict_time;
    audit_result->split_is_vertex_conflict =
        hl_node.split_is_vertex_conflict;
    audit_result->split_is_corridor_conflict =
        hl_node.split_is_corridor_conflict;
    audit_result->has_path = true;
  }
  task->state = TaskState::kIdle;
}

__device__ int GetDir(int x1, int y1, int x2, int y2) {
  // __shared__ int dirx[5] = {1, 0, 0, -1, 0};
  // __shared__ int diry[5] = {0, 1, -1, 0, 0};
  if (x1 == x2) {
    if (y1 < y2) return 1;
    if (y1 > y2) return 2;
    return 4;
  }
  if (x1 < x2) return 0;
  return 3;
}

__global__ void GetFirstConflictTime(GPUCBSData *data, int *current_node_id,
                                     int *first_conflict_time) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;

  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  auto *path_pool = data->path_pool;
  int agent_num = hl_node.agent_path_range.Length();
  // printf("agent_num:%d\n", agent_num);
  auto *vo = data->vertex_occupancy;
  auto *eo = data->edge_occupancy;
  int base = hl_node.agent_path_range.l;
  // if (bid ==0 && tid == 0) {
  //   printf("hl_node[%d].max_time: %d\n", *current_node_id, hl_node.max_time);
  // }
  for (int t = bid; t<= hl_node.max_time; t+= block_num) {
    if (t * 2 >= *first_conflict_time) return;
    // printf("111\n");
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      // printf("222\n");
      auto &path_range =  agent_path_pool->GetData(base+agent);
      // printf("333\n");
      // range[0-5] max_time = 5, length = 6
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      // printf("path_range.l + t = %d\n", path_range.l + t);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      int res = vo->SetDataEx(bid, x, y, agent);
      // printf("bid: %d, tid: %d, path_range.l = %d, (%d, %d, %d):%d\n", blockIdx.x,tid, path_range.l, t, x, y, res);
      if (res != -1) {
        atomicMin(first_conflict_time, t * 2);
        // printf("vc by %d and %d at time=%d\n", res, agent,t);
        break;
      }
    }
    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base+agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      vo->SetData(bid, x, y, -1);
    }
    if (t * 2 + 1 >= *first_conflict_time) return;

    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base+agent);

      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        int res = eo->SetDataEx(bid, x1, y1, dir, agent);
        // printf("find time set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x1, y1, dir, res);
        if (res != -1) {
          atomicMin(first_conflict_time, t * 2+1);
          // printf("ec by %d and %d at time=%d\n", res, agent,t);
          break;
        }
        res = eo->SetDataEx(bid, x2, y2, 3 - dir, agent);
        // printf("find time set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x2, y2, 3- dir, res);
        if (res != -1) {
          atomicMin(first_conflict_time, t * 2+1);
          // printf("ec by %d and %d at time=%d\n", res, agent,t);
          break;
        }
      }
    }
    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base + agent);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        eo->SetData(bid, x1, y1, dir, -1);
        // printf("find time set -1 bid:%d, agent: %d, (%d, %d, %d) \n", bid, agent, x1, y1, dir);
        eo->SetData(bid, x2, y2, 3 - dir, -1);
        // printf("find time set -1 bid:%d, agent: %d, (%d, %d, %d) \n", bid, agent, x2, y2, 3- dir);
      }
    }
  }
}

__global__ void GetFirstConflict(GPUCBSData *data, int *current_node_id,
                                                   int *first_conflict_time,
                                                   bool *is_error) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  auto *path_pool = data->path_pool;
  int agent_num = hl_node.agent_path_range.Length();
  int t = *first_conflict_time / 2;
  int base = hl_node.agent_path_range.l;
  __shared__ int conflict_agents;
  if (tid == 0) {
    conflict_agents = 0;
  }
  __syncthreads();
  
  if (*first_conflict_time % 2 == 0) {
    // if (tid==0)
    //   printf("vertex_conflict\n");
    auto *vo = data->vertex_occupancy;
    for (int agent = tid; agent < agent_num; agent += thread_num) {
      if (conflict_agents != 0) break;
      auto &path_range =
          agent_path_pool->GetData(base + agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      int res = vo->SetDataEx(bid, x, y, agent);
      // printf("set time:%d, agent: %d, (%d, %d, %d) res=%d\n", t, agent, x, y,
      //        res);
      if (res != -1) {
        conflict_agents = (agent <<16) ^ res;
        break;
      }
    }
    __syncthreads();
    for (int agent = tid; agent < agent_num; agent += thread_num) {
      auto &path_range =
          agent_path_pool->GetData(base + agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      vo->SetData(bid, x, y, -1);
    }
    if (tid == 0) {
        if (conflict_agents == 0) {
          printf("Cannot find conflict agents\n");
          (*is_error) = true;
        }
        data->conflict_state = ConflictState::kVertexConflict;
        int agent1 = (conflict_agents >> 16) & 0xFFFF;
        int agent2 = conflict_agents & 0xFFFF;
        auto &path_range = agent_path_pool->GetData(base + agent1);
        int id = min(path_range.l + t, path_range.r);
        int x = path_pool->GetX(id);
        int y = path_pool->GetY(id);
        data->conflict[0] = agent1;
        data->conflict[1] = agent2;
        data->conflict[2] = t;
        data->conflict[3] = x;
        data->conflict[4] = y;
    }
  } else {
    //  if (tid==0)
    //   printf("edge_conflict\n");
    auto *eo = data->edge_occupancy;
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      if (conflict_agents != 0) break;
      auto &path_range = agent_path_pool->GetData(base + agent);
      // printf("(%d, %d) %d\n", path_range.l, path_range.r, t);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        int res = eo->SetDataEx(bid, x1, y1, dir, agent);
        // printf("set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x1, y1, dir, res);
        if (res != -1) {
          // printf("eo1: bid:%d, conflict:%d && %d (%d,%d,%d)\n", bid, agent, res,
          //        x1, y1, dir);
          conflict_agents = (agent <<16) ^ res;
          break;
        }
        res = eo->SetDataEx(bid, x2, y2, 3 - dir, agent);
        // printf("set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x2, y2, 3 - dir, res);
        if (res != -1) {
          // printf("eo2: bid:%d, conflict:%d && %d (%d,%d,%d)\n", bid, agent, res,
          //        x2, y2, 3 - dir);
          conflict_agents = (agent <<16) ^ res;
          break;
        }
      }
    }

    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base + agent);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        eo->SetData(bid, x1, y1, dir, -1);
        eo->SetData(bid, x2, y2, 3 - dir, -1);
      }
    }
    if (tid == 0) {
      if (conflict_agents == 0) {
        printf("Cannot find conflict agents\n");
        (*is_error) = true;
      }
      data->conflict_state = ConflictState::kEdgeConflict;
      int agent1 = (conflict_agents >> 16) & 0xFFFF;
      int agent2 = conflict_agents & 0xFFFF;
      auto &path_range = agent_path_pool->GetData(base + agent1);
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      // printf("Final conflict agents: %d and %d\n", agent1, agent2);
      data->conflict[0] = agent1;
      data->conflict[1] = agent2;
      data->conflict[2] = t;
      data->conflict[3] = x1;
      data->conflict[4] = y1;
      data->conflict[5] = x2;
      data->conflict[6] = y2;
    }
  }
}

__global__ void ResetConflictCandidatePool(ConflictCandidatePool *pool) {
  if (blockIdx.x == 0 && threadIdx.x == 0) {
    pool->Reset();
  }
}

__device__ void DecodeAgentPair(int pair_index, int agent_count,
                                int *agent1, int *agent2) {
  int first = 0;
  int row_length = agent_count - 1;
  while (pair_index >= row_length) {
    pair_index -= row_length;
    ++first;
    --row_length;
  }
  *agent1 = first;
  *agent2 = first + 1 + pair_index;
}

__device__ bool MatchesSelectedConflict(
    const ConflictCandidate& candidate, const GPUCBSData *data) {
  const bool selected_vertex =
      data->conflict_state == ConflictState::kVertexConflict;
  const bool candidate_vertex =
      candidate.type == ConflictCandidateType::kVertex;
  if (selected_vertex != candidate_vertex ||
      candidate.time != data->conflict[2]) {
    return false;
  }

  const bool same_order =
      candidate.agent1 == data->conflict[0] &&
      candidate.agent2 == data->conflict[1];
  const bool reverse_order =
      candidate.agent1 == data->conflict[1] &&
      candidate.agent2 == data->conflict[0];
  if (!same_order && !reverse_order) return false;

  if (candidate_vertex) {
    return candidate.x1 == data->conflict[3] &&
           candidate.y1 == data->conflict[4];
  }
  if (same_order) {
    return candidate.x1 == data->conflict[3] &&
           candidate.y1 == data->conflict[4] &&
           candidate.x2 == data->conflict[5] &&
           candidate.y2 == data->conflict[6];
  }
  return candidate.x1 == data->conflict[5] &&
         candidate.y1 == data->conflict[6] &&
         candidate.x2 == data->conflict[3] &&
         candidate.y2 == data->conflict[4];
}

__device__ void RecordCandidatePosition(
    const ConflictCandidate& candidate, unsigned int storage_index,
    GPUCBSData *data, ConflictCandidatePool *pool) {
  const int candidate_priority =
      candidate.time * 2 +
      (candidate.type == ConflictCandidateType::kEdge ? 1 : 0);
  const int selected_priority =
      data->conflict[2] * 2 +
      (data->conflict_state == ConflictState::kEdgeConflict ? 1 : 0);
  if (candidate_priority < selected_priority) {
    atomicAdd(&pool->candidates_before_selected_priority, 1u);
    return;
  }
  if (candidate_priority > selected_priority) {
    atomicAdd(&pool->candidates_after_selected_priority, 1u);
    return;
  }

  atomicAdd(&pool->candidates_at_selected_priority, 1u);
  const int selected_agent1 = min(data->conflict[0], data->conflict[1]);
  const int selected_agent2 = max(data->conflict[0], data->conflict[1]);
  if (candidate.agent1 < selected_agent1 ||
      (candidate.agent1 == selected_agent1 &&
       candidate.agent2 < selected_agent2)) {
    atomicAdd(&pool->candidates_before_selected_key, 1u);
  }
  if (MatchesSelectedConflict(candidate, data)) {
    atomicExch(&pool->selected_candidate_present, 1);
    atomicMin(&pool->selected_storage_index, storage_index);
  }
}

// Enumerates every unordered agent-pair/time conflict into a separate GPU
// buffer. It deliberately reads, but never writes, the selected conflict or
// any CBS search structure.
__global__ void EnumerateConflictCandidates(
    GPUCBSData *data, int current_node_id, ConflictCandidatePool *pool) {
  const HLNode &node = data->hl_node_pool->GetData(current_node_id);
  const int agent_count = node.agent_path_range.Length();
  const int pair_index = blockIdx.x;
  const int pair_count = agent_count * (agent_count - 1) / 2;
  if (pair_index >= pair_count) return;

  const int time = blockIdx.y * blockDim.x + threadIdx.x;
  if (time > node.max_time) return;

  int agent1;
  int agent2;
  DecodeAgentPair(pair_index, agent_count, &agent1, &agent2);
  const Range path1 = data->agent_path_pool->GetData(
      node.agent_path_range.l + agent1);
  const Range path2 = data->agent_path_pool->GetData(
      node.agent_path_range.l + agent2);
  const int path1_id = min(path1.l + time, path1.r);
  const int path2_id = min(path2.l + time, path2.r);
  const int first_x = data->path_pool->GetX(path1_id);
  const int first_y = data->path_pool->GetY(path1_id);
  const int second_x = data->path_pool->GetX(path2_id);
  const int second_y = data->path_pool->GetY(path2_id);

  if (first_x == second_x && first_y == second_y) {
    const ConflictCandidate candidate{
        agent1, agent2, time, first_x, first_y, -1, -1,
        ConflictCandidateType::kVertex};
    const unsigned int storage_index = pool->Add(candidate);
    RecordCandidatePosition(candidate, storage_index, data, pool);
    return;
  }

  if (path1.l + time + 1 > path1.r ||
      path2.l + time + 1 > path2.r) {
    return;
  }
  const int first_next_x = data->path_pool->GetX(path1.l + time + 1);
  const int first_next_y = data->path_pool->GetY(path1.l + time + 1);
  const int second_next_x = data->path_pool->GetX(path2.l + time + 1);
  const int second_next_y = data->path_pool->GetY(path2.l + time + 1);
  if (first_x == second_next_x && first_y == second_next_y &&
      second_x == first_next_x && second_y == first_next_y) {
    const ConflictCandidate candidate{
        agent1, agent2, time, first_x, first_y, first_next_x, first_next_y,
        ConflictCandidateType::kEdge};
    const unsigned int storage_index = pool->Add(candidate);
    RecordCandidatePosition(candidate, storage_index, data, pool);
  }
}

__global__ void ResetConflictProbeTaskPool(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    bool enable_conflict_classification) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  const unsigned int expected_task_count =
      enable_conflict_classification ? 2u * stored_candidate_count : 0u;
  probe_pool->expected_task_count = expected_task_count;
  probe_pool->task_count =
      min(expected_task_count,
          static_cast<unsigned int>(probe_pool->capacity));
  probe_pool->dropped_task_count =
      expected_task_count - probe_pool->task_count;
  probe_pool->validation_error_count = 0;
  probe_pool->executed_task_count = 0;
  probe_pool->equal_cost_path_count = 0;
  probe_pool->no_equal_cost_path_count = 0;
  probe_pool->invalid_task_count = 0;
  probe_pool->classified_candidate_count = 0;
  probe_pool->cardinal_candidate_count = 0;
  probe_pool->semi_cardinal_candidate_count = 0;
  probe_pool->non_cardinal_candidate_count = 0;
  probe_pool->best_candidate_key = ~0ULL;
  probe_pool->best_candidate_index = 0xFFFFFFFFu;
  probe_pool->original_selected_classification =
      static_cast<int>(ConflictCardinality::kUnclassified);
  probe_pool->best_candidate_classification =
      static_cast<int>(ConflictCardinality::kUnclassified);
  probe_pool->best_candidate_time = -1;
  probe_pool->best_candidate_is_vertex = 0;
  probe_pool->selection_decision_valid = 0;
  probe_pool->selection_differs_from_original = 0;
  probe_pool->selection_applied = 0;
  probe_pool->joint_best_candidate_key = ~0ULL;
  probe_pool->joint_best_candidate_index = 0xFFFFFFFFu;
  probe_pool->joint_geometric_candidate_count = 0;
  probe_pool->joint_geometric_cardinal_count = 0;
  probe_pool->joint_geometric_semi_cardinal_count = 0;
  probe_pool->joint_geometric_non_cardinal_count = 0;
  probe_pool->joint_best_candidate_classification =
      static_cast<int>(ConflictCardinality::kUnclassified);
  probe_pool->joint_best_candidate_time = -1;
  probe_pool->joint_best_candidate_is_vertex = 0;
  probe_pool->joint_selection_decision_valid = 0;
  probe_pool->joint_selection_differs_from_pc = 0;
  probe_pool->joint_selected_geometric_candidate = 0;
  probe_pool->joint_selection_applied = 0;
  probe_pool->corridor_topk_ranked_count = 0;
  probe_pool->corridor_topk_candidate_count = 0;
  probe_pool->corridor_topk_adaptive_skipped_count = 0;
  probe_pool->corridor_topk_budget_skipped_count = 0;
  probe_pool->corridor_topk_marginal_skipped_count = 0;
  probe_pool->corridor_topk_validated_count = 0;
  probe_pool->corridor_topk_safe_count = 0;
  probe_pool->corridor_topk_accepted_count = 0;
  probe_pool->corridor_topk_selected_candidate_index = 0xFFFFFFFFu;
  probe_pool->corridor_topk_selected_rank = 0;
  probe_pool->corridor_topk_selected_time = -1;
  probe_pool->corridor_topk_selected_is_vertex = 0;
  probe_pool->corridor_topk_selected_subtype = -1;
  probe_pool->corridor_topk_selection_applied = 0;
  probe_pool->corridor_topk_selection_differs_from_pc = 0;
  probe_pool->corridor_topk_standard_fallback = 0;
  for (int rank = 0; rank < kMaxCorridorTopK; ++rank) {
    probe_pool->corridor_topk_candidate_keys[rank] = ~0ULL;
    probe_pool->corridor_topk_candidate_indices[rank] = 0xFFFFFFFFu;
  }
}

__global__ void MaterializeConflictProbeTasks(
    GPUCBSData *data, int current_node_id,
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool) {
  const unsigned int task_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  if (task_id >= probe_pool->task_count) return;

  const unsigned int candidate_id = task_id / 2u;
  const int branch = static_cast<int>(task_id % 2u);
  const ConflictCandidate candidate =
      candidate_pool->candidates[candidate_id];
  const int agent_id =
      branch == 0 ? candidate.agent1 : candidate.agent2;
  const HLNode &node =
      data->hl_node_pool->GetData(current_node_id);
  const ConstraintRange base_constraints =
      data->agent_constraint_range_pool->GetData(
          node.agent_constraint_range.l + agent_id);
  const Range path_range = data->agent_path_pool->GetData(
      node.agent_path_range.l + agent_id);

  ConflictProbeTask task{};
  task.candidate_id = candidate_id;
  task.parent_hl_node_id = current_node_id;
  task.branch = branch;
  task.agent_id = agent_id;
  task.vc_range = base_constraints.vc;
  task.ec_range = base_constraints.ec;
  task.cc_range = base_constraints.cc;
  task.original_path_cost = path_range.Length() - 1;
  task.max_allowed_cost = task.original_path_cost;
  task.time = candidate.time;
  task.type = candidate.type;
  if (candidate.type == ConflictCandidateType::kVertex || branch == 0) {
    task.x1 = candidate.x1;
    task.y1 = candidate.y1;
    task.x2 = candidate.x2;
    task.y2 = candidate.y2;
  } else {
    // Edge coordinates in the candidate follow agent1. Agent2 traverses the
    // same edge in the opposite direction and needs the reversed constraint.
    task.x1 = candidate.x2;
    task.y1 = candidate.y2;
    task.x2 = candidate.x1;
    task.y2 = candidate.y1;
  }
  task.result = ConflictProbeResult::kPending;
  task.low_level_node_entries = 0;
  task.audit_only = 1;
  probe_pool->tasks[task_id] = task;
}

__global__ void ValidateConflictProbeTasks(
    GPUCBSData *data, int current_node_id,
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool) {
  const unsigned int task_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  if (task_id >= probe_pool->task_count) return;

  const ConflictProbeTask task = probe_pool->tasks[task_id];
  const unsigned int expected_candidate_id = task_id / 2u;
  const int expected_branch = static_cast<int>(task_id % 2u);
  const ConflictCandidate candidate =
      candidate_pool->candidates[expected_candidate_id];
  const int expected_agent =
      expected_branch == 0 ? candidate.agent1 : candidate.agent2;
  const HLNode &node =
      data->hl_node_pool->GetData(current_node_id);
  const ConstraintRange expected_constraints =
      data->agent_constraint_range_pool->GetData(
          node.agent_constraint_range.l + expected_agent);
  const Range expected_path = data->agent_path_pool->GetData(
      node.agent_path_range.l + expected_agent);

  int expected_x1 = candidate.x1;
  int expected_y1 = candidate.y1;
  int expected_x2 = candidate.x2;
  int expected_y2 = candidate.y2;
  if (candidate.type == ConflictCandidateType::kEdge &&
      expected_branch == 1) {
    expected_x1 = candidate.x2;
    expected_y1 = candidate.y2;
    expected_x2 = candidate.x1;
    expected_y2 = candidate.y1;
  }

  const bool valid =
      task.candidate_id == expected_candidate_id &&
      task.parent_hl_node_id == current_node_id &&
      task.branch == expected_branch &&
      task.agent_id == expected_agent &&
      task.vc_range.l == expected_constraints.vc.l &&
      task.vc_range.r == expected_constraints.vc.r &&
      task.ec_range.l == expected_constraints.ec.l &&
      task.ec_range.r == expected_constraints.ec.r &&
      task.cc_range.l == expected_constraints.cc.l &&
      task.cc_range.r == expected_constraints.cc.r &&
      task.original_path_cost == expected_path.Length() - 1 &&
      task.max_allowed_cost == task.original_path_cost &&
      task.time == candidate.time && task.type == candidate.type &&
      task.x1 == expected_x1 && task.y1 == expected_y1 &&
      task.x2 == expected_x2 && task.y2 == expected_y2 &&
      task.result == ConflictProbeResult::kPending &&
      task.low_level_node_entries == 0 && task.audit_only == 1;
  if (!valid) {
    atomicAdd(&probe_pool->validation_error_count, 1u);
  }
}

__device__ void FinishConflictProbeTask(
    ConflictProbeTask *task, ConflictProbeTaskPool *probe_pool,
    ConflictProbeResult result, int reachable_state_count,
    bool record_audit) {
  task->result = result;
  task->low_level_node_entries = reachable_state_count;
  if (!record_audit) return;
  atomicAdd(&probe_pool->executed_task_count, 1u);
  if (result == ConflictProbeResult::kEqualCostPathExists) {
    atomicAdd(&probe_pool->equal_cost_path_count, 1u);
  } else if (result == ConflictProbeResult::kNoEqualCostPath) {
    atomicAdd(&probe_pool->no_equal_cost_path_count, 1u);
  } else {
    atomicAdd(&probe_pool->invalid_task_count, 1u);
  }
}

// Exact bounded reachability for same-cost classification. Each block owns one
// probe and two private map-sized frontier layers. This avoids duplicating the
// ordinary A* heap/hash/node pools and never writes an agent path or HL node.
__global__ void ExecuteConflictProbeBatch(
    GPUCBSData *data, ConflictProbeTaskPool *probe_pool,
    unsigned int task_offset, int batch_task_count, int dimx, int dimy,
    unsigned char *reachability, unsigned int explicit_task_count,
    bool record_audit) {
  const int local_task_id = blockIdx.x;
  if (local_task_id >= batch_task_count) return;
  const unsigned int task_id = task_offset + local_task_id;
  const unsigned int task_count =
      record_audit ? probe_pool->task_count : explicit_task_count;
  if (task_id >= task_count) return;

  ConflictProbeTask *task = &probe_pool->tasks[task_id];
  if (task->audit_only != 1 || task->max_allowed_cost < 0 ||
      task->agent_id < 0 ||
      task->agent_id >= data->agent_list->GetSize()) {
    if (threadIdx.x == 0) {
      FinishConflictProbeTask(task, probe_pool,
                              ConflictProbeResult::kInvalid, 0,
                              record_audit);
    }
    return;
  }
  const int cell_count = dimx * dimy;
  unsigned char *layer0 =
      reachability + static_cast<size_t>(local_task_id) * 2 * cell_count;
  unsigned char *layer1 = layer0 + cell_count;
  __shared__ int current_layer;
  __shared__ int next_layer;
  __shared__ int frontier_nonempty;
  __shared__ int goal_reached;
  __shared__ int reachable_state_count;
  __shared__ int next_layer_state_count;

  for (int cell = threadIdx.x; cell < cell_count; cell += blockDim.x) {
    layer0[cell] = 0;
    layer1[cell] = 0;
  }
  if (threadIdx.x == 0) {
    current_layer = 0;
    next_layer = 1;
    frontier_nonempty = 1;
    goal_reached = 0;
    reachable_state_count = 0;
    next_layer_state_count = 0;

    const int start_x = data->agent_list->start_x(task->agent_id);
    const int start_y = data->agent_list->start_y(task->agent_id);
    const int goal_x = data->agent_list->goal_x(task->agent_id);
    const int goal_y = data->agent_list->goal_y(task->agent_id);
    const int initial_f =
        abs(goal_x - start_x) + abs(goal_y - start_y);
    const bool start_restricted =
        data->vertex_constraints_pool->IsVcRestricted(
            task->vc_range.l, task->vc_range.r, 0, start_x, start_y) ||
        data->corridor_constraints_pool->IsRestricted(
            task->cc_range.l, task->cc_range.r, 0, start_x, start_y) ||
        task->IsVertexRestricted(0, start_x, start_y);
    if (!data->env->LocationVaild(start_x, start_y) ||
        start_restricted || initial_f > task->max_allowed_cost) {
      FinishConflictProbeTask(
          task, probe_pool, ConflictProbeResult::kNoEqualCostPath, 0,
          record_audit);
      frontier_nonempty = 0;
    } else {
      layer0[data->env->GetID(start_x, start_y)] = 1;
      reachable_state_count = 1;
    }
  }
  __syncthreads();
  if (frontier_nonempty == 0) return;

  const int goal_x = data->agent_list->goal_x(task->agent_id);
  const int goal_y = data->agent_list->goal_y(task->agent_id);
  const int goal_id = data->env->GetID(goal_x, goal_y);
  const int dx[5] = {1, 0, 0, -1, 0};
  const int dy[5] = {0, 1, -1, 0, 0};

  for (int time = 0; time <= task->max_allowed_cost; ++time) {
    unsigned char *current = current_layer == 0 ? layer0 : layer1;
    unsigned char *next = next_layer == 0 ? layer0 : layer1;
    if (threadIdx.x == 0) {
      goal_reached =
          current[goal_id] != 0 &&
          !data->vertex_constraints_pool->IsStopRestricted(
              task->vc_range.l, task->vc_range.r, time, goal_x, goal_y) &&
          !data->corridor_constraints_pool->IsStopRestricted(
              task->cc_range.l, task->cc_range.r, time, goal_x, goal_y) &&
          !task->IsStopRestricted(time, goal_x, goal_y);
    }
    __syncthreads();
    if (goal_reached != 0) {
      if (threadIdx.x == 0) {
        FinishConflictProbeTask(
            task, probe_pool,
            ConflictProbeResult::kEqualCostPathExists,
            reachable_state_count, record_audit);
      }
      return;
    }
    if (time == task->max_allowed_cost) {
      if (threadIdx.x == 0) {
        FinishConflictProbeTask(
            task, probe_pool, ConflictProbeResult::kNoEqualCostPath,
            reachable_state_count, record_audit);
      }
      return;
    }

    for (int cell = threadIdx.x; cell < cell_count; cell += blockDim.x) {
      next[cell] = 0;
    }
    if (threadIdx.x == 0) {
      frontier_nonempty = 0;
      next_layer_state_count = 0;
    }
    __syncthreads();

    const int next_time = time + 1;
    for (int cell = threadIdx.x; cell < cell_count; cell += blockDim.x) {
      const int next_x = cell / dimy;
      const int next_y = cell % dimy;
      if (!data->env->LocationVaild(next_x, next_y) ||
          data->vertex_constraints_pool->IsVcRestricted(
              task->vc_range.l, task->vc_range.r, next_time, next_x,
              next_y) ||
          data->corridor_constraints_pool->IsRestricted(
              task->cc_range.l, task->cc_range.r, next_time, next_x,
              next_y) ||
          task->IsVertexRestricted(next_time, next_x, next_y)) {
        continue;
      }

      bool reachable = false;
      for (int direction = 0; direction < 5 && !reachable; ++direction) {
        const int previous_x = next_x - dx[direction];
        const int previous_y = next_y - dy[direction];
        if (!data->env->LocationVaild(previous_x, previous_y)) continue;
        const int previous_id =
            data->env->GetID(previous_x, previous_y);
        if (current[previous_id] == 0) continue;
        if (data->edge_constraints_pool->IsEcRestricted(
                task->ec_range.l, task->ec_range.r, time, previous_x,
                previous_y, next_x, next_y) ||
            task->IsEdgeRestricted(time, previous_x, previous_y, next_x,
                                   next_y)) {
          continue;
        }
        reachable = true;
      }
      if (reachable) {
        next[cell] = 1;
        atomicExch(&frontier_nonempty, 1);
        atomicAdd(&next_layer_state_count, 1);
      }
    }
    __syncthreads();
    if (frontier_nonempty == 0) {
      if (threadIdx.x == 0) {
        FinishConflictProbeTask(
            task, probe_pool, ConflictProbeResult::kNoEqualCostPath,
            reachable_state_count, record_audit);
      }
      return;
    }
    if (threadIdx.x == 0) {
      reachable_state_count += next_layer_state_count;
      const int old_current_layer = current_layer;
      current_layer = next_layer;
      next_layer = old_current_layer;
    }
    __syncthreads();
  }
}

__global__ void ClassifyConflictProbeCandidates(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count) return;

  const unsigned int first_task_id = 2u * candidate_id;
  if (first_task_id + 1u >= probe_pool->task_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    if (candidate_id <
        static_cast<unsigned int>(probe_pool->classification_capacity)) {
      probe_pool->candidate_classifications[candidate_id] =
          ConflictCardinality::kUnclassified;
    }
    return;
  }

  const ConflictProbeResult first =
      probe_pool->tasks[first_task_id].result;
  const ConflictProbeResult second =
      probe_pool->tasks[first_task_id + 1u].result;
  ConflictCardinality classification =
      ConflictCardinality::kUnclassified;
  if (first == ConflictProbeResult::kNoEqualCostPath &&
      second == ConflictProbeResult::kNoEqualCostPath) {
    classification = ConflictCardinality::kCardinal;
    atomicAdd(&probe_pool->cardinal_candidate_count, 1u);
  } else if ((first == ConflictProbeResult::kNoEqualCostPath &&
              second == ConflictProbeResult::kEqualCostPathExists) ||
             (first == ConflictProbeResult::kEqualCostPathExists &&
              second == ConflictProbeResult::kNoEqualCostPath)) {
    classification = ConflictCardinality::kSemiCardinal;
    atomicAdd(&probe_pool->semi_cardinal_candidate_count, 1u);
  } else if (first == ConflictProbeResult::kEqualCostPathExists &&
             second == ConflictProbeResult::kEqualCostPathExists) {
    classification = ConflictCardinality::kNonCardinal;
    atomicAdd(&probe_pool->non_cardinal_candidate_count, 1u);
  }
  probe_pool->candidate_classifications[candidate_id] = classification;
  if (classification != ConflictCardinality::kUnclassified) {
    atomicAdd(&probe_pool->classified_candidate_count, 1u);
  }
}

// Adds corridor geometry to every classified conflict while both paths and
// the preprocessed corridor topology remain device-resident. Safety interval
// validation is deliberately deferred until after the joint reduction.
__global__ void AnnotateCorridorConflictCandidates(
    GPUCBSData *data, int current_node_id,
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    CorridorConflictCandidate *corridor_annotations,
    bool classification_available, bool enable_pseudo_corridor) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }

  const ConflictCandidate candidate =
      candidate_pool->candidates[candidate_id];
  CorridorConflictCandidate *annotation =
      corridor_annotations + candidate_id;
  DetectCorridorConflictForStandardCandidate(
      data, current_node_id, candidate.agent1, candidate.agent2,
      candidate.time, candidate.x1, candidate.y1, candidate.x2,
      candidate.y2, candidate.type == ConflictCandidateType::kEdge,
      annotation);
  if (annotation->geometric_candidate == 0 && classification_available &&
      enable_pseudo_corridor) {
    DetectPseudoCorridorForCardinalEdge(
        data, candidate,
        probe_pool->candidate_classifications[candidate_id], annotation);
    if (annotation->geometric_candidate == 0) {
      PreparePseudoCorridorForCardinalVertex(
          data, current_node_id, candidate,
          probe_pool->candidate_classifications[candidate_id], annotation);
    }
  }
  if (annotation->geometric_candidate == 0) return;

  atomicAdd(&probe_pool->joint_geometric_candidate_count, 1u);
  if (!classification_available) return;
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[candidate_id];
  if (classification == ConflictCardinality::kCardinal) {
    atomicAdd(&probe_pool->joint_geometric_cardinal_count, 1u);
  } else if (classification == ConflictCardinality::kSemiCardinal) {
    atomicAdd(&probe_pool->joint_geometric_semi_cardinal_count, 1u);
  } else if (classification == ConflictCardinality::kNonCardinal) {
    atomicAdd(&probe_pool->joint_geometric_non_cardinal_count, 1u);
  }
}

__device__ unsigned long long ConflictCandidatePriorityKey(
    const ConflictCandidate &candidate,
    ConflictCardinality classification) {
  // Lexicographic order: cardinality, time, vertex before edge, agent IDs.
  // Agent IDs already use 16-bit packing in the original conflict detector.
  const unsigned long long classification_key =
      static_cast<unsigned long long>(classification);
  const unsigned long long time_key =
      static_cast<unsigned long long>(candidate.time);
  const unsigned long long type_key =
      candidate.type == ConflictCandidateType::kVertex ? 0ULL : 1ULL;
  return (classification_key << 53) | (time_key << 33) |
         (type_key << 32) |
         (static_cast<unsigned long long>(candidate.agent1) << 16) |
         static_cast<unsigned long long>(candidate.agent2);
}

__device__ unsigned long long CorridorCandidateDeterministicKey(
    const ConflictCandidate &candidate) {
  // Independent corridor reasoning does not execute PC probes. Its verified
  // pool therefore uses the original deterministic CBS order: earliest time,
  // vertex before edge, then stable agent IDs.
  const unsigned long long time_key =
      static_cast<unsigned long long>(candidate.time);
  const unsigned long long type_key =
      candidate.type == ConflictCandidateType::kVertex ? 0ULL : 1ULL;
  return (time_key << 33) | (type_key << 32) |
         (static_cast<unsigned long long>(candidate.agent1) << 16) |
         static_cast<unsigned long long>(candidate.agent2);
}

__device__ unsigned long long CorridorBenefitCostPriorityKey(
    const ConflictCandidate &conflict,
    const CorridorConflictCandidate &corridor) {
  const unsigned int benefit =
      static_cast<unsigned int>(max(1, corridor.predicted_benefit));
  const unsigned int cost = static_cast<unsigned int>(
      max(1, corridor.predicted_validation_cost));
  const unsigned long long raw_ratio =
      (static_cast<unsigned long long>(benefit) << 10) / cost;
  const unsigned int ratio = static_cast<unsigned int>(
      min(0xFFFFULL, raw_ratio));
  const unsigned int inverse_ratio = 0xFFFFu - ratio;
  const unsigned int cost_key = min(cost, 0x3FFFu);
  const unsigned int time_key =
      static_cast<unsigned int>(max(0, conflict.time)) & 0x1FFFu;
  const unsigned int type_key =
      conflict.type == ConflictCandidateType::kVertex ? 0u : 1u;
  const unsigned int first_agent =
      static_cast<unsigned int>(conflict.agent1) & 0x3FFu;
  const unsigned int second_agent =
      static_cast<unsigned int>(conflict.agent2) & 0x3FFu;
  // Higher predicted benefit/cost wins. Ties prefer cheaper and earlier
  // validation, then vertex conflicts and stable agent identifiers.
  return (static_cast<unsigned long long>(inverse_ratio) << 48) |
         (static_cast<unsigned long long>(cost_key) << 34) |
         (static_cast<unsigned long long>(time_key) << 21) |
         (static_cast<unsigned long long>(type_key) << 20) |
         (static_cast<unsigned long long>(first_agent) << 10) |
         static_cast<unsigned long long>(second_agent);
}

__device__ unsigned long long JointConflictCandidatePriorityKey(
    const ConflictCandidate &candidate,
    ConflictCardinality classification, bool geometric_candidate) {
  // Lexicographic order:
  //   1) cardinality (PC remains the dominant decision),
  //   2) a candidate that can enter corridor safety validation,
  //   3) time, vertex before edge, deterministic agent IDs.
  const unsigned long long classification_key =
      static_cast<unsigned long long>(classification);
  const unsigned long long reasoning_key =
      geometric_candidate ? 0ULL : 1ULL;
  const unsigned long long time_key =
      static_cast<unsigned long long>(candidate.time);
  const unsigned long long type_key =
      candidate.type == ConflictCandidateType::kVertex ? 0ULL : 1ULL;
  return (classification_key << 62) | (reasoning_key << 61) |
         (time_key << 40) | (type_key << 39) |
         (static_cast<unsigned long long>(candidate.agent1) << 16) |
         static_cast<unsigned long long>(candidate.agent2);
}

__global__ void ReduceBestConflictCandidateKey(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[candidate_id];
  if (classification == ConflictCardinality::kUnclassified) return;
  const ConflictCandidate candidate =
      candidate_pool->candidates[candidate_id];
  const unsigned long long key =
      ConflictCandidatePriorityKey(candidate, classification);
  atomicMin(&probe_pool->best_candidate_key, key);
}

__global__ void FinalizeBestConflictCandidate(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[candidate_id];
  if (candidate_id == candidate_pool->selected_storage_index) {
    probe_pool->original_selected_classification =
        static_cast<int>(classification);
  }
  if (classification == ConflictCardinality::kUnclassified) return;
  const unsigned long long key = ConflictCandidatePriorityKey(
      candidate_pool->candidates[candidate_id], classification);
  if (key == probe_pool->best_candidate_key) {
    atomicMin(&probe_pool->best_candidate_index, candidate_id);
  }
}

__global__ void ReduceBestJointConflictCandidateKey(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[candidate_id];
  if (classification == ConflictCardinality::kUnclassified) return;
  const unsigned long long key = JointConflictCandidatePriorityKey(
      candidate_pool->candidates[candidate_id], classification,
      corridor_annotations[candidate_id].geometric_candidate != 0);
  atomicMin(&probe_pool->joint_best_candidate_key, key);
}

__global__ void FinalizeBestJointConflictCandidate(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[candidate_id];
  if (classification == ConflictCardinality::kUnclassified) return;
  const unsigned long long key = JointConflictCandidatePriorityKey(
      candidate_pool->candidates[candidate_id], classification,
      corridor_annotations[candidate_id].geometric_candidate != 0);
  if (key == probe_pool->joint_best_candidate_key) {
    atomicMin(&probe_pool->joint_best_candidate_index, candidate_id);
  }
}

__global__ void ReduceCorridorTopKCandidateKey(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    int rank, bool restrict_to_best_pc_class) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (rank < 0 || rank >= probe_pool->corridor_topk_requested ||
      rank >= kMaxCorridorTopK ||
      candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity)) {
    return;
  }
  if (corridor_annotations[candidate_id].geometric_candidate == 0) {
    return;
  }
  // A single physical corridor traversal can create several vertex/edge
  // conflicts at different timesteps.  Once one representative has occupied
  // an earlier Top-K rank, do not spend another validation slot on the same
  // (corridor, unordered agent pair, normalized direction) group.
  const unsigned long long canonical_key =
      corridor_annotations[candidate_id].canonical_key;
  if (canonical_key == ~0ULL) return;
  for (int previous_rank = 0; previous_rank < rank; ++previous_rank) {
    const unsigned int previous_index =
        probe_pool->corridor_topk_candidate_indices[previous_rank];
    if (previous_index == 0xFFFFFFFFu ||
        previous_index >= stored_candidate_count) {
      continue;
    }
    if (corridor_annotations[previous_index].canonical_key ==
        canonical_key) {
      return;
    }
  }
  ConflictCardinality classification = ConflictCardinality::kCardinal;
  if (restrict_to_best_pc_class) {
    const unsigned int pc_index = probe_pool->best_candidate_index;
    if (pc_index >= stored_candidate_count) return;
    const ConflictCardinality best_classification =
        probe_pool->candidate_classifications[pc_index];
    classification =
        probe_pool->candidate_classifications[candidate_id];
    if (classification != best_classification ||
        classification == ConflictCardinality::kUnclassified) {
      return;
    }
  }
  const unsigned long long key = CorridorBenefitCostPriorityKey(
      candidate_pool->candidates[candidate_id],
      corridor_annotations[candidate_id]);
  if (rank > 0 &&
      key <= probe_pool->corridor_topk_candidate_keys[rank - 1]) {
    return;
  }
  atomicMin(&probe_pool->corridor_topk_candidate_keys[rank], key);
}

__global__ void FinalizeCorridorTopKCandidateIndex(
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    int rank, bool restrict_to_best_pc_class) {
  const unsigned int candidate_id =
      blockIdx.x * blockDim.x + threadIdx.x;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (rank < 0 || rank >= probe_pool->corridor_topk_requested ||
      rank >= kMaxCorridorTopK ||
      candidate_id >= stored_candidate_count ||
      candidate_id >=
          static_cast<unsigned int>(probe_pool->classification_capacity) ||
      corridor_annotations[candidate_id].geometric_candidate == 0) {
    return;
  }
  const unsigned long long canonical_key =
      corridor_annotations[candidate_id].canonical_key;
  if (canonical_key == ~0ULL) return;
  for (int previous_rank = 0; previous_rank < rank; ++previous_rank) {
    const unsigned int previous_index =
        probe_pool->corridor_topk_candidate_indices[previous_rank];
    if (previous_index == 0xFFFFFFFFu ||
        previous_index >= stored_candidate_count) {
      continue;
    }
    if (corridor_annotations[previous_index].canonical_key ==
        canonical_key) {
      return;
    }
  }
  ConflictCardinality classification = ConflictCardinality::kCardinal;
  if (restrict_to_best_pc_class) {
    const unsigned int pc_index = probe_pool->best_candidate_index;
    if (pc_index >= stored_candidate_count) return;
    const ConflictCardinality best_classification =
        probe_pool->candidate_classifications[pc_index];
    classification = probe_pool->candidate_classifications[candidate_id];
    if (classification != best_classification ||
        classification == ConflictCardinality::kUnclassified) {
      return;
    }
  }
  const unsigned long long key = CorridorBenefitCostPriorityKey(
      candidate_pool->candidates[candidate_id],
      corridor_annotations[candidate_id]);
  if (key == probe_pool->corridor_topk_candidate_keys[rank]) {
    atomicMin(&probe_pool->corridor_topk_candidate_indices[rank],
              candidate_id);
  }
}

__global__ void FinalizeCorridorTopKCandidateCount(
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    bool adaptive_policy) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  unsigned int count = 0;
  const int requested =
      min(probe_pool->corridor_topk_requested, kMaxCorridorTopK);
  for (int rank = 0; rank < requested; ++rank) {
    if (probe_pool->corridor_topk_candidate_indices[rank] ==
        0xFFFFFFFFu) {
      break;
    }
    ++count;
  }
  probe_pool->corridor_topk_ranked_count = count;
  if (count == 0) {
    probe_pool->corridor_topk_candidate_count = 0;
    probe_pool->corridor_topk_adaptive_skipped_count = 0;
    probe_pool->corridor_topk_budget_skipped_count = 0;
    probe_pool->corridor_topk_marginal_skipped_count = 0;
    return;
  }

  // Fixed-K is a strict control: after the shared candidate generation,
  // filtering, structural deduplication and benefit-cost ranking stages, it
  // validates every retained rank up to min(K, N).  Only the adaptive policy
  // is allowed to shorten this ranked prefix.
  if (!adaptive_policy) {
    probe_pool->corridor_topk_candidate_count = count;
    probe_pool->corridor_topk_adaptive_skipped_count = 0;
    probe_pool->corridor_topk_budget_skipped_count = 0;
    probe_pool->corridor_topk_marginal_skipped_count = 0;
    return;
  }

  const unsigned int first_index =
      probe_pool->corridor_topk_candidate_indices[0];
  const CorridorConflictCandidate first =
      corridor_annotations[first_index];
  const long long first_cost =
      max(1, first.predicted_validation_cost);
  const long long budget = max(3LL * first_cost, first_cost + 32LL);
  const int minimum_keep = count > 1 && requested > 1 ? 2 : 1;
  long long cumulative_cost = 0;
  unsigned int effective_count = 0;
  for (unsigned int rank = 0; rank < count; ++rank) {
    const unsigned int candidate_index =
        probe_pool->corridor_topk_candidate_indices[rank];
    const CorridorConflictCandidate candidate =
        corridor_annotations[candidate_index];
    const long long candidate_cost =
        max(1, candidate.predicted_validation_cost);
    const bool marginal_ratio_too_low =
        4LL * max(1, candidate.predicted_benefit) * first_cost <
        static_cast<long long>(max(1, first.predicted_benefit)) *
            candidate_cost;
    if (rank >= static_cast<unsigned int>(minimum_keep)) {
      const unsigned int skipped = count - rank;
      if (cumulative_cost + candidate_cost > budget) {
        probe_pool->corridor_topk_budget_skipped_count = skipped;
        break;
      }
      if (marginal_ratio_too_low) {
        probe_pool->corridor_topk_marginal_skipped_count = skipped;
        break;
      }
    }
    cumulative_cost += candidate_cost;
    ++effective_count;
  }
  probe_pool->corridor_topk_candidate_count = effective_count;
  probe_pool->corridor_topk_adaptive_skipped_count =
      count - effective_count;
}

__global__ void MaterializeCorridorTopKCandidates(
    const ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    CorridorConflictCandidate *topk_candidates) {
  const int rank = blockIdx.x * blockDim.x + threadIdx.x;
  if (rank >= probe_pool->corridor_topk_requested ||
      rank >= kMaxCorridorTopK) {
    return;
  }
  CorridorConflictCandidate candidate{};
  candidate.valid = 0;
  candidate.geometric_candidate = 0;
  candidate.safe_interval_candidate = 0;
  candidate.corridor_id = -1;
  if (rank < static_cast<int>(
                 probe_pool->corridor_topk_candidate_count)) {
    const unsigned int candidate_index =
        probe_pool->corridor_topk_candidate_indices[rank];
    if (candidate_index <
        static_cast<unsigned int>(
            probe_pool->classification_capacity)) {
      candidate = corridor_annotations[candidate_index];
    }
  }
  topk_candidates[rank] = candidate;
}

__global__ void MaterializePseudoVertexTopKProbeTasks(
    GPUCBSData *data, int current_node_id,
    const CorridorConflictCandidate *topk_candidates,
    int topk_count, ConflictProbeTaskPool *probe_pool) {
  const int task_id = blockIdx.x * blockDim.x + threadIdx.x;
  const int task_count = 4 * topk_count;
  if (task_id >= task_count) return;

  ConflictProbeTask task{};
  task.max_allowed_cost = -1;
  task.result = ConflictProbeResult::kInvalid;
  task.audit_only = 0;
  const int rank = task_id / 4;
  const int layer_probe = task_id % 4;
  const CorridorConflictCandidate candidate = topk_candidates[rank];
  if (candidate.mdd_validation_pending == 0) {
    probe_pool->tasks[task_id] = task;
    return;
  }

  const int agent_index = layer_probe / 2;
  const int time_offset = layer_probe % 2 == 0 ? -1 : 1;
  const int conflict_time = candidate.traversal[0].exit_time;
  const int query_time = conflict_time + time_offset;
  const int agent_id = candidate.agent[agent_index];
  const HLNode &node = data->hl_node_pool->GetData(current_node_id);
  const Range path_range = data->agent_path_pool->GetData(
      node.agent_path_range.l + agent_id);
  if (query_time < 0 || query_time >= path_range.Length()) {
    probe_pool->tasks[task_id] = task;
    return;
  }
  int x;
  int y;
  GetPathLocation(data->path_pool, path_range, query_time, &x, &y);
  const ConstraintRange base_constraints =
      data->agent_constraint_range_pool->GetData(
          node.agent_constraint_range.l + agent_id);
  task.candidate_id = static_cast<unsigned int>(rank);
  task.parent_hl_node_id = current_node_id;
  task.branch = layer_probe;
  task.agent_id = agent_id;
  task.vc_range = base_constraints.vc;
  task.ec_range = base_constraints.ec;
  task.cc_range = base_constraints.cc;
  task.original_path_cost = path_range.Length() - 1;
  task.max_allowed_cost = task.original_path_cost;
  task.time = query_time;
  task.x1 = x;
  task.y1 = y;
  task.x2 = -1;
  task.y2 = -1;
  task.type = ConflictCandidateType::kVertex;
  task.result = ConflictProbeResult::kPending;
  task.low_level_node_entries = 0;
  task.audit_only = 1;
  probe_pool->tasks[task_id] = task;
}

__global__ void CertifyPseudoVertexTopKCandidates(
    CorridorConflictCandidate *topk_candidates, int topk_count,
    const ConflictProbeTaskPool *probe_pool) {
  const int rank = blockIdx.x * blockDim.x + threadIdx.x;
  if (rank >= topk_count) return;
  CorridorConflictCandidate *candidate = topk_candidates + rank;
  if (candidate->mdd_validation_pending == 0) return;

  bool unique = true;
  for (int probe = 0; probe < 4; ++probe) {
    if (probe_pool->tasks[4 * rank + probe].result !=
        ConflictProbeResult::kNoEqualCostPath) {
      unique = false;
      break;
    }
  }
  candidate->mdd_validation_pending = 0;
  candidate->valid = unique ? 1 : 0;
  candidate->reject_reason =
      unique ? CorridorRejectReason::kNone
             : CorridorRejectReason::kMDDNotUnique;
}

__global__ void SelectValidatedCorridorTopKCandidate(
    GPUCBSData *data,
    const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *topk_candidates,
    CorridorConflictCandidate *selected_candidate,
    bool apply_corridor_pruning,
    bool compare_against_pc) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  selected_candidate->valid = 0;
  selected_candidate->geometric_candidate = 0;
  selected_candidate->safe_interval_candidate = 0;
  selected_candidate->corridor_id = -1;

  const unsigned int count =
      min(probe_pool->corridor_topk_candidate_count,
          static_cast<unsigned int>(kMaxCorridorTopK));
  unsigned int selected_rank = 0xFFFFFFFFu;
  for (unsigned int rank = 0; rank < count; ++rank) {
    if (topk_candidates[rank].valid != 0) {
      selected_rank = rank;
      break;
    }
  }
  if (selected_rank == 0xFFFFFFFFu) {
    // The ordinary PC candidate has already been applied. Count the
    // zero-geometric-candidate case as a fallback as well, so this rate is
    // defined over every CT node evaluated by the Top-K policy.
    probe_pool->corridor_topk_standard_fallback = 1;
    return;
  }

  const unsigned int selected_index =
      probe_pool->corridor_topk_candidate_indices[selected_rank];
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  if (selected_index >= stored_candidate_count) {
    probe_pool->corridor_topk_standard_fallback = 1;
    return;
  }
  const ConflictCandidate conflict =
      candidate_pool->candidates[selected_index];
  *selected_candidate = topk_candidates[selected_rank];
  probe_pool->corridor_topk_selected_candidate_index =
      selected_index;
  probe_pool->corridor_topk_selected_rank =
      static_cast<int>(selected_rank) + 1;
  probe_pool->corridor_topk_selected_time = conflict.time;
  probe_pool->corridor_topk_selected_is_vertex =
      conflict.type == ConflictCandidateType::kVertex ? 1 : 0;
  probe_pool->corridor_topk_selected_subtype =
      static_cast<int>(topk_candidates[selected_rank].subtype);
  const unsigned int fallback_index =
      compare_against_pc ? probe_pool->best_candidate_index
                         : candidate_pool->selected_storage_index;
  probe_pool->corridor_topk_selection_differs_from_pc =
      selected_index == fallback_index ? 0 : 1;
  probe_pool->corridor_topk_selection_applied = 1;
  data->conflict[0] = conflict.agent1;
  data->conflict[1] = conflict.agent2;
  data->conflict[2] = conflict.time;
  data->conflict[3] = conflict.x1;
  data->conflict[4] = conflict.y1;
  data->conflict[5] = conflict.x2;
  data->conflict[6] = conflict.y2;
  // A verified candidate can either materialize the two corridor macro
  // constraints or, in screen-only configurations, select an ordinary CBS
  // split without changing the search-space cover.
  data->conflict_state =
      apply_corridor_pruning
          ? ConflictState::kCorridorConflict
          : (conflict.type == ConflictCandidateType::kVertex
                 ? ConflictState::kVertexConflict
                 : ConflictState::kEdgeConflict);
}

__global__ void ApplyBestConflictCandidate(
    GPUCBSData *data, const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool, bool apply_prioritization) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  const unsigned int best_index = probe_pool->best_candidate_index;
  const unsigned int selected_index =
      candidate_pool->selected_storage_index;
  const bool complete =
      candidate_pool->total_count == stored_candidate_count &&
      probe_pool->classified_candidate_count == stored_candidate_count &&
      probe_pool->invalid_task_count == 0 &&
      probe_pool->validation_error_count == 0;
  if (!complete || candidate_pool->selected_candidate_present == 0 ||
      selected_index >= stored_candidate_count ||
      best_index >= stored_candidate_count) {
    return;
  }

  const ConflictCandidate candidate =
      candidate_pool->candidates[best_index];
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[best_index];
  probe_pool->best_candidate_classification =
      static_cast<int>(classification);
  probe_pool->best_candidate_time = candidate.time;
  probe_pool->best_candidate_is_vertex =
      candidate.type == ConflictCandidateType::kVertex ? 1 : 0;
  probe_pool->selection_decision_valid = 1;
  probe_pool->selection_differs_from_original =
      best_index == selected_index ? 0 : 1;
  if (!apply_prioritization) return;
  probe_pool->selection_applied = 1;
  if (best_index == selected_index) return;

  data->conflict[0] = candidate.agent1;
  data->conflict[1] = candidate.agent2;
  data->conflict[2] = candidate.time;
  data->conflict[3] = candidate.x1;
  data->conflict[4] = candidate.y1;
  data->conflict[5] = candidate.x2;
  data->conflict[6] = candidate.y2;
  data->conflict_state =
      candidate.type == ConflictCandidateType::kVertex
          ? ConflictState::kVertexConflict
          : ConflictState::kEdgeConflict;
}

__global__ void ApplyBestJointConflictCandidate(
    GPUCBSData *data, const ConflictCandidatePool *candidate_pool,
    ConflictProbeTaskPool *probe_pool,
    const CorridorConflictCandidate *corridor_annotations,
    bool apply_prioritization) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  const unsigned int stored_candidate_count =
      min(candidate_pool->total_count,
          static_cast<unsigned int>(candidate_pool->capacity));
  const unsigned int joint_index =
      probe_pool->joint_best_candidate_index;
  const unsigned int pc_index = probe_pool->best_candidate_index;
  const bool complete =
      candidate_pool->total_count == stored_candidate_count &&
      probe_pool->classified_candidate_count == stored_candidate_count &&
      probe_pool->invalid_task_count == 0 &&
      probe_pool->validation_error_count == 0;
  if (!complete || candidate_pool->selected_candidate_present == 0 ||
      joint_index >= stored_candidate_count ||
      pc_index >= stored_candidate_count) {
    return;
  }

  const ConflictCandidate candidate =
      candidate_pool->candidates[joint_index];
  const ConflictCardinality classification =
      probe_pool->candidate_classifications[joint_index];
  probe_pool->joint_best_candidate_classification =
      static_cast<int>(classification);
  probe_pool->joint_best_candidate_time = candidate.time;
  probe_pool->joint_best_candidate_is_vertex =
      candidate.type == ConflictCandidateType::kVertex ? 1 : 0;
  probe_pool->joint_selection_decision_valid = 1;
  probe_pool->joint_selection_differs_from_pc =
      joint_index == pc_index ? 0 : 1;
  probe_pool->joint_selected_geometric_candidate =
      corridor_annotations[joint_index].geometric_candidate != 0 ? 1 : 0;
  if (!apply_prioritization) return;

  probe_pool->joint_selection_applied = 1;
  data->conflict[0] = candidate.agent1;
  data->conflict[1] = candidate.agent2;
  data->conflict[2] = candidate.time;
  data->conflict[3] = candidate.x1;
  data->conflict[4] = candidate.y1;
  data->conflict[5] = candidate.x2;
  data->conflict[6] = candidate.y2;
  data->conflict_state =
      candidate.type == ConflictCandidateType::kVertex
          ? ConflictState::kVertexConflict
          : ConflictState::kEdgeConflict;
}

__global__ void GetSolution(int min_cost_node_id, GPUCBSData *data,
                            int *gpu_path_size, int *gpu_path) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  // printf("min_cost_node_id:%d\n", min_cost_node_id);
  auto &hl_node = data->hl_node_pool->GetData(min_cost_node_id);
  int agent_size = hl_node.agent_path_range.Length();
  for (int agent_id = bid; agent_id < agent_size; agent_id += block_num) {
    auto &range = data->agent_path_pool->GetData(
        hl_node.agent_path_range.l + agent_id);
    auto path_size = range.Length();
    int path_base = 2*PATH_CAPACITY*agent_id;
    // printf("agent_id: %d\n", agent_id);
    for (int i = tid; i < path_size; i += thread_num) {
      // printf("gpu_path[%d]: %d\n",  path_base + i * 2, data->path_pool->GetX(range.l + i));
      // printf("gpu_path[%d]: %d\n",  path_base + i * 2 + 1, data->path_pool->GetY(range.l + i));
      gpu_path[path_base + i * 2] = data->path_pool->GetX(range.l + i);
      gpu_path[path_base + i * 2 + 1] =
          data->path_pool->GetY(range.l + i);
    }
    if (tid == 0) {
      // printf("gpu_path_size[%d]: %d\n",  agent_id, path_size);
      gpu_path_size[agent_id] = path_size;
      // printf("ok!\n");
    }
  }
}

void GPUCBS::BuildSolution(const std::vector<Agent> &agents,
                               const int &min_cost_node_id, GPUCBSData *data,
                               std::vector<std::vector<Location>> *solution) {
  NEW_ARRAY(int, cpu_path, gpu_path, agents.size() * 2 * PATH_CAPACITY);
  NEW_ARRAY(int, cpu_path_size, gpu_path_size, agents.size());

  GetSolution<<<GRID_DIM, BLOCK_DIM>>>(min_cost_node_id, data, gpu_path_size,
                                gpu_path);
  
  CHECK(cudaMemcpy(cpu_path_size, gpu_path_size, agents.size() * sizeof(int),
                   cudaMemcpyDeviceToHost));
  CHECK(cudaMemcpy(cpu_path, gpu_path,
                   agents.size() * 2 * PATH_CAPACITY * sizeof(int),
                   cudaMemcpyDeviceToHost));
  // printf("finish gpu get solution\n");
  solution->clear();
  solution->resize(agents.size());
  for (size_t i = 0; i < agents.size(); i++) {
    int base = 2 * PATH_CAPACITY * i;
    for (int j = 0; j < cpu_path_size[i]; j++)
      (*solution)[i].emplace_back(
          Location(cpu_path[base + j * 2], cpu_path[base + j * 2 + 1]));
  }

  CHECK(cudaFree(gpu_path_size));
  delete cpu_path_size;
  CHECK(cudaFree(gpu_path));
  delete cpu_path;
}


bool GPUCBS::CoreSearch(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution,
              GPUCBSData *data) {
  cudaEvent_t start, end;
  cudaEventCreate(&start); 
  cudaEventCreate(&end);  

  cudaEventRecord(start, 0);
  // Initialization Stage
  if (!BuildInitialNode(agents, data)) {
    Statistics::GetInstance().SetGACBSTimedOut(false);
    if (collect_diagnostics_) {
      Statistics::GetInstance().SetHighLevelConflictImpactAudit(
          HighLevelConflictImpactAudit{});
    }
    cudaEventDestroy(start);
    cudaEventDestroy(end);
    return false;
  }
  cudaEventRecord(end, 0);
  cudaEventSynchronize(end);
  float run_time;
  cudaEventElapsedTime(&run_time, start, end);
  Statistics::GetInstance().AddInitlizeTime(run_time/1000.0);

  NEW_BASE_TYPE(int, cpu_current_hl_node_id, gpu_current_hl_node_id);
  NEW_BASE_TYPE(int, cpu_idle_block_id, gpu_idle_block_id);
  bool* gpu_is_error;
  CHECK(cudaMalloc(&gpu_is_error, sizeof(bool)));
  CHECK(cudaMemset(gpu_is_error, 0, sizeof(bool)));
  NEW_BASE_TYPE(int, cpu_status, gpu_status);
  NEW_BASE_TYPE(int, cpu_current_cost, gpu_current_cost);
  NEW_BASE_TYPE(bool, cpu_is_have_work_task, gpu_is_have_work_task);
  NEW_BASE_TYPE(int, cpu_first_conflict_time, gpu_first_conflict_time);
  NEW_BASE_TYPE(int, cpu_finish_task_id, gpu_finish_task_id);
  NEW_BASE_TYPE(int, cpu_low_level_node_num, gpu_low_level_node_num);
  HLSplitChildReplanResult *gpu_split_child_result = nullptr;
  CorridorConflictCandidate cpu_corridor_candidate{};
  CorridorConflictCandidate *gpu_corridor_candidate = nullptr;
  int *gpu_corridor_probe_reachability = nullptr;
  int *gpu_corridor_earliest_arrival = nullptr;
  int *gpu_corridor_bypass_arrival = nullptr;
  ConflictCandidate *gpu_conflict_candidates = nullptr;
  ConflictCandidatePool cpu_conflict_candidate_pool{};
  ConflictCandidatePool *gpu_conflict_candidate_pool = nullptr;
  ConflictProbeTask *gpu_conflict_probe_tasks = nullptr;
  ConflictCardinality *gpu_conflict_probe_classifications = nullptr;
  unsigned char *gpu_conflict_probe_reachability = nullptr;
  CorridorConflictCandidate *gpu_joint_corridor_annotations = nullptr;
  CorridorConflictCandidate *gpu_corridor_topk_candidates = nullptr;
  int *gpu_corridor_topk_probe_reachability = nullptr;
  int *gpu_corridor_topk_earliest_arrival = nullptr;
  int *gpu_corridor_topk_bypass_arrival = nullptr;
  ConflictProbeTaskPool cpu_conflict_probe_task_pool{};
  ConflictProbeTaskPool *gpu_conflict_probe_task_pool = nullptr;
  const int corridor_probe_cell_count = env_.dimx() * env_.dimy();
  const bool enable_conflict_classification =
      enable_conflict_candidate_enumeration_ &&
      (!enable_corridor_topk_selection_ ||
       corridor_topk_requires_pc_classification_ ||
       enable_conflict_prioritization_ ||
       enable_joint_candidate_selection_);
  if (enable_corridor_reasoning_) {
    CHECK(cudaMalloc(&gpu_corridor_candidate,
                     sizeof(CorridorConflictCandidate)));
    CHECK(cudaMalloc(
        &gpu_corridor_probe_reachability,
        static_cast<size_t>(4) * corridor_probe_cell_count * sizeof(int)));
    CHECK(cudaMalloc(&gpu_corridor_earliest_arrival, 2 * sizeof(int)));
    CHECK(cudaMalloc(&gpu_corridor_bypass_arrival, 2 * sizeof(int)));
  }
  if (enable_conflict_candidate_enumeration_) {
    CHECK(cudaMalloc(
        &gpu_conflict_candidates,
        static_cast<size_t>(kConflictCandidatePoolCapacity) *
            sizeof(ConflictCandidate)));
    cpu_conflict_candidate_pool.candidates = gpu_conflict_candidates;
    cpu_conflict_candidate_pool.capacity =
        kConflictCandidatePoolCapacity;
    cpu_conflict_candidate_pool.total_count = 0;
    cpu_conflict_candidate_pool.vertex_count = 0;
    cpu_conflict_candidate_pool.edge_count = 0;
    cpu_conflict_candidate_pool.selected_candidate_present = 0;
    cpu_conflict_candidate_pool.selected_storage_index = 0xFFFFFFFFu;
    cpu_conflict_candidate_pool.candidates_before_selected_priority = 0;
    cpu_conflict_candidate_pool.candidates_at_selected_priority = 0;
    cpu_conflict_candidate_pool.candidates_before_selected_key = 0;
    cpu_conflict_candidate_pool.candidates_after_selected_priority = 0;
    CHECK(cudaMalloc(&gpu_conflict_candidate_pool,
                     sizeof(ConflictCandidatePool)));
    CHECK(cudaMemcpy(gpu_conflict_candidate_pool,
                     &cpu_conflict_candidate_pool,
                     sizeof(ConflictCandidatePool),
                     cudaMemcpyHostToDevice));
    if (enable_conflict_classification) {
      CHECK(cudaMalloc(
          &gpu_conflict_probe_tasks,
          static_cast<size_t>(kConflictProbeTaskPoolCapacity) *
              sizeof(ConflictProbeTask)));
      CHECK(cudaMalloc(
          &gpu_conflict_probe_classifications,
          static_cast<size_t>(kConflictCandidatePoolCapacity) *
              sizeof(ConflictCardinality)));
      CHECK(cudaMalloc(
          &gpu_conflict_probe_reachability,
          static_cast<size_t>(kConflictProbeBatchCapacity) * 2 *
              corridor_probe_cell_count * sizeof(unsigned char)));
    }
    cpu_conflict_probe_task_pool.tasks = gpu_conflict_probe_tasks;
    cpu_conflict_probe_task_pool.candidate_classifications =
        gpu_conflict_probe_classifications;
    cpu_conflict_probe_task_pool.capacity =
        kConflictProbeTaskPoolCapacity;
    cpu_conflict_probe_task_pool.classification_capacity =
        kConflictCandidatePoolCapacity;
    cpu_conflict_probe_task_pool.expected_task_count = 0;
    cpu_conflict_probe_task_pool.task_count = 0;
    cpu_conflict_probe_task_pool.dropped_task_count = 0;
    cpu_conflict_probe_task_pool.validation_error_count = 0;
    cpu_conflict_probe_task_pool.executed_task_count = 0;
    cpu_conflict_probe_task_pool.equal_cost_path_count = 0;
    cpu_conflict_probe_task_pool.no_equal_cost_path_count = 0;
    cpu_conflict_probe_task_pool.invalid_task_count = 0;
    cpu_conflict_probe_task_pool.classified_candidate_count = 0;
    cpu_conflict_probe_task_pool.cardinal_candidate_count = 0;
    cpu_conflict_probe_task_pool.semi_cardinal_candidate_count = 0;
    cpu_conflict_probe_task_pool.non_cardinal_candidate_count = 0;
    cpu_conflict_probe_task_pool.best_candidate_key = ~0ULL;
    cpu_conflict_probe_task_pool.best_candidate_index = 0xFFFFFFFFu;
    cpu_conflict_probe_task_pool.original_selected_classification =
        static_cast<int>(ConflictCardinality::kUnclassified);
    cpu_conflict_probe_task_pool.best_candidate_classification =
        static_cast<int>(ConflictCardinality::kUnclassified);
    cpu_conflict_probe_task_pool.best_candidate_time = -1;
    cpu_conflict_probe_task_pool.best_candidate_is_vertex = 0;
    cpu_conflict_probe_task_pool.selection_decision_valid = 0;
    cpu_conflict_probe_task_pool.selection_differs_from_original = 0;
    cpu_conflict_probe_task_pool.selection_applied = 0;
    cpu_conflict_probe_task_pool.joint_best_candidate_key = ~0ULL;
    cpu_conflict_probe_task_pool.joint_best_candidate_index = 0xFFFFFFFFu;
    cpu_conflict_probe_task_pool.joint_geometric_candidate_count = 0;
    cpu_conflict_probe_task_pool.joint_geometric_cardinal_count = 0;
    cpu_conflict_probe_task_pool.joint_geometric_semi_cardinal_count = 0;
    cpu_conflict_probe_task_pool.joint_geometric_non_cardinal_count = 0;
    cpu_conflict_probe_task_pool.joint_best_candidate_classification =
        static_cast<int>(ConflictCardinality::kUnclassified);
    cpu_conflict_probe_task_pool.joint_best_candidate_time = -1;
    cpu_conflict_probe_task_pool.joint_best_candidate_is_vertex = 0;
    cpu_conflict_probe_task_pool.joint_selection_decision_valid = 0;
    cpu_conflict_probe_task_pool.joint_selection_differs_from_pc = 0;
    cpu_conflict_probe_task_pool.joint_selected_geometric_candidate = 0;
    cpu_conflict_probe_task_pool.joint_selection_applied = 0;
    cpu_conflict_probe_task_pool.corridor_topk_requested =
        enable_corridor_topk_selection_
            ? std::min(corridor_top_k_, kMaxCorridorTopK)
            : 0;
    cpu_conflict_probe_task_pool.corridor_topk_ranked_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_candidate_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_adaptive_skipped_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_budget_skipped_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_marginal_skipped_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_validated_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_safe_count = 0;
    cpu_conflict_probe_task_pool.corridor_topk_accepted_count = 0;
    cpu_conflict_probe_task_pool
        .corridor_topk_selected_candidate_index = 0xFFFFFFFFu;
    cpu_conflict_probe_task_pool.corridor_topk_selected_rank = 0;
    cpu_conflict_probe_task_pool.corridor_topk_selected_time = -1;
    cpu_conflict_probe_task_pool
        .corridor_topk_selected_is_vertex = 0;
    cpu_conflict_probe_task_pool.corridor_topk_selected_subtype = -1;
    cpu_conflict_probe_task_pool.corridor_topk_selection_applied = 0;
    cpu_conflict_probe_task_pool
        .corridor_topk_selection_differs_from_pc = 0;
    cpu_conflict_probe_task_pool.corridor_topk_standard_fallback = 0;
    for (int rank = 0; rank < kMaxCorridorTopK; ++rank) {
      cpu_conflict_probe_task_pool
          .corridor_topk_candidate_keys[rank] = ~0ULL;
      cpu_conflict_probe_task_pool
          .corridor_topk_candidate_indices[rank] = 0xFFFFFFFFu;
    }
    CHECK(cudaMalloc(&gpu_conflict_probe_task_pool,
                     sizeof(ConflictProbeTaskPool)));
    CHECK(cudaMemcpy(gpu_conflict_probe_task_pool,
                     &cpu_conflict_probe_task_pool,
                     sizeof(ConflictProbeTaskPool),
                     cudaMemcpyHostToDevice));
    if (enable_joint_candidate_selection_ ||
        enable_corridor_topk_selection_) {
      CHECK(cudaMalloc(
          &gpu_joint_corridor_annotations,
          static_cast<size_t>(kConflictCandidatePoolCapacity) *
              sizeof(CorridorConflictCandidate)));
    }
    if (enable_corridor_topk_selection_) {
      const int topk_capacity =
          std::min(corridor_top_k_, kMaxCorridorTopK);
      CHECK(cudaMalloc(
          &gpu_corridor_topk_candidates,
          static_cast<size_t>(topk_capacity) *
              sizeof(CorridorConflictCandidate)));
      CHECK(cudaMalloc(
          &gpu_corridor_topk_probe_reachability,
          static_cast<size_t>(topk_capacity) * 4 *
              corridor_probe_cell_count * sizeof(int)));
      CHECK(cudaMalloc(
          &gpu_corridor_topk_earliest_arrival,
          static_cast<size_t>(topk_capacity) * 2 * sizeof(int)));
      CHECK(cudaMalloc(
          &gpu_corridor_topk_bypass_arrival,
          static_cast<size_t>(topk_capacity) * 2 * sizeof(int)));
    }
  }
  HLSplitImpactCollector split_impact_collector;
  if (collect_diagnostics_) {
    CHECK(cudaMalloc(&gpu_split_child_result,
                     sizeof(HLSplitChildReplanResult)));
  }

  int min_cost = 2147483647;
  int min_cost_node_id = -1;
  bool timed_out = false;
  bool out_of_memory = false;
  const auto record_memory_failure = [&out_of_memory](
                                       GACBSMemoryFailure failure,
                                       const char* stage) {
    if (failure == GACBSMemoryFailure::kNone) return false;
    RecordGACBSMemoryFailure(failure, stage);
    out_of_memory = true;
    return true;
  };
  const auto search_start = std::chrono::steady_clock::now();
  const auto time_limit_reached = [this, &search_start]() {
    return time_limit_seconds_ > 0.0 &&
           std::chrono::duration_cast<std::chrono::duration<double>>(
               std::chrono::steady_clock::now() - search_start)
                   .count() >= time_limit_seconds_;
  };
  while (!timed_out) {
    if (time_limit_reached()) {
      timed_out = true;
      break;
    }
    InitDataForEachIteration<<<1, 1>>>(data);
    while (true) {
      if (time_limit_reached()) {
        timed_out = true;
        break;
      }
      // Allocation Stage
      CHECK(cudaMemset(gpu_idle_block_id, 255, sizeof(int)));
      CHECK(cudaMemset(gpu_is_have_work_task, 0, sizeof(bool)));
      GetIdleTask<<<1, BLOCK_DIM>>>(data, gpu_idle_block_id,
                                     gpu_is_have_work_task);
      CHECK(cudaMemcpy(&cpu_idle_block_id, gpu_idle_block_id, sizeof(int),
                       cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_is_have_work_task, gpu_is_have_work_task,
                       sizeof(bool), cudaMemcpyDeviceToHost));
      if (cpu_idle_block_id < 0) break;
      GetHLNode<<<1, 1>>>(data, gpu_current_cost, gpu_current_hl_node_id,
                          gpu_status);
      CHECK(cudaMemcpy(&cpu_current_hl_node_id, gpu_current_hl_node_id,
                       sizeof(int), cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_status, gpu_status, sizeof(int),
                       cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_current_cost, gpu_current_cost, sizeof(int),
                       cudaMemcpyDeviceToHost));
      if (cpu_status == 0) {
        break;
      }
      if (cpu_status == 1) {
        Statistics::GetInstance().AddHighLevelHeapPop();
        if (cpu_current_cost >= min_cost) {
          // A heap minimum is not a global lower bound while GPU low-level
          // replans are still in flight.  Such a task was spawned from a
          // lower-cost parent and can later insert a child below min_cost.
          // Drain all in-flight tasks before declaring the incumbent optimal.
          // The node just popped is safe to discard because its own cost is
          // already no smaller than the incumbent.
          if (!cpu_is_have_work_task) {
            Statistics::GetInstance().AddHighLevelHeapCostBoundClear();
            ClearHeap<<<1, 1>>>(data);
          }
          break;
        }
        Statistics::GetInstance().AddHighLevelConflictCheck();
        CHECK(cudaMemset(gpu_is_have_work_task, 0, sizeof(bool)));
        cudaEventRecord(start, 0); 
        InitFirstConflictTime<<<1, 1>>>(gpu_first_conflict_time);
        GetFirstConflictTime<<<GRID_DIM, BLOCK_DIM>>>(
            data, gpu_current_hl_node_id, gpu_first_conflict_time);
        CHECK(cudaMemcpy(&cpu_first_conflict_time, gpu_first_conflict_time,
                         sizeof(int), cudaMemcpyDeviceToHost));
        // puts("777");
        // printf("  cpu_first_conflict_time:%d type= %d\n", 
        //        cpu_first_conflict_time / 2, cpu_first_conflict_time % 2);
        if (cpu_first_conflict_time == INT_MAX) {
          Statistics::GetInstance().AddHighLevelConflictFreeNode();
          cudaEventRecord(end, 0);
          cudaEventSynchronize(end);
          float run_time;
          cudaEventElapsedTime(&run_time, start, end);
          Statistics::GetInstance().AddConflictTime(run_time/1000.0);
          min_cost = cpu_current_cost;
          min_cost_node_id = cpu_current_hl_node_id;
          // printf("found solution: %d %d", min_cost, min_cost_node_id);
          continue;
        }
        GetFirstConflict<<<1, BLOCK_DIM>>>(data, gpu_current_hl_node_id,
                                                  gpu_first_conflict_time,
                                                  gpu_is_error);
        if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                  "first_conflict")) {
          break;
        }
        if (enable_conflict_candidate_enumeration_) {
          ResetConflictCandidatePool<<<1, 1>>>(
              gpu_conflict_candidate_pool);
          const int pair_count =
              static_cast<int>(agents.size() * (agents.size() - 1) / 2);
          constexpr int kEnumerationBlockSize = 256;
          const int time_block_count =
              (PATH_CAPACITY + 1 + kEnumerationBlockSize - 1) /
              kEnumerationBlockSize;
          EnumerateConflictCandidates<<<
              dim3(pair_count, time_block_count), kEnumerationBlockSize>>>(
              data, cpu_current_hl_node_id, gpu_conflict_candidate_pool);
          CHECK(cudaMemcpy(&cpu_conflict_candidate_pool,
                           gpu_conflict_candidate_pool,
                           sizeof(ConflictCandidatePool),
                           cudaMemcpyDeviceToHost));
          const std::uint64_t candidate_count =
              cpu_conflict_candidate_pool.total_count;
          const std::uint64_t stored_count = std::min<std::uint64_t>(
              candidate_count, kConflictCandidatePoolCapacity);
          ResetConflictProbeTaskPool<<<1, 1>>>(
              gpu_conflict_candidate_pool,
              gpu_conflict_probe_task_pool,
              enable_conflict_classification);
          constexpr int kProbeTaskBlockSize = 256;
          const int expected_probe_task_count =
              enable_conflict_classification
                  ? static_cast<int>(2 * stored_count)
                  : 0;
          if (expected_probe_task_count > 0) {
            const int probe_task_block_count =
                (expected_probe_task_count + kProbeTaskBlockSize - 1) /
                kProbeTaskBlockSize;
            MaterializeConflictProbeTasks<<<probe_task_block_count,
                                            kProbeTaskBlockSize>>>(
                data, cpu_current_hl_node_id,
                gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool);
            ValidateConflictProbeTasks<<<probe_task_block_count,
                                         kProbeTaskBlockSize>>>(
                data, cpu_current_hl_node_id,
                gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool);
            for (int task_offset = 0;
                 task_offset < expected_probe_task_count;
                 task_offset += kConflictProbeBatchCapacity) {
              const int batch_task_count = std::min(
                  kConflictProbeBatchCapacity,
                  expected_probe_task_count - task_offset);
              ExecuteConflictProbeBatch<<<batch_task_count,
                                          kProbeTaskBlockSize>>>(
                  data, gpu_conflict_probe_task_pool,
                  static_cast<unsigned int>(task_offset),
                  batch_task_count, env_.dimx(), env_.dimy(),
                  gpu_conflict_probe_reachability, 0u, true);
            }
            const int classification_block_count =
                (static_cast<int>(stored_count) +
                 kProbeTaskBlockSize - 1) /
                kProbeTaskBlockSize;
            ClassifyConflictProbeCandidates<<<
                classification_block_count, kProbeTaskBlockSize>>>(
                gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool);
            ReduceBestConflictCandidateKey<<<
                classification_block_count, kProbeTaskBlockSize>>>(
                gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool);
            FinalizeBestConflictCandidate<<<
                classification_block_count, kProbeTaskBlockSize>>>(
                gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool);
          }
          if (stored_count > 0) {
            const int candidate_block_count =
                (static_cast<int>(stored_count) +
                 kProbeTaskBlockSize - 1) /
                kProbeTaskBlockSize;
            if (enable_joint_candidate_selection_ ||
                enable_corridor_topk_selection_) {
              AnnotateCorridorConflictCandidates<<<
                  candidate_block_count, kProbeTaskBlockSize>>>(
                  data, cpu_current_hl_node_id,
                  gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations,
                  enable_conflict_classification,
                  enable_corridor_topk_selection_);
            }
            if (enable_joint_candidate_selection_) {
              ReduceBestJointConflictCandidateKey<<<
                  candidate_block_count, kProbeTaskBlockSize>>>(
                  gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations);
              FinalizeBestJointConflictCandidate<<<
                  candidate_block_count, kProbeTaskBlockSize>>>(
                  gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations);
              // Preserve the independently computed PC decision for
              // diagnostics, then let the joint policy choose the conflict
              // that is written into the CBS split state.
              ApplyBestConflictCandidate<<<1, 1>>>(
                  data, gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool, false);
              ApplyBestJointConflictCandidate<<<1, 1>>>(
                  data, gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations,
                  enable_conflict_prioritization_);
            } else if (enable_corridor_topk_selection_) {
              // The integrated mode keeps PC as its exact fallback and
              // restricts the verified pool to the best PC class. The
              // independent corridor mode skips PC probes and falls back to
              // the original deterministic GACBS conflict.
              if (enable_conflict_classification) {
                ApplyBestConflictCandidate<<<1, 1>>>(
                    data, gpu_conflict_candidate_pool,
                    gpu_conflict_probe_task_pool,
                    enable_conflict_prioritization_);
              }
              const int requested_top_k =
                  std::min(corridor_top_k_, kMaxCorridorTopK);
              for (int rank = 0; rank < requested_top_k; ++rank) {
                ReduceCorridorTopKCandidateKey<<<
                    candidate_block_count, kProbeTaskBlockSize>>>(
                    gpu_conflict_candidate_pool,
                    gpu_conflict_probe_task_pool,
                    gpu_joint_corridor_annotations, rank,
                    corridor_topk_requires_pc_classification_);
                FinalizeCorridorTopKCandidateIndex<<<
                    candidate_block_count, kProbeTaskBlockSize>>>(
                    gpu_conflict_candidate_pool,
                    gpu_conflict_probe_task_pool,
                    gpu_joint_corridor_annotations, rank,
                    corridor_topk_requires_pc_classification_);
              }
              FinalizeCorridorTopKCandidateCount<<<1, 1>>>(
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations,
                  corridor_topk_policy_ == CorridorTopKPolicy::kAdaptive);
              const int topk_materialize_block_count =
                  (requested_top_k + kProbeTaskBlockSize - 1) /
                  kProbeTaskBlockSize;
              MaterializeCorridorTopKCandidates<<<
                  topk_materialize_block_count,
                  kProbeTaskBlockSize>>>(
                  gpu_conflict_probe_task_pool,
                  gpu_joint_corridor_annotations,
                  gpu_corridor_topk_candidates);
              if (enable_conflict_classification && requested_top_k > 0) {
                const int pseudo_probe_task_count = 4 * requested_top_k;
                const int pseudo_materialize_block_count =
                    (pseudo_probe_task_count + kProbeTaskBlockSize - 1) /
                    kProbeTaskBlockSize;
                MaterializePseudoVertexTopKProbeTasks<<<
                    pseudo_materialize_block_count,
                    kProbeTaskBlockSize>>>(
                    data, cpu_current_hl_node_id,
                    gpu_corridor_topk_candidates, requested_top_k,
                    gpu_conflict_probe_task_pool);
                ExecuteConflictProbeBatch<<<
                    pseudo_probe_task_count, kProbeTaskBlockSize>>>(
                    data, gpu_conflict_probe_task_pool, 0u,
                    pseudo_probe_task_count, env_.dimx(), env_.dimy(),
                    gpu_conflict_probe_reachability,
                    static_cast<unsigned int>(pseudo_probe_task_count),
                    false);
                CertifyPseudoVertexTopKCandidates<<<
                    topk_materialize_block_count,
                    kProbeTaskBlockSize>>>(
                    gpu_corridor_topk_candidates, requested_top_k,
                    gpu_conflict_probe_task_pool);
              }
            } else if (enable_conflict_classification) {
              ApplyBestConflictCandidate<<<1, 1>>>(
                  data, gpu_conflict_candidate_pool,
                  gpu_conflict_probe_task_pool,
                  enable_conflict_prioritization_);
            }
          }
          CHECK(cudaMemcpy(&cpu_conflict_probe_task_pool,
                           gpu_conflict_probe_task_pool,
                           sizeof(ConflictProbeTaskPool),
                           cudaMemcpyDeviceToHost));
          const int selected_storage_index =
              cpu_conflict_candidate_pool.selected_storage_index ==
                      0xFFFFFFFFu
                  ? -1
                  : static_cast<int>(
                        cpu_conflict_candidate_pool.selected_storage_index);
          Statistics::GetInstance().AddGACBSConflictCandidateEnumeration(
              cpu_current_hl_node_id, cpu_first_conflict_time / 2,
              cpu_first_conflict_time % 2 == 0, candidate_count,
              stored_count, cpu_conflict_candidate_pool.vertex_count,
              cpu_conflict_candidate_pool.edge_count,
              cpu_conflict_candidate_pool.selected_candidate_present != 0,
              selected_storage_index,
              cpu_conflict_candidate_pool
                  .candidates_before_selected_priority,
              cpu_conflict_candidate_pool.candidates_at_selected_priority,
              cpu_conflict_candidate_pool.candidates_before_selected_key,
              cpu_conflict_candidate_pool
                  .candidates_after_selected_priority,
              cpu_conflict_probe_task_pool.expected_task_count,
              cpu_conflict_probe_task_pool.task_count,
              cpu_conflict_probe_task_pool.dropped_task_count,
              cpu_conflict_probe_task_pool.validation_error_count,
              cpu_conflict_probe_task_pool.executed_task_count,
              cpu_conflict_probe_task_pool.equal_cost_path_count,
              cpu_conflict_probe_task_pool.no_equal_cost_path_count,
              cpu_conflict_probe_task_pool.invalid_task_count,
              cpu_conflict_probe_task_pool.classified_candidate_count,
              cpu_conflict_probe_task_pool.cardinal_candidate_count,
              cpu_conflict_probe_task_pool.semi_cardinal_candidate_count,
              cpu_conflict_probe_task_pool.non_cardinal_candidate_count,
              cpu_conflict_probe_task_pool
                  .original_selected_classification,
              cpu_conflict_probe_task_pool
                  .best_candidate_classification,
              cpu_conflict_probe_task_pool.best_candidate_time,
              cpu_conflict_probe_task_pool.best_candidate_is_vertex != 0,
              cpu_conflict_probe_task_pool.selection_decision_valid != 0,
              cpu_conflict_probe_task_pool
                      .selection_differs_from_original != 0,
              cpu_conflict_probe_task_pool.selection_applied != 0);
          if (enable_joint_candidate_selection_) {
            Statistics::GetInstance().AddGACBSJointCandidateSelection(
                cpu_current_hl_node_id,
                cpu_conflict_probe_task_pool
                    .joint_geometric_candidate_count,
                cpu_conflict_probe_task_pool
                    .joint_geometric_cardinal_count,
                cpu_conflict_probe_task_pool
                    .joint_geometric_semi_cardinal_count,
                cpu_conflict_probe_task_pool
                    .joint_geometric_non_cardinal_count,
                cpu_conflict_probe_task_pool
                    .joint_best_candidate_classification,
                cpu_conflict_probe_task_pool
                    .joint_best_candidate_time,
                cpu_conflict_probe_task_pool
                        .joint_best_candidate_is_vertex != 0,
                cpu_conflict_probe_task_pool
                        .joint_selection_decision_valid != 0,
                cpu_conflict_probe_task_pool
                        .joint_selection_differs_from_pc != 0,
                cpu_conflict_probe_task_pool
                        .joint_selected_geometric_candidate != 0,
                cpu_conflict_probe_task_pool
                        .joint_selection_applied != 0);
          }
          if (enable_joint_candidate_selection_ &&
              cpu_conflict_probe_task_pool
                      .joint_selection_applied != 0) {
            cpu_first_conflict_time =
                2 * cpu_conflict_probe_task_pool
                        .joint_best_candidate_time +
                (cpu_conflict_probe_task_pool
                         .joint_best_candidate_is_vertex != 0
                     ? 0
                     : 1);
          } else if (
              cpu_conflict_probe_task_pool.selection_applied != 0) {
            cpu_first_conflict_time =
                2 * cpu_conflict_probe_task_pool.best_candidate_time +
                (cpu_conflict_probe_task_pool
                         .best_candidate_is_vertex != 0
                     ? 0
                     : 1);
          }
        }
        bool corridor_conflict_accepted = false;
        if (enable_corridor_reasoning_) {
          if (enable_corridor_topk_selection_) {
            const int topk_candidate_count = static_cast<int>(
                cpu_conflict_probe_task_pool
                    .corridor_topk_candidate_count);
            if (topk_candidate_count > 0) {
              ProbeCorridorTravelTimes<<<
                  2 * topk_candidate_count, BLOCK_DIM>>>(
                  data, cpu_current_hl_node_id,
                  gpu_corridor_topk_candidates,
                  topk_candidate_count, false,
                  env_.dimx(), env_.dimy(),
                  corridor_probe_cell_count,
                  gpu_corridor_topk_probe_reachability, nullptr,
                  gpu_corridor_topk_earliest_arrival);
              ProbeCorridorTravelTimes<<<
                  2 * topk_candidate_count, BLOCK_DIM>>>(
                  data, cpu_current_hl_node_id,
                  gpu_corridor_topk_candidates,
                  topk_candidate_count, true,
                  env_.dimx(), env_.dimy(),
                  corridor_probe_cell_count,
                  gpu_corridor_topk_probe_reachability,
                  gpu_corridor_topk_earliest_arrival,
                  gpu_corridor_topk_bypass_arrival);
              constexpr int kTopKFinalizeBlockSize = 32;
              const int finalize_block_count =
                  (topk_candidate_count +
                   kTopKFinalizeBlockSize - 1) /
                  kTopKFinalizeBlockSize;
              FinalizeCorridorConflict<<<
                  finalize_block_count,
                  kTopKFinalizeBlockSize>>>(
                  data, gpu_corridor_topk_candidates,
                  topk_candidate_count,
                  gpu_corridor_topk_earliest_arrival,
                  gpu_corridor_topk_bypass_arrival, false,
                  gpu_conflict_probe_task_pool);
            }
            SelectValidatedCorridorTopKCandidate<<<1, 1>>>(
                data, gpu_conflict_candidate_pool,
                gpu_conflict_probe_task_pool,
                gpu_corridor_topk_candidates,
                gpu_corridor_candidate,
                enable_corridor_pruning_,
                corridor_topk_requires_pc_classification_);
          } else if (enable_joint_candidate_selection_) {
            PrepareJointCorridorConflict<<<1, 1>>>(
                data, cpu_current_hl_node_id,
                gpu_conflict_probe_task_pool,
                gpu_joint_corridor_annotations,
                gpu_corridor_candidate);
          } else {
            DetectCorridorConflict<<<1, 1>>>(
                data, cpu_current_hl_node_id, gpu_corridor_candidate);
          }
          if (!enable_corridor_topk_selection_) {
            ProbeCorridorTravelTimes<<<2, BLOCK_DIM>>>(
                data, cpu_current_hl_node_id,
                gpu_corridor_candidate, 1, false,
                env_.dimx(), env_.dimy(),
                corridor_probe_cell_count,
                gpu_corridor_probe_reachability, nullptr,
                gpu_corridor_earliest_arrival);
            ProbeCorridorTravelTimes<<<2, BLOCK_DIM>>>(
                data, cpu_current_hl_node_id,
                gpu_corridor_candidate, 1, true,
                env_.dimx(), env_.dimy(),
                corridor_probe_cell_count,
                gpu_corridor_probe_reachability,
                gpu_corridor_earliest_arrival,
                gpu_corridor_bypass_arrival);
            FinalizeCorridorConflict<<<1, 1>>>(
                data, gpu_corridor_candidate, 1,
                gpu_corridor_earliest_arrival,
                gpu_corridor_bypass_arrival,
                enable_corridor_pruning_, nullptr);
          }
          CHECK(cudaMemcpy(&cpu_corridor_candidate, gpu_corridor_candidate,
                           sizeof(CorridorConflictCandidate),
                           cudaMemcpyDeviceToHost));
          if (enable_corridor_topk_selection_) {
            CHECK(cudaMemcpy(
                &cpu_conflict_probe_task_pool,
                gpu_conflict_probe_task_pool,
                sizeof(ConflictProbeTaskPool),
                cudaMemcpyDeviceToHost));
          }
          corridor_conflict_accepted = cpu_corridor_candidate.valid != 0;
          if (enable_corridor_topk_selection_) {
            Statistics::GetInstance().AddCorridorReasoningBatch(
                cpu_conflict_probe_task_pool
                    .corridor_topk_ranked_count,
                cpu_conflict_probe_task_pool
                    .corridor_topk_ranked_count,
                cpu_conflict_probe_task_pool
                    .corridor_topk_safe_count,
                cpu_conflict_probe_task_pool
                    .corridor_topk_accepted_count);
            Statistics::GetInstance()
                .AddGACBSCorridorTopKValidation(
                    cpu_conflict_probe_task_pool
                        .corridor_topk_ranked_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_candidate_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_adaptive_skipped_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_budget_skipped_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_marginal_skipped_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_validated_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_safe_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_accepted_count,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_selected_rank,
                    cpu_conflict_probe_task_pool
                        .corridor_topk_selected_subtype,
                    cpu_conflict_probe_task_pool
                            .corridor_topk_selection_differs_from_pc != 0,
                    cpu_conflict_probe_task_pool
                            .corridor_topk_standard_fallback != 0);
            if (cpu_conflict_probe_task_pool
                    .corridor_topk_selection_applied != 0) {
              cpu_first_conflict_time =
                  2 * cpu_conflict_probe_task_pool
                          .corridor_topk_selected_time +
                  (cpu_conflict_probe_task_pool
                           .corridor_topk_selected_is_vertex != 0
                       ? 0
                       : 1);
            }
          } else {
            Statistics::GetInstance().AddCorridorReasoningAttempt(
                cpu_corridor_candidate.geometric_candidate != 0,
                cpu_corridor_candidate.safe_interval_candidate != 0,
                corridor_conflict_accepted);
          }
          if (corridor_conflict_accepted && collect_diagnostics_) {
            GACBSCorridorReasoningSample sample;
            sample.parent_node_id = cpu_current_hl_node_id;
            sample.corridor_id = cpu_corridor_candidate.corridor_id;
            sample.corridor_length =
                cpu_corridor_candidate.corridor_length;
            for (int agent_index = 0; agent_index < 2; ++agent_index) {
              sample.agent[agent_index] =
                  cpu_corridor_candidate.agent[agent_index];
              sample.entry_time[agent_index] =
                  cpu_corridor_candidate.traversal[agent_index].entry_time;
              sample.exit_time[agent_index] =
                  cpu_corridor_candidate.traversal[agent_index].exit_time;
              sample.earliest_arrival[agent_index] =
                  cpu_corridor_candidate.earliest_arrival[agent_index];
              sample.bypass_arrival[agent_index] =
                  cpu_corridor_candidate.bypass_arrival[agent_index] ==
                          INT_MAX
                      ? -1
                      : cpu_corridor_candidate
                            .bypass_arrival[agent_index];
              sample.range_end[agent_index] =
                  cpu_corridor_candidate.range_end[agent_index];
            }
            Statistics::GetInstance().AddGACBSCorridorReasoningSample(
                sample);
          }
        }
        if (enable_joint_candidate_selection_) {
          Statistics::GetInstance().AddGACBSJointCorridorValidation(
              cpu_current_hl_node_id,
              cpu_conflict_probe_task_pool
                      .joint_selected_geometric_candidate != 0,
              cpu_corridor_candidate.safe_interval_candidate != 0,
              corridor_conflict_accepted);
        }
        cudaEventRecord(end, 0);
        cudaEventSynchronize(end);
        float run_time;
        cudaEventElapsedTime(&run_time, start, end);
        Statistics::GetInstance().AddConflictTime(run_time/1000.0);
        const bool corridor_conflict_applied =
            corridor_conflict_accepted && enable_corridor_pruning_;
        const bool split_is_vertex =
            !corridor_conflict_applied &&
            cpu_first_conflict_time % 2 == 0;
        Statistics::GetInstance().AddHighLevelSplit(
            split_is_vertex, cpu_first_conflict_time / 2,
            corridor_conflict_applied);
        if (collect_diagnostics_) {
          split_impact_collector.RegisterSplit(
              cpu_current_hl_node_id, cpu_current_cost,
              split_is_vertex, corridor_conflict_applied,
              cpu_first_conflict_time / 2);
        }

        BuildNewHLNode<<<2, BLOCK_DIM>>>(data, cpu_current_hl_node_id,
                                         gpu_current_hl_node_id, gpu_is_error,
                                         gpu_corridor_candidate);
        if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                  "high_level_child")) {
          break;
        }
        Statistics::GetInstance().AddHighLevelChildrenCreated(2);
      } else {
        Statistics::GetInstance().AddHighLevelBufferNodeSelected();
        if (cpu_current_cost >= min_cost) {
          Statistics::GetInstance().AddHighLevelBufferCostBoundSkip();
          continue;
        }
      }
      AssignNodeToTask<<<1, 1>>>(data, gpu_idle_block_id,
                                 gpu_current_hl_node_id);
      Statistics::GetInstance().AddLowLevelReplanTaskAssigned();
    }
    if (timed_out || out_of_memory) break;
    if (!cpu_is_have_work_task) break;
    cudaEventRecord(start, 0);
    // Calculation Stage
    Work<<<GRID_DIM, BLOCK_DIM>>>(false, data, gpu_is_error);
    cudaEventRecord(end, 0);
    cudaEventSynchronize(end);
    float run_time;
    cudaEventElapsedTime(&run_time, start, end);
    Statistics::GetInstance().AddLowLevelSearchTime(run_time/1000.0);
    Statistics::GetInstance().AddLowLevelSearchBatch();
    if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                              "low_level_replan")) {
      break;
    }
    if (time_limit_reached()) {
      timed_out = true;
      break;
    }
    // Filling Stage
    while (true) {
      if (time_limit_reached()) {
        timed_out = true;
        break;
      }
      CHECK(cudaMemset(gpu_finish_task_id, 255, sizeof(int)));
      GetFinishedTask<<<1, BLOCK_DIM>>>(data, gpu_finish_task_id);
      CHECK(cudaMemcpy(&cpu_finish_task_id, gpu_finish_task_id,
                         sizeof(int), cudaMemcpyDeviceToHost));
      if (cpu_finish_task_id < 0) break;
      PushHLHeap<<<1, 1>>>(data, gpu_finish_task_id, gpu_is_error,
                           gpu_low_level_node_num, gpu_split_child_result);
      CHECK(cudaMemcpy(&cpu_low_level_node_num, gpu_low_level_node_num,
                         sizeof(int), cudaMemcpyDeviceToHost));
      const bool cpu_low_level_task_has_path = cpu_low_level_node_num >= 0;
      const int cpu_low_level_node_pool_entries =
          cpu_low_level_task_has_path ? cpu_low_level_node_num :
          -cpu_low_level_node_num - 1;
      Statistics::GetInstance().AddLowLevelReplanTaskCompleted(
          cpu_low_level_task_has_path, cpu_low_level_node_pool_entries);
      if (collect_diagnostics_) {
        HLSplitChildReplanResult cpu_split_child_result;
        CHECK(cudaMemcpy(&cpu_split_child_result, gpu_split_child_result,
                         sizeof(HLSplitChildReplanResult),
                         cudaMemcpyDeviceToHost));
        split_impact_collector.RecordChild(cpu_split_child_result);
      }
      if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                "high_level_heap")) {
        break;
      }
    }
    if (out_of_memory) break;
  }
  Statistics::GetInstance().SetGACBSTimedOut(timed_out);
  if (collect_diagnostics_) {
    Statistics::GetInstance().SetHighLevelConflictImpactAudit(
        split_impact_collector.Finalize());
    Statistics::GetInstance().SetHighLevelConflictImpactSamples(
        split_impact_collector.samples());
  }
  if (!timed_out && !out_of_memory && min_cost_node_id != -1) {
    BuildSolution(agents, min_cost_node_id, data, solution);
    
    #ifdef CONSTRAINT_CHECK 
    {
      printf("\n\n\nfinal check\n");
      NEW_BASE_TYPE(int, cpu_min_cost_node_id, gpu_min_cost_node_id);
      CHECK(cudaMemcpy(gpu_min_cost_node_id, &min_cost_node_id,
                          sizeof(int), cudaMemcpyHostToDevice));
      GetFirstConflictTime<<<GRID_DIM, BLOCK_DIM>>>(
              data, gpu_min_cost_node_id, gpu_first_conflict_time);
      CHECK(cudaMemcpy(&cpu_first_conflict_time, gpu_first_conflict_time,
                          sizeof(int), cudaMemcpyDeviceToHost));
      cudaFree(gpu_min_cost_node_id);
      printf("First conflict time: %d\n", cpu_first_conflict_time);
    }
    #endif 
  }

  CHECK(cudaFree(gpu_current_hl_node_id));
  CHECK(cudaFree(gpu_idle_block_id));
  CHECK(cudaFree(gpu_is_error));
  CHECK(cudaFree(gpu_status));
  CHECK(cudaFree(gpu_current_cost));
  CHECK(cudaFree(gpu_is_have_work_task));
  CHECK(cudaFree(gpu_first_conflict_time));
  CHECK(cudaFree(gpu_finish_task_id));
  CHECK(cudaFree(gpu_low_level_node_num));
  if (gpu_split_child_result != nullptr) {
    CHECK(cudaFree(gpu_split_child_result));
  }
  if (gpu_corridor_candidate != nullptr) {
    CHECK(cudaFree(gpu_corridor_candidate));
    CHECK(cudaFree(gpu_corridor_probe_reachability));
    CHECK(cudaFree(gpu_corridor_earliest_arrival));
    CHECK(cudaFree(gpu_corridor_bypass_arrival));
  }
  if (gpu_conflict_candidate_pool != nullptr) {
    if (gpu_joint_corridor_annotations != nullptr) {
      CHECK(cudaFree(gpu_joint_corridor_annotations));
    }
    if (gpu_corridor_topk_candidates != nullptr) {
      CHECK(cudaFree(gpu_corridor_topk_bypass_arrival));
      CHECK(cudaFree(gpu_corridor_topk_earliest_arrival));
      CHECK(cudaFree(gpu_corridor_topk_probe_reachability));
      CHECK(cudaFree(gpu_corridor_topk_candidates));
    }
    if (gpu_conflict_probe_reachability != nullptr) {
      CHECK(cudaFree(gpu_conflict_probe_reachability));
    }
    if (gpu_conflict_probe_classifications != nullptr) {
      CHECK(cudaFree(gpu_conflict_probe_classifications));
    }
    CHECK(cudaFree(gpu_conflict_probe_task_pool));
    if (gpu_conflict_probe_tasks != nullptr) {
      CHECK(cudaFree(gpu_conflict_probe_tasks));
    }
    CHECK(cudaFree(gpu_conflict_candidate_pool));
    CHECK(cudaFree(gpu_conflict_candidates));
  }
  cudaEventDestroy(start);  // 销毁开始事件
  cudaEventDestroy(end); 
  // printf("886 successfully\n");
  return !timed_out && !out_of_memory && min_cost_node_id != -1;
}
};
