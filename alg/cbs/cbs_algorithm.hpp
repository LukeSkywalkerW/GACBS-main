#pragma once

#include <memory>

#include "alg/base_algorithm.hpp"

class Environment;

namespace cpu_cbs {

std::shared_ptr<BaseAlgorithm> CreateCPUCBS(const Environment& env);

}  // namespace cpu_cbs
