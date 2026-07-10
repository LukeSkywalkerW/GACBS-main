#include "alg/cbs/cbs_algorithm.hpp"

#include <algorithm>
#include <cassert>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <map>
#include <queue>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <boost/functional/hash.hpp>

#include "env/environment.hpp"

namespace cpu_cbs {
namespace {

struct State {
  State() = default;
  State(int time, int x, int y) : time(time), x(x), y(y) {}

  bool operator==(const State& other) const {
    return time == other.time && x == other.x && y == other.y;
  }

  bool EqualExceptTime(const State& other) const {
    return x == other.x && y == other.y;
  }

  int time = 0;
  int x = 0;
  int y = 0;
};

struct StateHash {
  size_t operator()(const State& state) const {
    size_t seed = 0;
    boost::hash_combine(seed, state.time);
    boost::hash_combine(seed, state.x);
    boost::hash_combine(seed, state.y);
    return seed;
  }
};

struct VertexConstraint {
  VertexConstraint() = default;
  VertexConstraint(int time, int x, int y) : time(time), x(x), y(y) {}

  bool operator==(const VertexConstraint& other) const {
    return time == other.time && x == other.x && y == other.y;
  }

  int time = 0;
  int x = 0;
  int y = 0;
};

struct VertexConstraintHash {
  size_t operator()(const VertexConstraint& constraint) const {
    size_t seed = 0;
    boost::hash_combine(seed, constraint.time);
    boost::hash_combine(seed, constraint.x);
    boost::hash_combine(seed, constraint.y);
    return seed;
  }
};

struct EdgeConstraint {
  EdgeConstraint() = default;
  EdgeConstraint(int time, int x1, int y1, int x2, int y2)
      : time(time), x1(x1), y1(y1), x2(x2), y2(y2) {}

  bool operator==(const EdgeConstraint& other) const {
    return time == other.time && x1 == other.x1 && y1 == other.y1 &&
           x2 == other.x2 && y2 == other.y2;
  }

  int time = 0;
  int x1 = 0;
  int y1 = 0;
  int x2 = 0;
  int y2 = 0;
};

struct EdgeConstraintHash {
  size_t operator()(const EdgeConstraint& constraint) const {
    size_t seed = 0;
    boost::hash_combine(seed, constraint.time);
    boost::hash_combine(seed, constraint.x1);
    boost::hash_combine(seed, constraint.y1);
    boost::hash_combine(seed, constraint.x2);
    boost::hash_combine(seed, constraint.y2);
    return seed;
  }
};

struct Constraints {
  bool Add(const Constraints& other) {
    bool changed = false;
    for (const auto& constraint : other.vertex_constraints) {
      changed = vertex_constraints.insert(constraint).second || changed;
    }
    for (const auto& constraint : other.edge_constraints) {
      changed = edge_constraints.insert(constraint).second || changed;
    }
    return changed;
  }

  bool HasVertex(int time, int x, int y) const {
    return vertex_constraints.count(VertexConstraint(time, x, y)) != 0;
  }

  bool HasEdge(int time, int x1, int y1, int x2, int y2) const {
    return edge_constraints.count(EdgeConstraint(time, x1, y1, x2, y2)) != 0;
  }

  int LastGoalConstraint(const Location& goal) const {
    int last = -1;
    for (const auto& constraint : vertex_constraints) {
      if (constraint.x == goal.x && constraint.y == goal.y) {
        last = std::max(last, constraint.time);
      }
    }
    return last;
  }

  int MaxTime() const {
    int result = 0;
    for (const auto& constraint : vertex_constraints) {
      result = std::max(result, constraint.time);
    }
    for (const auto& constraint : edge_constraints) {
      result = std::max(result, constraint.time + 1);
    }
    return result;
  }

  std::unordered_set<VertexConstraint, VertexConstraintHash> vertex_constraints;
  std::unordered_set<EdgeConstraint, EdgeConstraintHash> edge_constraints;
};

struct Conflict {
  enum Type { Vertex, Edge };

  int time = 0;
  size_t agent1 = 0;
  size_t agent2 = 0;
  Type type = Vertex;
  int x1 = 0;
  int y1 = 0;
  int x2 = 0;
  int y2 = 0;
};

int PathCost(const std::vector<Location>& path) {
  return path.empty() ? 0 : static_cast<int>(path.size()) - 1;
}

Location LocationAt(const std::vector<Location>& path, size_t time) {
  assert(!path.empty());
  if (time < path.size()) {
    return path[time];
  }
  return path.back();
}

}  // namespace

class CPUBaselineCBS : public BaseAlgorithm {
 public:
  explicit CPUBaselineCBS(const Environment& env) : env_(env) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (solution == nullptr) {
      return false;
    }
    agent_count_ = agents.size();

    HighLevelNode start;
    start.id = 0;
    start.constraints.resize(agents.size());
    start.paths.resize(agents.size());
    start.cost = 0;

    for (size_t i = 0; i < agents.size(); ++i) {
      if (!LowLevelSearch(agents[i], start.constraints[i], &start.paths[i])) {
        return false;
      }
      start.cost += PathCost(start.paths[i]);
    }

    std::priority_queue<HighLevelNode, std::vector<HighLevelNode>,
                        HighLevelNodeCompare>
        open;
    open.push(start);

    int next_id = 1;
    while (!open.empty()) {
      HighLevelNode node = open.top();
      open.pop();

      Conflict conflict;
      if (!GetFirstConflict(node.paths, &conflict)) {
        *solution = node.paths;
        return true;
      }

      const auto new_constraints = CreateConstraints(conflict);
      for (const auto& item : new_constraints) {
        const size_t agent_idx = item.first;
        HighLevelNode child = node;
        child.id = next_id++;
        if (!child.constraints[agent_idx].Add(item.second)) {
          continue;
        }

        child.cost -= PathCost(child.paths[agent_idx]);
        if (LowLevelSearch(agents[agent_idx], child.constraints[agent_idx],
                           &child.paths[agent_idx])) {
          child.cost += PathCost(child.paths[agent_idx]);
          open.push(child);
        }
      }
    }

    return false;
  }

 private:
  struct LowLevelNode {
    LowLevelNode(const State& state, int g_score, int f_score)
        : state(state), g_score(g_score), f_score(f_score) {}

    State state;
    int g_score = 0;
    int f_score = 0;
  };

  struct LowLevelNodeCompare {
    bool operator()(const LowLevelNode& left,
                    const LowLevelNode& right) const {
      if (left.f_score != right.f_score) {
        return left.f_score > right.f_score;
      }
      return left.g_score < right.g_score;
    }
  };

  struct HighLevelNode {
    std::vector<std::vector<Location>> paths;
    std::vector<Constraints> constraints;
    int cost = 0;
    int id = 0;
  };

  struct HighLevelNodeCompare {
    bool operator()(const HighLevelNode& left,
                    const HighLevelNode& right) const {
      if (left.cost != right.cost) {
        return left.cost > right.cost;
      }
      return left.id > right.id;
    }
  };

  bool LowLevelSearch(const Agent& agent, const Constraints& constraints,
                      std::vector<Location>* path) const {
    path->clear();

    const State start(0, agent.start.x, agent.start.y);
    if (!StateValid(start, constraints)) {
      return false;
    }

    const int last_goal_constraint = constraints.LastGoalConstraint(agent.goal);
    const int max_time = std::max(
        env_.dimx() * env_.dimy() + constraints.MaxTime() +
            static_cast<int>(agent_count_) * 2,
        Heuristic(start, agent.goal) + last_goal_constraint + 32);

    std::priority_queue<LowLevelNode, std::vector<LowLevelNode>,
                        LowLevelNodeCompare>
        open;
    std::unordered_map<State, int, StateHash> g_score;
    std::unordered_map<State, State, StateHash> parent;

    g_score[start] = 0;
    open.push(LowLevelNode(start, 0, Heuristic(start, agent.goal)));

    while (!open.empty()) {
      const LowLevelNode current = open.top();
      open.pop();

      auto score_iter = g_score.find(current.state);
      if (score_iter == g_score.end() || score_iter->second != current.g_score) {
        continue;
      }

      if (IsGoal(current.state, agent.goal, last_goal_constraint)) {
        ReconstructPath(current.state, parent, path);
        return true;
      }

      if (current.state.time >= max_time) {
        continue;
      }

      std::vector<State> neighbors;
      GetNeighbors(current.state, constraints, &neighbors);
      for (const auto& next : neighbors) {
        const int tentative_g = current.g_score + 1;
        auto next_score = g_score.find(next);
        if (next_score != g_score.end() && tentative_g >= next_score->second) {
          continue;
        }

        parent[next] = current.state;
        g_score[next] = tentative_g;
        open.push(LowLevelNode(
            next, tentative_g,
            tentative_g + Heuristic(next, agent.goal)));
      }
    }

    return false;
  }

  int Heuristic(const State& state, const Location& goal) const {
    return std::abs(state.x - goal.x) + std::abs(state.y - goal.y);
  }

  bool IsGoal(const State& state, const Location& goal,
              int last_goal_constraint) const {
    return state.x == goal.x && state.y == goal.y &&
           state.time > last_goal_constraint;
  }

  void GetNeighbors(const State& state, const Constraints& constraints,
                    std::vector<State>* neighbors) const {
    static const int kMoves[5][2] = {
        {0, 0}, {-1, 0}, {1, 0}, {0, 1}, {0, -1}};
    neighbors->clear();
    neighbors->reserve(5);

    for (const auto& move : kMoves) {
      const State next(state.time + 1, state.x + move[0], state.y + move[1]);
      if (StateValid(next, constraints) &&
          TransitionValid(state, next, constraints)) {
        neighbors->push_back(next);
      }
    }
  }

  bool StateValid(const State& state, const Constraints& constraints) const {
    return env_.LocationVaild(state.x, state.y) &&
           !constraints.HasVertex(state.time, state.x, state.y);
  }

  bool TransitionValid(const State& from, const State& to,
                       const Constraints& constraints) const {
    return !constraints.HasEdge(from.time, from.x, from.y, to.x, to.y);
  }

  void ReconstructPath(
      const State& goal,
      const std::unordered_map<State, State, StateHash>& parent,
      std::vector<Location>* path) const {
    std::vector<State> states;
    State current = goal;
    states.push_back(current);

    auto iter = parent.find(current);
    while (iter != parent.end()) {
      current = iter->second;
      states.push_back(current);
      iter = parent.find(current);
    }

    std::reverse(states.begin(), states.end());
    path->clear();
    path->reserve(states.size());
    for (const auto& state : states) {
      path->emplace_back(state.x, state.y);
    }
  }

  bool GetFirstConflict(const std::vector<std::vector<Location>>& paths,
                        Conflict* conflict) const {
    size_t max_time = 0;
    for (const auto& path : paths) {
      if (!path.empty()) {
        max_time = std::max(max_time, path.size() - 1);
      }
    }

    for (size_t t = 0; t <= max_time; ++t) {
      for (size_t i = 0; i < paths.size(); ++i) {
        const Location loc_i = LocationAt(paths[i], t);
        for (size_t j = i + 1; j < paths.size(); ++j) {
          const Location loc_j = LocationAt(paths[j], t);
          if (loc_i == loc_j) {
            conflict->time = static_cast<int>(t);
            conflict->agent1 = i;
            conflict->agent2 = j;
            conflict->type = Conflict::Vertex;
            conflict->x1 = loc_i.x;
            conflict->y1 = loc_i.y;
            return true;
          }
        }
      }

      if (t == max_time) {
        continue;
      }

      for (size_t i = 0; i < paths.size(); ++i) {
        const Location from_i = LocationAt(paths[i], t);
        const Location to_i = LocationAt(paths[i], t + 1);
        for (size_t j = i + 1; j < paths.size(); ++j) {
          const Location from_j = LocationAt(paths[j], t);
          const Location to_j = LocationAt(paths[j], t + 1);
          if (from_i == to_j && to_i == from_j) {
            conflict->time = static_cast<int>(t);
            conflict->agent1 = i;
            conflict->agent2 = j;
            conflict->type = Conflict::Edge;
            conflict->x1 = from_i.x;
            conflict->y1 = from_i.y;
            conflict->x2 = to_i.x;
            conflict->y2 = to_i.y;
            return true;
          }
        }
      }
    }

    return false;
  }

  std::vector<std::pair<size_t, Constraints>> CreateConstraints(
      const Conflict& conflict) const {
    std::vector<std::pair<size_t, Constraints>> result;
    result.reserve(2);

    if (conflict.type == Conflict::Vertex) {
      Constraints constraints;
      constraints.vertex_constraints.emplace(
          VertexConstraint(conflict.time, conflict.x1, conflict.y1));
      result.emplace_back(conflict.agent1, constraints);
      result.emplace_back(conflict.agent2, constraints);
    } else {
      Constraints first;
      first.edge_constraints.emplace(EdgeConstraint(
          conflict.time, conflict.x1, conflict.y1, conflict.x2, conflict.y2));
      result.emplace_back(conflict.agent1, first);

      Constraints second;
      second.edge_constraints.emplace(EdgeConstraint(
          conflict.time, conflict.x2, conflict.y2, conflict.x1, conflict.y1));
      result.emplace_back(conflict.agent2, second);
    }

    return result;
  }

  const Environment& env_;
  size_t agent_count_ = 0;
};

std::shared_ptr<BaseAlgorithm> CreateCPUCBS(const Environment& env) {
  return std::make_shared<CPUBaselineCBS>(env);
}

}  // namespace cpu_cbs
