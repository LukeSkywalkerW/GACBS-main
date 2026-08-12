#pragma once

#include <memory>

#include "base/agent.hpp"
#include "base/location.hpp"
#include "alg/base_algorithm.hpp"
#include "env/environment.hpp"

namespace paper_cpucbs {

// Sequential CBS baseline reconstructed from Algorithm 1 of the GACBS paper.
// The implementation deliberately uses only the public data definitions from
// the original GACBS repository and contains no GPU task scheduling.
std::shared_ptr<BaseAlgorithm> CreatePaperCPUCBS(const Environment& env);

}  // namespace paper_cpucbs
