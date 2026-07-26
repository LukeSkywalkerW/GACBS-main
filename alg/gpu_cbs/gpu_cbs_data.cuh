#pragma once
#include "alg/gpu_cbs/list.cuh"
#include "alg/gpu_cbs/vertex_occupancy.cuh"
#include "alg/gpu_cbs/edge_occupancy.cuh"
#include "alg/gpu_cbs/hl_heap.cuh"
#include "alg/gpu_cbs/hl_node_pool.cuh"
#include "alg/gpu_cbs/task_list.cuh"
#include "alg/gpu_cbs/agent_list.cuh"
#include "alg/gpu_cbs/tmp_path_list.cuh"
#include "alg/gpu_cbs/ll_hash_set.cuh"
#include "alg/gpu_cbs/ll_node_pool.cuh"
#include "alg/gpu_cbs/ll_heap_set.cuh"
#include "env/gpu_env.cuh"
#include "alg/gpu_cbs/agent_path_pool.cuh"
#include "alg/gpu_cbs/path_pool.cuh"
#include "alg/gpu_cbs/agent_constraint_range_pool.cuh"
#include "alg/gpu_cbs/vertex_constraints_pool.cuh"
#include "alg/gpu_cbs/edge_constraints_pool.cuh"
#include "alg/gpu_cbs/corridor_constraints_pool.cuh"
#include "alg/gpu_cbs/corridor_topology.cuh"
#include "alg/gpu_cbs/ll_expand_list.cuh"
#include "curand_kernel.h"

namespace gpu_cbs { 
enum class ConflictState {
  kNoConflict,
  kVertexConflict,
  kEdgeConflict,
  kCorridorConflict,
};
struct GPUCBSData {
  
  HLHeap *hl_heap;
  HLNodePool *hl_node_pool;

  VertexOccupancy *vertex_occupancy;
  EdgeOccupancy *edge_occupancy;

  TaskList *task_list;
  GPUEnv *env;
  CorridorTopology *corridor_topology;
  AgentList *agent_list;

  AgentPathPool *agent_path_pool;
  PathPool *path_pool;
  TmpPathList *tmp_path_list;

  AgentConstraintRangePool *agent_constraint_range_pool;
  VertexConstraintsPool *vertex_constraints_pool;
  EdgeConstraintsPool *edge_constraints_pool;
  CorridorConstraintsPool *corridor_constraints_pool;
  
  LLHeapSet *ll_heap_set;
  LLNodePool *ll_node_pool;
  LLNodePool *ll_tmp_node_pool;
  LLHashSet *ll_hash_set;
  LLExpandList *ll_expand_list;

  curandState *curand_states;

  int idle_task_id;
  int buffer_node_id;

  bool have_at_least_one_work_finish;

  ConflictState conflict_state;
  // [a0, a1, t, x, y]
  // [a0, a1, t, x1, y1, x2, y2]
  int conflict[7];
};
};
