#pragma once

#include <map>
#include <vector>

#include "env/environment.hpp"
#include "base/agent.hpp"
#include "alg/base_algorithm.hpp"
#include <algorithm>
#include "alg/gpu_cbs/gpu_cbs_data.cuh"
namespace gpu_cbs {

enum class CorridorTopKPolicy : int {
  kFixed = 0,
  kAdaptive = 1,
};

// Corresponding to the GACBS
class GPUCBS : public BaseAlgorithm {
 public:
  explicit GPUCBS(const Environment& environment,
                  bool collect_diagnostics = false,
                  unsigned long long random_seed = 1ULL,
                  double time_limit_seconds = -1.0,
                  bool enable_corridor_reasoning = false,
                  bool enable_corridor_pruning = false,
                  bool enable_conflict_candidate_enumeration = false,
                  bool enable_conflict_prioritization = false,
                  bool enable_joint_candidate_selection = false,
                  bool enable_corridor_topk_selection = false,
                  int corridor_top_k = 4,
                  bool corridor_topk_requires_pc_classification = true,
                  CorridorTopKPolicy corridor_topk_policy =
                      CorridorTopKPolicy::kAdaptive)
      : env_(environment),
        collect_diagnostics_(collect_diagnostics),
        random_seed_(random_seed),
        time_limit_seconds_(time_limit_seconds),
        enable_corridor_reasoning_(enable_corridor_reasoning),
        enable_corridor_pruning_(enable_corridor_pruning),
        enable_conflict_candidate_enumeration_(
            enable_conflict_candidate_enumeration),
        enable_conflict_prioritization_(
            enable_conflict_prioritization),
        enable_joint_candidate_selection_(
            enable_joint_candidate_selection),
        enable_corridor_topk_selection_(
            enable_corridor_topk_selection),
        corridor_top_k_(corridor_top_k),
        corridor_topk_requires_pc_classification_(
            corridor_topk_requires_pc_classification),
        corridor_topk_policy_(corridor_topk_policy) {};

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution);
 private:
  bool CoreSearch(const std::vector<Agent>& agents,
    std::vector<std::vector<Location>>* solution,
    GPUCBSData *data);
  bool BuildInitialNode(const std::vector<Agent>& agents,
    GPUCBSData *data);
  void BuildSolution(const std::vector<Agent> &agents,
      const int &min_cost_node_id, GPUCBSData *data,
      std::vector<std::vector<Location>> *solution);
 private:
  const Environment &env_;
  const bool collect_diagnostics_;
  const unsigned long long random_seed_;
  const double time_limit_seconds_;
  const bool enable_corridor_reasoning_;
  const bool enable_corridor_pruning_;
  const bool enable_conflict_candidate_enumeration_;
  const bool enable_conflict_prioritization_;
  const bool enable_joint_candidate_selection_;
  const bool enable_corridor_topk_selection_;
  const int corridor_top_k_;
  const bool corridor_topk_requires_pc_classification_;
  const CorridorTopKPolicy corridor_topk_policy_;

};
};
