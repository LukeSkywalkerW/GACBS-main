#pragma once
#include "alg/gpu_cbs/range.cuh"

namespace gpu_cbs {
struct ConstraintRange {
  ConstraintRange() = default;
  __device__ ConstraintRange(const Range &vc, const Range &ec): vc(vc), ec(ec) {}
  Range vc;
  Range ec;
};
using AgentConstraintRangePool = List<ConstraintRange>;
};