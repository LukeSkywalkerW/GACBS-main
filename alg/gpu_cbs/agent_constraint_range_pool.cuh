#pragma once
#include "alg/gpu_cbs/range.cuh"

namespace gpu_cbs {
struct ConstraintRange {
  ConstraintRange() = default;
  __device__ ConstraintRange(const Range &vc, const Range &ec,
                             const Range &cc)
      : vc(vc), ec(ec), cc(cc) {}
  Range vc;
  Range ec;
  Range cc;
};
using AgentConstraintRangePool = List<ConstraintRange>;
};
