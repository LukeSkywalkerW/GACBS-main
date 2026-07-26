#pragma once

#include "alg/gpu_cbs/gpu_cbs_data.cuh"

namespace gpu_cbs {

struct HLStateFingerprint {
  unsigned long long primary;
  unsigned long long secondary;
  int constraint_atom_count;
};

struct HLStatePair {
  int lhs_node_id;
  int rhs_node_id;
};

__device__ inline unsigned long long MixHLStateHash(
    unsigned long long hash, unsigned long long value,
    unsigned long long multiplier) {
  hash ^= value + 0x9e3779b97f4a7c15ULL + (hash << 6) + (hash >> 2);
  return hash * multiplier;
}

__device__ inline void AddHLStateHashValue(unsigned long long *primary,
                                            unsigned long long *secondary,
                                            int value) {
  const unsigned long long normalized =
      static_cast<unsigned long long>(static_cast<unsigned int>(value));
  *primary = MixHLStateHash(*primary, normalized, 1099511628211ULL);
  *secondary = MixHLStateHash(*secondary, normalized ^ 0xa5a5a5a5ULL,
                              14029467366897019727ULL);
}

__device__ inline HLStateFingerprint GetHLStateFingerprint(
    GPUCBSData *data, int node_id) {
  const HLNode &node = data->hl_node_pool->GetData(node_id);
  const int agent_count = node.agent_constraint_range.Length();
  const int *vertex_constraints = data->vertex_constraints_pool->data();
  const int *edge_constraints = data->edge_constraints_pool->data();
  const int *corridor_constraints = data->corridor_constraints_pool->data();

  unsigned long long primary = 1469598103934665603ULL;
  unsigned long long secondary = 7809847782465536322ULL;
  int constraint_atom_count = 0;

  AddHLStateHashValue(&primary, &secondary, agent_count);
  for (int agent_id = 0; agent_id < agent_count; ++agent_id) {
    const ConstraintRange ranges = data->agent_constraint_range_pool->GetData(
        node.agent_constraint_range.l + agent_id);
    const int vertex_count = ranges.vc.Length();
    const int edge_count = ranges.ec.Length();
    const int corridor_count = ranges.cc.Length();

    AddHLStateHashValue(&primary, &secondary, agent_id);
    AddHLStateHashValue(&primary, &secondary, vertex_count);
    for (int i = 0; i < vertex_count; ++i) {
      const int base = (ranges.vc.l + i) * 3;
      AddHLStateHashValue(&primary, &secondary, vertex_constraints[base]);
      AddHLStateHashValue(&primary, &secondary, vertex_constraints[base + 1]);
      AddHLStateHashValue(&primary, &secondary, vertex_constraints[base + 2]);
    }

    AddHLStateHashValue(&primary, &secondary, edge_count);
    for (int i = 0; i < edge_count; ++i) {
      const int base = (ranges.ec.l + i) * 5;
      AddHLStateHashValue(&primary, &secondary, edge_constraints[base]);
      AddHLStateHashValue(&primary, &secondary, edge_constraints[base + 1]);
      AddHLStateHashValue(&primary, &secondary, edge_constraints[base + 2]);
      AddHLStateHashValue(&primary, &secondary, edge_constraints[base + 3]);
      AddHLStateHashValue(&primary, &secondary, edge_constraints[base + 4]);
    }

    AddHLStateHashValue(&primary, &secondary, corridor_count);
    for (int i = 0; i < corridor_count; ++i) {
      const int base = (ranges.cc.l + i) * 5;
      AddHLStateHashValue(&primary, &secondary, corridor_constraints[base]);
      AddHLStateHashValue(&primary, &secondary,
                          corridor_constraints[base + 1]);
      AddHLStateHashValue(&primary, &secondary,
                          corridor_constraints[base + 2]);
      AddHLStateHashValue(&primary, &secondary,
                          corridor_constraints[base + 3]);
      AddHLStateHashValue(&primary, &secondary,
                          corridor_constraints[base + 4]);
    }
    constraint_atom_count += vertex_count + edge_count + corridor_count;
  }

  return HLStateFingerprint{primary, secondary, constraint_atom_count};
}

__device__ inline bool SameHLConstraintState(GPUCBSData *data,
                                               int lhs_node_id,
                                               int rhs_node_id) {
  const HLNode &lhs = data->hl_node_pool->GetData(lhs_node_id);
  const HLNode &rhs = data->hl_node_pool->GetData(rhs_node_id);
  const int agent_count = lhs.agent_constraint_range.Length();
  if (agent_count != rhs.agent_constraint_range.Length()) return false;

  const int *vertex_constraints = data->vertex_constraints_pool->data();
  const int *edge_constraints = data->edge_constraints_pool->data();
  const int *corridor_constraints = data->corridor_constraints_pool->data();
  for (int agent_id = 0; agent_id < agent_count; ++agent_id) {
    const ConstraintRange lhs_ranges =
        data->agent_constraint_range_pool->GetData(
            lhs.agent_constraint_range.l + agent_id);
    const ConstraintRange rhs_ranges =
        data->agent_constraint_range_pool->GetData(
            rhs.agent_constraint_range.l + agent_id);
    const int lhs_vertex_count = lhs_ranges.vc.Length();
    const int rhs_vertex_count = rhs_ranges.vc.Length();
    const int lhs_edge_count = lhs_ranges.ec.Length();
    const int rhs_edge_count = rhs_ranges.ec.Length();
    const int lhs_corridor_count = lhs_ranges.cc.Length();
    const int rhs_corridor_count = rhs_ranges.cc.Length();
    if (lhs_vertex_count != rhs_vertex_count ||
        lhs_edge_count != rhs_edge_count ||
        lhs_corridor_count != rhs_corridor_count) {
      return false;
    }

    for (int i = 0; i < lhs_vertex_count; ++i) {
      const int lhs_base = (lhs_ranges.vc.l + i) * 3;
      const int rhs_base = (rhs_ranges.vc.l + i) * 3;
      for (int field = 0; field < 3; ++field) {
        if (vertex_constraints[lhs_base + field] !=
            vertex_constraints[rhs_base + field]) {
          return false;
        }
      }
    }
    for (int i = 0; i < lhs_edge_count; ++i) {
      const int lhs_base = (lhs_ranges.ec.l + i) * 5;
      const int rhs_base = (rhs_ranges.ec.l + i) * 5;
      for (int field = 0; field < 5; ++field) {
        if (edge_constraints[lhs_base + field] !=
            edge_constraints[rhs_base + field]) {
          return false;
        }
      }
    }
    for (int i = 0; i < lhs_corridor_count; ++i) {
      const int lhs_base = (lhs_ranges.cc.l + i) * 5;
      const int rhs_base = (rhs_ranges.cc.l + i) * 5;
      for (int field = 0; field < 5; ++field) {
        if (corridor_constraints[lhs_base + field] !=
            corridor_constraints[rhs_base + field]) {
          return false;
        }
      }
    }
  }
  return true;
}

__global__ void ComputeHLStateFingerprints(GPUCBSData *data,
                                            HLStateFingerprint *fingerprints,
                                            int node_count) {
  const int node_id = blockIdx.x * blockDim.x + threadIdx.x;
  if (node_id >= node_count) return;
  fingerprints[node_id] = GetHLStateFingerprint(data, node_id);
}

__global__ void CompareHLConstraintStatePairs(GPUCBSData *data,
                                               const HLStatePair *pairs,
                                               int pair_count,
                                               unsigned char *same_state) {
  const int pair_id = blockIdx.x * blockDim.x + threadIdx.x;
  if (pair_id >= pair_count) return;
  const HLStatePair pair = pairs[pair_id];
  same_state[pair_id] = SameHLConstraintState(
      data, pair.lhs_node_id, pair.rhs_node_id) ? 1 : 0;
}

}  // namespace gpu_cbs
