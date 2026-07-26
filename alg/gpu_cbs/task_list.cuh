#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
enum class TaskState{
  kIdle,
  kNotInit, // SCHEDULED in the paper
  kWorking,
  kFinished,
};

enum class TaskMode {
  kReplan,
  kSameCostProbe,
};

enum class InlineConflictConstraintType {
  kNone,
  kVertex,
  kEdge,
};

// A single transient constraint used only by a future same-cost probe. It is
// kept inside the task rather than appended to any formal CBS constraint pool.
struct InlineConflictConstraint {
  InlineConflictConstraintType type;
  int time;
  int x1;
  int y1;
  int x2;
  int y2;

  __host__ __device__ bool IsVertexRestricted(int query_time, int x,
                                               int y) const {
    return type == InlineConflictConstraintType::kVertex &&
           time == query_time && x1 == x && y1 == y;
  }

  __host__ __device__ bool IsEdgeRestricted(int query_time, int from_x,
                                             int from_y, int to_x,
                                             int to_y) const {
    return type == InlineConflictConstraintType::kEdge &&
           time == query_time && x1 == from_x && y1 == from_y &&
           x2 == to_x && y2 == to_y;
  }

  // An agent that has already reached its goal must still be rejected when a
  // later inline vertex constraint prohibits waiting at that goal.
  __host__ __device__ bool IsStopRestricted(int query_time, int x,
                                             int y) const {
    return type == InlineConflictConstraintType::kVertex &&
           time >= query_time && x1 == x && y1 == y;
  }
};

struct Task {
  __host__ __device__ Task()
      : Task(-1, -1, Range(-1, -1), Range(-1, -1), Range(-1, -1),
             TaskState::kIdle) {}
  __host__ __device__ Task(int hl_node_id, int agent_id, const Range &vc_range,
                           const Range &ec_range, const Range &cc_range,
                           TaskState state)
      : hl_node_id(hl_node_id),
        agent_id(agent_id),
        vc_range(vc_range),
        ec_range(ec_range),
        cc_range(cc_range),
        state(state),
        mode(TaskMode::kReplan),
        inline_constraint{InlineConflictConstraintType::kNone, -1, -1, -1,
                          -1, -1},
        max_allowed_cost(-1),
        probe_task_id(-1),
        probe_has_equal_cost_path(-1) {}

  __host__ __device__ void ConfigureForReplan() {
    mode = TaskMode::kReplan;
    inline_constraint = {InlineConflictConstraintType::kNone, -1, -1, -1,
                         -1, -1};
    max_allowed_cost = -1;
    probe_task_id = -1;
    probe_has_equal_cost_path = -1;
  }

  int hl_node_id;
  int agent_id;
  Range vc_range;
  Range ec_range;
  Range cc_range;
  TaskState state; 
  TaskMode mode;
  InlineConflictConstraint inline_constraint;
  int max_allowed_cost;
  int probe_task_id;
  // -1 pending, 0 no path at or below the bound, 1 same-cost path exists.
  int probe_has_equal_cost_path;
  int goal_node_ids[1024];
  int goal_node_num;
  int goal_node_cost;
};
using TaskList = List<Task>;
};
