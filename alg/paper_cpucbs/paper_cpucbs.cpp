#include "alg/paper_cpucbs/paper_cpucbs.hpp"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <limits>
#include <queue>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "base/conflict.hpp"
#include "base/contraints.hpp"
#include "base/statistics.hpp"
#include "base/ts_state.hpp"
#include "env/utils.hpp"

namespace paper_cpucbs {
namespace {

using Clock = std::chrono::high_resolution_clock;

double ElapsedSeconds(const Clock::time_point& start,
                      const Clock::time_point& end) {
  return std::chrono::duration_cast<std::chrono::duration<double>>(end - start)
      .count();
}

int ManhattanDistance(const TSState& state, const Location& goal) {
  return std::abs(state.x - goal.x) + std::abs(state.y - goal.y);
}

struct LowLevelOpenNode {
  LowLevelOpenNode(const TSState& state, int f,
                   std::uint64_t insertion_order)
      : state(state), f(f), insertion_order(insertion_order) {}

  TSState state;
  int f;
  std::uint64_t insertion_order;
};

struct LowLevelOpenCompare {
  bool operator()(const LowLevelOpenNode& lhs,
                  const LowLevelOpenNode& rhs) const {
    if (lhs.f != rhs.f) {
      return lhs.f > rhs.f;
    }
    return lhs.insertion_order > rhs.insertion_order;
  }
};

struct HighLevelNode {
  std::vector<Constraints> constraints;
  std::vector<std::vector<Location>> paths;
  int cost = 0;
  std::uint64_t insertion_order = 0;
};

struct HighLevelOpenCompare {
  bool operator()(const HighLevelNode& lhs,
                  const HighLevelNode& rhs) const {
    if (lhs.cost != rhs.cost) {
      return lhs.cost > rhs.cost;
    }
    return lhs.insertion_order > rhs.insertion_order;
  }
};

int CalculateSOC(const std::vector<std::vector<Location>>& paths) {
  int cost = 0;
  for (const auto& path : paths) {
    cost += Utils::GetCost(path);
  }
  return cost;
}

int LatestConstraintTime(const Constraints& constraints) {
  int latest = 0;
  for (const auto& entry : constraints.vertex_constraints) {
    if (!entry.second.empty()) {
      latest = std::max(latest, entry.second.back());
    }
  }
  for (const auto& entry : constraints.edge_constraints) {
    if (!entry.second.empty()) {
      latest = std::max(latest, entry.second.back());
    }
  }
  return latest;
}

class PaperCPUCBS final : public BaseAlgorithm {
 public:
  explicit PaperCPUCBS(const Environment& env)
      : env_(env), free_location_count_(CountFreeLocations(env)) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (solution == nullptr) {
      return false;
    }
    solution->clear();
    Statistics::GetInstance().Reset();
    Statistics::GetInstance().SetInitialLowLevelTaskCount(agents.size());

    if (agents.empty()) {
      return true;
    }

    HighLevelNode root;
    root.constraints.resize(agents.size());
    root.paths.resize(agents.size());
    root.insertion_order = 0;

    const Clock::time_point initialization_start = Clock::now();
    for (std::size_t agent_index = 0; agent_index < agents.size();
         ++agent_index) {
      if (!LowLevelSearch(agents[agent_index], root.constraints[agent_index],
                          &root.paths[agent_index])) {
        const Clock::time_point initialization_end = Clock::now();
        Statistics::GetInstance().AddInitlizeTime(
            ElapsedSeconds(initialization_start, initialization_end));
        return false;
      }
    }
    root.cost = CalculateSOC(root.paths);
    const Clock::time_point initialization_end = Clock::now();
    Statistics::GetInstance().AddInitlizeTime(
        ElapsedSeconds(initialization_start, initialization_end));

    std::priority_queue<HighLevelNode, std::vector<HighLevelNode>,
                        HighLevelOpenCompare>
        open;
    open.push(std::move(root));

    std::uint64_t next_high_level_order = 1;
    while (!open.empty()) {
      HighLevelNode node = open.top();
      open.pop();

      Conflict conflict;
      const Clock::time_point conflict_start = Clock::now();
      const bool has_conflict =
          Utils::GetFirstConflict(node.paths, &conflict);
      const Clock::time_point conflict_end = Clock::now();
      Statistics::GetInstance().AddConflictTime(
          ElapsedSeconds(conflict_start, conflict_end));

      if (!has_conflict) {
        *solution = std::move(node.paths);
        return true;
      }

      for (int branch = 0; branch < 2; ++branch) {
        const std::size_t agent_index =
            branch == 0 ? conflict.agent1 : conflict.agent2;
        if (agent_index >= agents.size()) {
          return false;
        }

        HighLevelNode child = node;
        child.insertion_order = next_high_level_order++;
        AddConflictConstraint(conflict, branch,
                              &child.constraints[agent_index]);

        const Clock::time_point replanning_start = Clock::now();
        const bool found_path =
            LowLevelSearch(agents[agent_index],
                           child.constraints[agent_index],
                           &child.paths[agent_index]);
        const Clock::time_point replanning_end = Clock::now();
        Statistics::GetInstance().AddLowLevelSearchTime(
            ElapsedSeconds(replanning_start, replanning_end));

        if (!found_path) {
          continue;
        }

        child.cost = CalculateSOC(child.paths);
        open.push(std::move(child));
      }
    }

    return false;
  }

 private:
  static int CountFreeLocations(const Environment& env) {
    int count = 0;
    for (int x = 0; x < env.dimx(); ++x) {
      for (int y = 0; y < env.dimy(); ++y) {
        if (env.LocationVaild(x, y)) {
          ++count;
        }
      }
    }
    return count;
  }

  bool LowLevelSearch(const Agent& agent, const Constraints& constraints,
                      std::vector<Location>* path) const {
    path->clear();
    if (free_location_count_ <= 0 ||
        !env_.LocationVaild(agent.start) ||
        !env_.LocationVaild(agent.goal)) {
      return false;
    }

    const TSState start(0, agent.start.x, agent.start.y);
    if (constraints.IsVcRestricted(start)) {
      return false;
    }

    const int latest_constraint_time = LatestConstraintTime(constraints);
    if (latest_constraint_time >
        std::numeric_limits<int>::max() - free_location_count_) {
      return false;
    }
    // After the last negative constraint, a feasible route can be shortened
    // to a simple path, which uses fewer than |V| moves. This finite horizon
    // therefore preserves completeness of the single-agent search.
    const int maximum_time =
        latest_constraint_time + free_location_count_;

    std::priority_queue<LowLevelOpenNode,
                        std::vector<LowLevelOpenNode>,
                        LowLevelOpenCompare>
        open;
    std::unordered_set<TSState> discovered;
    std::unordered_map<TSState, TSState> parent;

    std::uint64_t next_low_level_order = 0;
    open.push(LowLevelOpenNode{
        start, ManhattanDistance(start, agent.goal), next_low_level_order++});
    discovered.insert(start);

    static const int kMoveX[5] = {1, 0, 0, -1, 0};
    static const int kMoveY[5] = {0, 1, -1, 0, 0};

    while (!open.empty()) {
      const LowLevelOpenNode current = open.top();
      open.pop();

      if (current.state.x == agent.goal.x &&
          current.state.y == agent.goal.y &&
          !constraints.IsStopRestricted(current.state)) {
        ReconstructPath(start, current.state, parent, path);
        return true;
      }

      if (current.state.time >= maximum_time) {
        continue;
      }

      for (int move = 0; move < 5; ++move) {
        const TSState next(current.state.time + 1,
                           current.state.x + kMoveX[move],
                           current.state.y + kMoveY[move]);
        if (!env_.LocationVaild(next.x, next.y) ||
            constraints.IsRestricted(current.state, next) ||
            discovered.find(next) != discovered.end()) {
          continue;
        }

        discovered.insert(next);
        parent.emplace(next, current.state);
        open.push(LowLevelOpenNode{
            next, next.time + ManhattanDistance(next, agent.goal),
            next_low_level_order++});
      }
    }

    return false;
  }

  static void ReconstructPath(
      const TSState& start, const TSState& goal,
      const std::unordered_map<TSState, TSState>& parent,
      std::vector<Location>* path) {
    std::vector<Location> reverse_path;
    TSState current = goal;
    reverse_path.emplace_back(current.x, current.y);

    while (current != start) {
      const auto parent_it = parent.find(current);
      if (parent_it == parent.end()) {
        path->clear();
        return;
      }
      current = parent_it->second;
      reverse_path.emplace_back(current.x, current.y);
    }

    path->assign(reverse_path.rbegin(), reverse_path.rend());
  }

  static void AddConflictConstraint(const Conflict& conflict, int branch,
                                    Constraints* constraints) {
    if (conflict.type == Conflict::Vertex) {
      constraints->AddVertexConstraint(conflict.time,
                                       conflict.x1, conflict.y1);
      return;
    }

    if (branch == 0) {
      constraints->AddEdgeConstraint(
          conflict.time, conflict.x1, conflict.y1,
          conflict.x2, conflict.y2);
    } else {
      constraints->AddEdgeConstraint(
          conflict.time, conflict.x2, conflict.y2,
          conflict.x1, conflict.y1);
    }
  }

  const Environment& env_;
  int free_location_count_;
};

}  // namespace

std::shared_ptr<BaseAlgorithm> CreatePaperCPUCBS(const Environment& env) {
  return std::make_shared<PaperCPUCBS>(env);
}

}  // namespace paper_cpucbs
