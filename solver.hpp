#pragma once
#include <memory>
#include <cstddef>
#include <string>
#include <vector>
#include <algorithm>
#include <cctype>

#include "alg/base_algorithm.hpp"
#include "alg/cbsh2/cbsh2_algorithm.hpp"
#include "alg/cbs/cbs_algorithm.hpp"
#include "alg/gpu_cbs/gpu_cbs.cuh"
#include "alg/lib_multi_robot_planning/baseline_algorithms.hpp"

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
         double gacbs_time_limit_seconds = -1.0)
      : env_(env), init_succ_(true) {
    std::string key = algorithm;
    std::transform(key.begin(), key.end(), key.begin(),
                   [](unsigned char c) { return std::tolower(c); });
    std::replace(key.begin(), key.end(), '-', '_');

    libm_baselines::Options options;
    options.suboptimality = suboptimality;
    options.max_task_assignments = max_task_assignments;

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
    } else if (key == "gacbs_corridor" || key == "gpu_cbs_corridor" ||
               key == "gacbs_c") {
      alg_name_ = "GACBS-Corridor";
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
    } else if (key == "simple_cbs" || key == "cpu_cbs") {
      alg_name_ = "Simple-CBS";
      alg_ = cpu_cbs::CreateCPUCBS(env);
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
