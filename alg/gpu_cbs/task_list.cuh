#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
enum class TaskState{
  kIdle,
  kNotInit, // SCHEDULED in the paper
  kWorking,
  kFinished,
};
struct Task {
  Task() = default;
  Task(int hl_node_id, int agent_id, const Range &vc_range,
       const Range &ec_range, const Range &cc_range, TaskState state)
      : hl_node_id(hl_node_id),
        agent_id(agent_id),
        vc_range(vc_range),
        ec_range(ec_range),
        cc_range(cc_range),
        state(state) {}
  int hl_node_id;
  int agent_id;
  Range vc_range;
  Range ec_range;
  Range cc_range;
  TaskState state; 
  int goal_node_ids[1024];
  int goal_node_num;
  int goal_node_cost;
};
using TaskList = List<Task>;
};
