#pragma once

#include <memory>
#include <string>

#include "alg/base_algorithm.hpp"
#include "env/environment.hpp"

namespace cbsh2_adapter {

enum class Preset {
  kRtc,
  kRtcSipp,
  kBasicCbs,
};

struct RuntimeOptions {
  std::string heuristics;
  std::string rectangle_reasoning;
  std::string corridor_reasoning;
  int use_sipp = -1;
  int prioritize_conflicts = -1;
  int bypass = -1;
  int disjoint_splitting = -1;
  int mutex_reasoning = -1;
  int target_reasoning = -1;
  double time_limit = -1.0;
  int node_limit = -1;
  int screen = -1;
  int restarts = -1;
};

std::shared_ptr<BaseAlgorithm> CreateCBSH2(const Environment& env,
                                           Preset preset,
                                           const RuntimeOptions& runtime);

}  // namespace cbsh2_adapter
