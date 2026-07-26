#pragma once

#include <map>
#include <vector>

#include "env/environment.hpp"
#include "base/agent.hpp"
#include "alg/base_algorithm.hpp"
#include <algorithm>
#include "alg/gpu_cbs/gpu_cbs_data.cuh"
namespace gpu_cbs {
// Corresponding to the GACBS
class GPUCBS : public BaseAlgorithm {
 public:
  explicit GPUCBS(const Environment& environment,
                  bool collect_diagnostics = false)
      : env_(environment), collect_diagnostics_(collect_diagnostics) {};

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution);
 private:
  bool CoreSearch(const std::vector<Agent>& agents,
    std::vector<std::vector<Location>>* solution,
    GPUCBSData *data);
  void BuildInitialNode(const std::vector<Agent>& agents,
    GPUCBSData *data);
  void BuildSolution(const std::vector<Agent> &agents,
      const int &min_cost_node_id, GPUCBSData *data,
      std::vector<std::vector<Location>> *solution);
 private:
  const Environment &env_;
  const bool collect_diagnostics_;

};
};
