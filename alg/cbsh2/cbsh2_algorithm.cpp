#include "alg/cbsh2/cbsh2_algorithm.hpp"

#include <iostream>
#include <vector>

#include "alg/cbsh2/cbsh2_runner.hpp"

namespace cbsh2_adapter {
namespace {

class CBSH2Algorithm : public BaseAlgorithm {
 public:
  CBSH2Algorithm(const Environment& env, Preset preset,
                 const RuntimeOptions& runtime)
      : env_(env), preset_(preset), runtime_(runtime) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    cbsh2_runner::Problem problem;
    problem.rows = env_.dimx();
    problem.cols = env_.dimy();

    for (int x = 0; x < env_.dimx(); ++x) {
      for (int y = 0; y < env_.dimy(); ++y) {
        if (!env_.LocationVaild(x, y)) {
          problem.obstacles.push_back(cbsh2_runner::Point(x, y));
        }
      }
    }

    for (const auto& agent : agents) {
      if (!env_.LocationVaild(agent.start) || !env_.LocationVaild(agent.goal)) {
        std::cerr << "CBSH2 received an invalid start or goal for "
                  << agent.agent_name << std::endl;
        return false;
      }
      cbsh2_runner::Agent item;
      item.start = cbsh2_runner::Point(agent.start.x, agent.start.y);
      item.goal = cbsh2_runner::Point(agent.goal.x, agent.goal.y);
      problem.agents.push_back(item);
    }

    cbsh2_runner::Options options;
    switch (preset_) {
      case Preset::kRtc:
        options = cbsh2_runner::MakeRtcOptions();
        break;
      case Preset::kRtcSipp:
        options = cbsh2_runner::MakeRtcSippOptions();
        break;
      case Preset::kBasicCbs:
        options = cbsh2_runner::MakeBasicCbsOptions();
        break;
    }
    ApplyRuntimeOptions(&options);

    cbsh2_runner::Result result = cbsh2_runner::RunCBSH2(problem, options);
    if (!result.success) {
      std::cerr << result.error << std::endl;
      return false;
    }

    solution->clear();
    solution->resize(result.paths.size());
    for (size_t a = 0; a < result.paths.size(); ++a) {
      for (const auto& point : result.paths[a]) {
        (*solution)[a].push_back(Location(point.x, point.y));
      }
    }
    return true;
  }

 private:
  static void ApplyBoolOverride(int value, bool* target) {
    if (value >= 0) {
      *target = (value != 0);
    }
  }

  void ApplyRuntimeOptions(cbsh2_runner::Options* options) const {
    if (!runtime_.heuristics.empty()) {
      options->heuristics = runtime_.heuristics;
    }
    if (!runtime_.rectangle_reasoning.empty()) {
      options->rectangle_reasoning = runtime_.rectangle_reasoning;
    }
    if (!runtime_.corridor_reasoning.empty()) {
      options->corridor_reasoning = runtime_.corridor_reasoning;
    }
    ApplyBoolOverride(runtime_.use_sipp, &options->use_sipp);
    ApplyBoolOverride(runtime_.prioritize_conflicts,
                      &options->prioritize_conflicts);
    ApplyBoolOverride(runtime_.bypass, &options->bypass);
    ApplyBoolOverride(runtime_.disjoint_splitting,
                      &options->disjoint_splitting);
    ApplyBoolOverride(runtime_.mutex_reasoning, &options->mutex_reasoning);
    ApplyBoolOverride(runtime_.target_reasoning, &options->target_reasoning);
    if (runtime_.time_limit > 0.0) {
      options->time_limit = runtime_.time_limit;
    }
    if (runtime_.node_limit > 0) {
      options->node_limit = runtime_.node_limit;
    }
    if (runtime_.screen >= 0) {
      options->screen = runtime_.screen;
    }
    if (runtime_.restarts > 0) {
      options->restarts = runtime_.restarts;
    }
  }

  const Environment& env_;
  Preset preset_;
  RuntimeOptions runtime_;
};

}  // namespace

std::shared_ptr<BaseAlgorithm> CreateCBSH2(const Environment& env,
                                           Preset preset,
                                           const RuntimeOptions& runtime) {
  return std::make_shared<CBSH2Algorithm>(env, preset, runtime);
}

}  // namespace cbsh2_adapter
