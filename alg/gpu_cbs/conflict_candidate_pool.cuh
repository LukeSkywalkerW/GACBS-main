#pragma once

#include <cuda_runtime.h>

namespace gpu_cbs {

enum class ConflictCandidateType : int {
  kVertex = 0,
  kEdge = 1,
};

// A compact, device-resident representation of one standard CBS conflict.
// Edge coordinates follow agent1's direction of travel.
struct ConflictCandidate {
  int agent1;
  int agent2;
  int time;
  int x1;
  int y1;
  int x2;
  int y2;
  ConflictCandidateType type;
};

// The buffer is reset and reused for every expanded high-level node. Counters
// continue past capacity so diagnostics can report overflow without affecting
// the original CBS conflict selection.
struct ConflictCandidatePool {
  ConflictCandidate* candidates;
  int capacity;
  unsigned int total_count;
  unsigned int vertex_count;
  unsigned int edge_count;
  int selected_candidate_present;
  unsigned int selected_storage_index;
  unsigned int candidates_before_selected_priority;
  unsigned int candidates_at_selected_priority;
  unsigned int candidates_before_selected_key;
  unsigned int candidates_after_selected_priority;

  __device__ void Reset() {
    total_count = 0;
    vertex_count = 0;
    edge_count = 0;
    selected_candidate_present = 0;
    selected_storage_index = 0xFFFFFFFFu;
    candidates_before_selected_priority = 0;
    candidates_at_selected_priority = 0;
    candidates_before_selected_key = 0;
    candidates_after_selected_priority = 0;
  }

  __device__ unsigned int Add(const ConflictCandidate& candidate) {
    const unsigned int index = atomicAdd(&total_count, 1u);
    if (candidate.type == ConflictCandidateType::kVertex) {
      atomicAdd(&vertex_count, 1u);
    } else {
      atomicAdd(&edge_count, 1u);
    }
    if (index < static_cast<unsigned int>(capacity)) {
      candidates[index] = candidate;
    }
    return index;
  }
};

}  // namespace gpu_cbs
