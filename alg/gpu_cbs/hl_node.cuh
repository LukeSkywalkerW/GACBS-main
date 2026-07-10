#pragma once
#include "alg/gpu_cbs/range.cuh"
namespace gpu_cbs {

struct HLNode {
  HLNode() = default;
  __device__ HLNode(int cost, const Range &agent_constraint_range, const Range &agent_path_range, const int &replan_agent_id):
  cost(cost), agent_constraint_range(agent_constraint_range), agent_path_range(agent_path_range), replan_agent_id(replan_agent_id) {}
  int cost;  
  int max_time;
  Range agent_constraint_range;
  Range agent_path_range; 
  int replan_agent_id;
};
};

