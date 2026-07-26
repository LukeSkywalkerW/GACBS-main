#pragma once
#include "alg/gpu_cbs/range.cuh"
namespace gpu_cbs {

struct HLNode {
  HLNode() = default;
  __device__ HLNode(int cost, const Range &agent_constraint_range,
                    const Range &agent_path_range,
                    const int &replan_agent_id, int parent_node_id,
                    int parent_cost, int split_child_index,
                    bool split_is_vertex_conflict,
                    bool split_is_corridor_conflict,
                    int split_conflict_time)
      : cost(cost),
        agent_constraint_range(agent_constraint_range),
        agent_path_range(agent_path_range),
        replan_agent_id(replan_agent_id),
        parent_node_id(parent_node_id),
        parent_cost(parent_cost),
        split_child_index(split_child_index),
        split_is_vertex_conflict(split_is_vertex_conflict),
        split_is_corridor_conflict(split_is_corridor_conflict),
        split_conflict_time(split_conflict_time) {}
  int cost;  
  int max_time;
  Range agent_constraint_range;
  Range agent_path_range; 
  int replan_agent_id;
  // Immutable split provenance. It is diagnostic metadata only and is not
  // consulted by the high-level search or heap ordering.
  int parent_node_id;
  int parent_cost;
  int split_child_index;
  bool split_is_vertex_conflict;
  bool split_is_corridor_conflict;
  int split_conflict_time;
};
};
