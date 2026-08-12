#pragma once
#include <memory>
#include <cstddef>
#include <string>
#include <vector>
#include <algorithm>
#include <cctype>

#include "alg/base_algorithm.hpp"
#ifndef GACBS_GPU_ONLY
#include "alg/cbsh2/cbsh2_algorithm.hpp"
#endif
#include "alg/gpu_cbs/gpu_cbs.cuh"
#ifndef GACBS_GPU_ONLY
#include "alg/lib_multi_robot_planning/baseline_algorithms.hpp"
#include "alg/paper_cpucbs/paper_cpucbs.hpp"
#else
namespace cbsh2_adapter {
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
}
#endif

#include "env/environment.hpp"

class Solver {
 public:
  Solver(const Environment& env, const std::string& algorithm = "gacbs",
         float suboptimality = 1.5f,
         size_t max_task_assignments = 1000000000u,
         const cbsh2_adapter::RuntimeOptions& cbsh2_options =
             cbsh2_adapter::RuntimeOptions(),
         bool collect_gacbs_diagnostics = false,
         unsigned long long gacbs_random_seed = 1ULL,
         double gacbs_time_limit_seconds = -1.0,
         int gacbs_corridor_top_k = 4,
         gpu_cbs::CorridorTopKPolicy gacbs_corridor_topk_policy =
             gpu_cbs::CorridorTopKPolicy::kAdaptive)
      : env_(env), init_succ_(true) {
    std::string key = algorithm;
    std::transform(key.begin(), key.end(), key.begin(),
                   [](unsigned char c) { return std::tolower(c); });
    std::replace(key.begin(), key.end(), '-', '_');

#ifndef GACBS_GPU_ONLY
    libm_baselines::Options options;
    options.suboptimality = suboptimality;
    options.max_task_assignments = max_task_assignments;
#endif

    if (key == "gacbs" || key == "gpu_cbs" || key == "gpu") {
      alg_name_ = "GACBS";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(env,
                                               collect_gacbs_diagnostics,
                                               gacbs_random_seed,
                                               gacbs_time_limit_seconds);
    } else if (key == "gacbs_pc_screen" ||
               key == "gpu_cbs_pc_screen" ||
               key == "gacbs_pcs") {
      alg_name_ = "GACBS-PC-Screen";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, false, false, true);
    } else if (key == "gacbs_pc" || key == "gpu_cbs_pc" ||
               key == "gacbs_p") {
      alg_name_ = "GACBS-PC";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, false, false, true, true);
    } else if (key == "gacbs_pc_corridor" ||
               key == "gpu_cbs_pc_corridor" ||
               key == "gacbs_pc_c") {
      alg_name_ = "GACBS-PC-Corridor";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true);
    } else if (key == "gacbs_pc_corridor_experimental" ||
               key == "gpu_cbs_pc_corridor_experimental") {
      alg_name_ = "GACBS-PC-Corridor-Experimental";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true);
    } else if (key == "gacbs_pc_corridor_joint" ||
               key == "gpu_cbs_pc_corridor_joint" ||
               key == "gacbs_joint") {
      alg_name_ = "GACBS-PC-Corridor-Joint";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true, true);
    } else if (key == "gacbs_pc_corridor_joint_experimental" ||
               key == "gpu_cbs_pc_corridor_joint_experimental") {
      alg_name_ = "GACBS-PC-Corridor-Joint-Experimental";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true, true);
    } else if (key == "gacbs_pc_corridor_topk" ||
               key == "gpu_cbs_pc_corridor_topk" ||
               key == "gacbs_topk") {
      alg_name_ = "GACBS-PC-Corridor-TopK";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true, false, true,
          gacbs_corridor_top_k, true, gacbs_corridor_topk_policy);
    } else if (key == "gacbs_pc_corridor_verified" ||
               key == "gpu_cbs_pc_corridor_verified" ||
               key == "gacbs_pc_cv") {
      alg_name_ = "GACBS-PC-Corridor-Verified";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true, false, true,
          gacbs_corridor_top_k, true);
    } else if (key == "gacbs_pc_corridor_topk_experimental" ||
               key == "gpu_cbs_pc_corridor_topk_experimental" ||
               key == "gacbs_topk_experimental") {
      alg_name_ = "GACBS-PC-Corridor-TopK-Experimental";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, true, false, true,
          gacbs_corridor_top_k, true, gacbs_corridor_topk_policy);
    } else if (key == "gacbs_corridor" || key == "gpu_cbs_corridor" ||
               key == "gacbs_c") {
      alg_name_ = "GACBS-Corridor";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true);
    } else if (key == "gacbs_corridor_verified" ||
               key == "gpu_cbs_corridor_verified" ||
               key == "gacbs_cv") {
      alg_name_ = "GACBS-Corridor-Verified";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true, true, false, false, true,
          gacbs_corridor_top_k, false);
    } else if (key == "gacbs_corridor_experimental" ||
               key == "gpu_cbs_corridor_experimental") {
      alg_name_ = "GACBS-Corridor-Experimental";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, true);
    } else if (key == "gacbs_corridor_screen" ||
               key == "gpu_cbs_corridor_screen" ||
               key == "gacbs_cs") {
      alg_name_ = "GACBS-Corridor-Screen";
      alg_ = std::make_shared<gpu_cbs::GPUCBS>(
          env, collect_gacbs_diagnostics, gacbs_random_seed,
          gacbs_time_limit_seconds, true, false);
#ifndef GACBS_GPU_ONLY
    } else if (key == "cbs" || key == "lib_cbs") {
      alg_name_ = "CBS";
      alg_ = libm_baselines::CreateLibCBS(env, options);
    } else if (key == "ecbs") {
      alg_name_ = "ECBS";
      alg_ = libm_baselines::CreateLibECBS(env, options);
    } else if (key == "cbs_ta" || key == "cbsta") {
      alg_name_ = "CBS-TA";
      alg_ = libm_baselines::CreateLibCBSTA(env, options);
    } else if (key == "ecbs_ta" || key == "ecbsta") {
      alg_name_ = "ECBS-TA";
      alg_ = libm_baselines::CreateLibECBSTA(env, options);
    } else if (key == "sipp" || key == "prioritized_sipp") {
      alg_name_ = "Prioritized-SIPP";
      alg_ = libm_baselines::CreatePrioritizedSIPP(env, options);
    } else if (key == "cpu_cbs" || key == "cpucbs" ||
               key == "paper_cbs" || key == "simple_cbs") {
      alg_name_ = "CPUCBS";
      alg_ = paper_cpucbs::CreatePaperCPUCBS(env);
    } else if (key == "cbsh2" || key == "cbsh2_rtc" || key == "rtc") {
      alg_name_ = "CBSH2-RTC";
      alg_ = cbsh2_adapter::CreateCBSH2(env, cbsh2_adapter::Preset::kRtc,
                                        cbsh2_options);
    } else if (key == "cbsh2_sipp" || key == "rtc_sipp") {
      alg_name_ = "CBSH2-RTC-SIPP";
      alg_ = cbsh2_adapter::CreateCBSH2(env, cbsh2_adapter::Preset::kRtcSipp,
                                        cbsh2_options);
    } else if (key == "cbsh2_basic" || key == "cbsh2_cbs") {
      alg_name_ = "CBSH2-Basic-CBS";
      alg_ = cbsh2_adapter::CreateCBSH2(env, cbsh2_adapter::Preset::kBasicCbs,
                                        cbsh2_options);
#endif
    } else {
      alg_name_ = algorithm;
      init_succ_ = false;
    }
  }
  bool Solve(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) {
    if (!init_succ_ || !alg_) return false;
    if (alg_->Search(agents, solution) == false) return false;
    return true;
  }

  bool init_succ() const {return init_succ_;}
  const std::string& algorithm_name() const { return alg_name_; }
 private:
  std::shared_ptr<BaseAlgorithm> alg_;
  const Environment& env_;
  bool init_succ_;
  std::string alg_name_;
};
