#pragma once

#include <cstddef>
#include <memory>

#include "alg/base_algorithm.hpp"

class Environment;

namespace libm_baselines {

struct Options {
  float suboptimality = 1.5f;
  size_t max_task_assignments = 1000000000u;
};

std::shared_ptr<BaseAlgorithm> CreateLibCBS(const Environment& env,
                                            const Options& options);
std::shared_ptr<BaseAlgorithm> CreateLibECBS(const Environment& env,
                                             const Options& options);
std::shared_ptr<BaseAlgorithm> CreateLibCBSTA(const Environment& env,
                                              const Options& options);
std::shared_ptr<BaseAlgorithm> CreateLibECBSTA(const Environment& env,
                                               const Options& options);
std::shared_ptr<BaseAlgorithm> CreatePrioritizedSIPP(const Environment& env,
                                                    const Options& options);

}  // namespace libm_baselines

