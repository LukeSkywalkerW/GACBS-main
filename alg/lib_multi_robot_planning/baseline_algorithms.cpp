#include "alg/lib_multi_robot_planning/baseline_algorithms.hpp"

#include <algorithm>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <functional>
#include <iostream>
#include <limits>
#include <map>
#include <queue>
#include <set>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <boost/functional/hash.hpp>

#include <libMultiRobotPlanning/cbs.hpp>
#include <libMultiRobotPlanning/cbs_ta.hpp>
#include <libMultiRobotPlanning/ecbs.hpp>
#include <libMultiRobotPlanning/ecbs_ta.hpp>
#include <libMultiRobotPlanning/sipp.hpp>

#include "env/environment.hpp"

namespace libm_baselines {
namespace detail {

struct GridLocation {
  GridLocation() = default;
  GridLocation(int x, int y) : x(x), y(y) {}

  bool operator==(const GridLocation& other) const {
    return std::tie(x, y) == std::tie(other.x, other.y);
  }

  bool operator!=(const GridLocation& other) const {
    return !(*this == other);
  }

  bool operator<(const GridLocation& other) const {
    return std::tie(x, y) < std::tie(other.x, other.y);
  }

  int x = 0;
  int y = 0;
};

std::ostream& operator<<(std::ostream& os, const GridLocation& location) {
  return os << "(" << location.x << "," << location.y << ")";
}

struct TimedState {
  TimedState() = default;
  TimedState(int time, int x, int y) : time(time), x(x), y(y) {}

  bool operator==(const TimedState& other) const {
    return std::tie(time, x, y) == std::tie(other.time, other.x, other.y);
  }

  bool equalExceptTime(const TimedState& other) const {
    return x == other.x && y == other.y;
  }

  int time = 0;
  int x = 0;
  int y = 0;
};

struct TimedStateHash {
  size_t operator()(const TimedState& state) const {
    size_t seed = 0;
    boost::hash_combine(seed, state.time);
    boost::hash_combine(seed, state.x);
    boost::hash_combine(seed, state.y);
    return seed;
  }
};

std::ostream& operator<<(std::ostream& os, const TimedState& state) {
  return os << state.time << ": (" << state.x << "," << state.y << ")";
}

enum class Action {
  Up,
  Down,
  Left,
  Right,
  Wait,
};

std::ostream& operator<<(std::ostream& os, const Action& action) {
  switch (action) {
    case Action::Up:
      return os << "Up";
    case Action::Down:
      return os << "Down";
    case Action::Left:
      return os << "Left";
    case Action::Right:
      return os << "Right";
    case Action::Wait:
      return os << "Wait";
  }
  return os;
}

struct VertexConstraint {
  VertexConstraint() = default;
  VertexConstraint(int time, int x, int y) : time(time), x(x), y(y) {}

  bool operator==(const VertexConstraint& other) const {
    return std::tie(time, x, y) == std::tie(other.time, other.x, other.y);
  }

  bool operator<(const VertexConstraint& other) const {
    return std::tie(time, x, y) < std::tie(other.time, other.x, other.y);
  }

  int time = 0;
  int x = 0;
  int y = 0;
};

std::ostream& operator<<(std::ostream& os,
                         const VertexConstraint& constraint) {
  return os << "VC(" << constraint.time << "," << constraint.x << ","
            << constraint.y << ")";
}

struct EdgeConstraint {
  EdgeConstraint() = default;
  EdgeConstraint(int time, int x1, int y1, int x2, int y2)
      : time(time), x1(x1), y1(y1), x2(x2), y2(y2) {}

  bool operator==(const EdgeConstraint& other) const {
    return std::tie(time, x1, y1, x2, y2) ==
           std::tie(other.time, other.x1, other.y1, other.x2, other.y2);
  }

  bool operator<(const EdgeConstraint& other) const {
    return std::tie(time, x1, y1, x2, y2) <
           std::tie(other.time, other.x1, other.y1, other.x2, other.y2);
  }

  int time = 0;
  int x1 = 0;
  int y1 = 0;
  int x2 = 0;
  int y2 = 0;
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

std::ostream& operator<<(std::ostream& os, const EdgeConstraint& constraint) {
  return os << "EC(" << constraint.time << "," << constraint.x1 << ","
            << constraint.y1 << "," << constraint.x2 << "," << constraint.y2
            << ")";
}

struct Conflict {
  enum Type {
    Vertex,
    Edge,
  };

  int time = 0;
  size_t agent1 = 0;
  size_t agent2 = 0;
  Type type = Vertex;
  int x1 = 0;
  int y1 = 0;
  int x2 = 0;
  int y2 = 0;
};

std::ostream& operator<<(std::ostream& os, const Conflict& conflict) {
  if (conflict.type == Conflict::Vertex) {
    return os << conflict.time << ": Vertex(" << conflict.x1 << ","
              << conflict.y1 << ")";
  }
  return os << conflict.time << ": Edge(" << conflict.x1 << ","
            << conflict.y1 << "," << conflict.x2 << "," << conflict.y2
            << ")";
}

struct Constraints {
  std::unordered_set<VertexConstraint, VertexConstraintHash> vertexConstraints;
  std::unordered_set<EdgeConstraint, EdgeConstraintHash> edgeConstraints;

  void add(const Constraints& other) {
    vertexConstraints.insert(other.vertexConstraints.begin(),
                             other.vertexConstraints.end());
    edgeConstraints.insert(other.edgeConstraints.begin(),
                           other.edgeConstraints.end());
  }

  bool overlap(const Constraints& other) const {
    for (const auto& constraint : vertexConstraints) {
      if (other.vertexConstraints.count(constraint) != 0u) {
        return true;
      }
    }
    for (const auto& constraint : edgeConstraints) {
      if (other.edgeConstraints.count(constraint) != 0u) {
        return true;
      }
    }
    return false;
  }
};

std::ostream& operator<<(std::ostream& os, const Constraints& constraints) {
  for (const auto& constraint : constraints.vertexConstraints) {
    os << constraint << std::endl;
  }
  for (const auto& constraint : constraints.edgeConstraints) {
    os << constraint << std::endl;
  }
  return os;
}

struct TimedEdge {
  TimedEdge() = default;
  TimedEdge(int time, GridLocation from, GridLocation to)
      : time(time), from(from), to(to) {}

  bool operator==(const TimedEdge& other) const {
    return time == other.time && from == other.from && to == other.to;
  }

  int time = 0;
  GridLocation from;
  GridLocation to;
};

using GridPlan =
    libMultiRobotPlanning::PlanResult<GridLocation, Action, int>;
using TimedPlan = libMultiRobotPlanning::PlanResult<TimedState, Action, int>;
using Neighbor = libMultiRobotPlanning::Neighbor<TimedState, Action, int>;

GridLocation ToGridLocation(const Location& location) {
  return GridLocation(location.x, location.y);
}

Location ToProjectLocation(const GridLocation& location) {
  return Location(location.x, location.y);
}

Location ToProjectLocation(const TimedState& state) {
  return Location(state.x, state.y);
}

std::vector<Location> DensePathFromTimedPlan(const TimedPlan& plan) {
  std::vector<Location> path;
  for (const auto& item : plan.states) {
    const Location location = ToProjectLocation(item.first);
    const int time = item.first.time;
    if (time < 0) {
      return std::vector<Location>();
    }
    if (path.empty()) {
      while (static_cast<int>(path.size()) < time) {
        path.push_back(location);
      }
      path.push_back(location);
      continue;
    }
    const Location previous = path.back();
    while (static_cast<int>(path.size()) < time) {
      path.push_back(previous);
    }
    if (static_cast<int>(path.size()) == time) {
      path.push_back(location);
    } else {
      path[time] = location;
    }
  }
  return path;
}

std::vector<Location> DensePathFromGridPlan(const GridPlan& plan) {
  std::vector<Location> path;
  for (const auto& item : plan.states) {
    const Location location = ToProjectLocation(item.first);
    const int time = item.second;
    if (time < 0) {
      return std::vector<Location>();
    }
    if (path.empty()) {
      while (static_cast<int>(path.size()) < time) {
        path.push_back(location);
      }
      path.push_back(location);
      continue;
    }
    const Location previous = path.back();
    while (static_cast<int>(path.size()) < time) {
      path.push_back(previous);
    }
    if (static_cast<int>(path.size()) == time) {
      path.push_back(location);
    } else {
      path[time] = location;
    }
  }
  return path;
}

std::vector<TimedState> BuildStartStates(const std::vector<Agent>& agents) {
  std::vector<TimedState> starts;
  starts.reserve(agents.size());
  for (const auto& agent : agents) {
    starts.emplace_back(0, agent.start.x, agent.start.y);
  }
  return starts;
}

std::vector<GridLocation> BuildGoals(const std::vector<Agent>& agents) {
  std::vector<GridLocation> goals;
  goals.reserve(agents.size());
  for (const auto& agent : agents) {
    goals.push_back(ToGridLocation(agent.goal));
  }
  return goals;
}

bool HasDuplicateStarts(const std::vector<Agent>& agents) {
  std::unordered_set<TimedState, TimedStateHash> starts;
  for (const auto& agent : agents) {
    TimedState start(0, agent.start.x, agent.start.y);
    if (starts.count(start) != 0u) {
      return true;
    }
    starts.insert(start);
  }
  return false;
}

}  // namespace detail
}  // namespace libm_baselines

namespace std {

template <>
struct hash<libm_baselines::detail::GridLocation> {
  size_t operator()(const libm_baselines::detail::GridLocation& location) const {
    size_t seed = 0;
    boost::hash_combine(seed, location.x);
    boost::hash_combine(seed, location.y);
    return seed;
  }
};

template <>
struct hash<libm_baselines::detail::TimedState> {
  size_t operator()(const libm_baselines::detail::TimedState& state) const {
    size_t seed = 0;
    boost::hash_combine(seed, state.time);
    boost::hash_combine(seed, state.x);
    boost::hash_combine(seed, state.y);
    return seed;
  }
};

template <>
struct hash<libm_baselines::detail::VertexConstraint> {
  size_t operator()(
      const libm_baselines::detail::VertexConstraint& constraint) const {
    size_t seed = 0;
    boost::hash_combine(seed, constraint.time);
    boost::hash_combine(seed, constraint.x);
    boost::hash_combine(seed, constraint.y);
    return seed;
  }
};

template <>
struct hash<libm_baselines::detail::EdgeConstraint> {
  size_t operator()(
      const libm_baselines::detail::EdgeConstraint& constraint) const {
    size_t seed = 0;
    boost::hash_combine(seed, constraint.time);
    boost::hash_combine(seed, constraint.x1);
    boost::hash_combine(seed, constraint.y1);
    boost::hash_combine(seed, constraint.x2);
    boost::hash_combine(seed, constraint.y2);
    return seed;
  }
};

template <>
struct hash<libm_baselines::detail::TimedEdge> {
  size_t operator()(const libm_baselines::detail::TimedEdge& edge) const {
    size_t seed = 0;
    boost::hash_combine(seed, edge.time);
    boost::hash_combine(seed, edge.from.x);
    boost::hash_combine(seed, edge.from.y);
    boost::hash_combine(seed, edge.to.x);
    boost::hash_combine(seed, edge.to.y);
    return seed;
  }
};

}  // namespace std

namespace libm_baselines {
namespace detail {

class MapfEnvironment {
 public:
  MapfEnvironment(const Environment& base_env,
                  std::vector<GridLocation> goals,
                  bool disappear_at_goal = false)
      : base_env_(base_env),
        goals_(std::move(goals)),
        disappear_at_goal_(disappear_at_goal) {}

  void setLowLevelContext(size_t agent_idx, const Constraints* constraints) {
    assert(constraints != nullptr);
    agent_idx_ = agent_idx;
    constraints_ = constraints;
    last_goal_constraint_ = -1;
    for (const auto& constraint : constraints->vertexConstraints) {
      if (constraint.x == goals_[agent_idx_].x &&
          constraint.y == goals_[agent_idx_].y) {
        last_goal_constraint_ = std::max(last_goal_constraint_,
                                         constraint.time);
      }
    }
  }

  int admissibleHeuristic(const TimedState& state) {
    return std::abs(state.x - goals_[agent_idx_].x) +
           std::abs(state.y - goals_[agent_idx_].y);
  }

  bool isSolution(const TimedState& state) {
    return state.x == goals_[agent_idx_].x &&
           state.y == goals_[agent_idx_].y &&
           state.time > last_goal_constraint_;
  }

  void getNeighbors(const TimedState& state, std::vector<Neighbor>& neighbors) {
    static const int kMoves[5][2] = {
        {0, 0}, {-1, 0}, {1, 0}, {0, 1}, {0, -1}};
    static const Action kActions[5] = {
        Action::Wait, Action::Left, Action::Right, Action::Up, Action::Down};

    neighbors.clear();
    for (int i = 0; i < 5; ++i) {
      TimedState next(state.time + 1, state.x + kMoves[i][0],
                      state.y + kMoves[i][1]);
      if (StateValid(next) && TransitionValid(state, next)) {
        neighbors.emplace_back(Neighbor(next, kActions[i], 1));
      }
    }
  }

  int focalStateHeuristic(const TimedState& state, int /*g_score*/,
                          const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    for (size_t i = 0; i < solution.size(); ++i) {
      if (i == agent_idx_ || solution[i].states.empty()) {
        continue;
      }
      TimedState other = GetState(i, solution, state.time);
      if (state.equalExceptTime(other)) {
        ++conflicts;
      }
    }
    return conflicts;
  }

  int focalTransitionHeuristic(const TimedState& from, const TimedState& to,
                               int /*from_g*/, int /*to_g*/,
                               const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    for (size_t i = 0; i < solution.size(); ++i) {
      if (i == agent_idx_ || solution[i].states.empty()) {
        continue;
      }
      TimedState other_from = GetState(i, solution, from.time);
      TimedState other_to = GetState(i, solution, to.time);
      if (from.equalExceptTime(other_to) &&
          to.equalExceptTime(other_from)) {
        ++conflicts;
      }
    }
    return conflicts;
  }

  int focalHeuristic(const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    int max_time = 0;
    for (const auto& plan : solution) {
      max_time = std::max<int>(max_time,
                               static_cast<int>(plan.states.size()) - 1);
    }

    for (int t = 0; t <= max_time; ++t) {
      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first = GetState(i, solution, t);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second = GetState(j, solution, t);
          if (first.equalExceptTime(second)) {
            ++conflicts;
          }
        }
      }

      if (t == max_time) {
        continue;
      }

      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first_from = GetState(i, solution, t);
        TimedState first_to = GetState(i, solution, t + 1);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second_from = GetState(j, solution, t);
          TimedState second_to = GetState(j, solution, t + 1);
          if (first_from.equalExceptTime(second_to) &&
              first_to.equalExceptTime(second_from)) {
            ++conflicts;
          }
        }
      }
    }
    return conflicts;
  }

  bool getFirstConflict(const std::vector<TimedPlan>& solution,
                        Conflict& result) {
    int max_time = 0;
    for (const auto& plan : solution) {
      max_time = std::max<int>(max_time,
                               static_cast<int>(plan.states.size()) - 1);
    }

    for (int t = 0; t <= max_time; ++t) {
      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first = GetState(i, solution, t);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second = GetState(j, solution, t);
          if (first.equalExceptTime(second)) {
            result.time = t;
            result.agent1 = i;
            result.agent2 = j;
            result.type = Conflict::Vertex;
            result.x1 = first.x;
            result.y1 = first.y;
            return true;
          }
        }
      }

      if (t == max_time) {
        continue;
      }

      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first_from = GetState(i, solution, t);
        TimedState first_to = GetState(i, solution, t + 1);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second_from = GetState(j, solution, t);
          TimedState second_to = GetState(j, solution, t + 1);
          if (first_from.equalExceptTime(second_to) &&
              first_to.equalExceptTime(second_from)) {
            result.time = t;
            result.agent1 = i;
            result.agent2 = j;
            result.type = Conflict::Edge;
            result.x1 = first_from.x;
            result.y1 = first_from.y;
            result.x2 = first_to.x;
            result.y2 = first_to.y;
            return true;
          }
        }
      }
    }
    return false;
  }

  void createConstraintsFromConflict(
      const Conflict& conflict, std::map<size_t, Constraints>& constraints) {
    if (conflict.type == Conflict::Vertex) {
      Constraints item;
      item.vertexConstraints.emplace(
          VertexConstraint(conflict.time, conflict.x1, conflict.y1));
      constraints[conflict.agent1] = item;
      constraints[conflict.agent2] = item;
      return;
    }

    Constraints first;
    first.edgeConstraints.emplace(
        EdgeConstraint(conflict.time, conflict.x1, conflict.y1, conflict.x2,
                       conflict.y2));
    constraints[conflict.agent1] = first;

    Constraints second;
    second.edgeConstraints.emplace(
        EdgeConstraint(conflict.time, conflict.x2, conflict.y2, conflict.x1,
                       conflict.y1));
    constraints[conflict.agent2] = second;
  }

  void onExpandHighLevelNode(int /*cost*/) { ++high_level_expanded_; }

  void onExpandLowLevelNode(const TimedState& /*state*/, int /*f_score*/,
                            int /*g_score*/) {
    ++low_level_expanded_;
  }

  int highLevelExpanded() const { return high_level_expanded_; }
  int lowLevelExpanded() const { return low_level_expanded_; }

 private:
  TimedState GetState(size_t agent_idx, const std::vector<TimedPlan>& solution,
                      size_t time) const {
    assert(agent_idx < solution.size());
    if (time < solution[agent_idx].states.size()) {
      return solution[agent_idx].states[time].first;
    }
    assert(!solution[agent_idx].states.empty());
    if (disappear_at_goal_) {
      return TimedState(-1, -1 * (static_cast<int>(agent_idx) + 1), -1);
    }
    return solution[agent_idx].states.back().first;
  }

  bool StateValid(const TimedState& state) const {
    assert(constraints_ != nullptr);
    return base_env_.LocationVaild(state.x, state.y) &&
           constraints_->vertexConstraints.count(
               VertexConstraint(state.time, state.x, state.y)) == 0u;
  }

  bool TransitionValid(const TimedState& from, const TimedState& to) const {
    assert(constraints_ != nullptr);
    return constraints_->edgeConstraints.count(
               EdgeConstraint(from.time, from.x, from.y, to.x, to.y)) == 0u;
  }

  const Environment& base_env_;
  std::vector<GridLocation> goals_;
  size_t agent_idx_ = 0;
  const Constraints* constraints_ = nullptr;
  int last_goal_constraint_ = -1;
  int high_level_expanded_ = 0;
  int low_level_expanded_ = 0;
  bool disappear_at_goal_ = false;
};

class TaskAssignmentEnvironment {
 public:
  TaskAssignmentEnvironment(
      const Environment& base_env, const std::vector<TimedState>& starts,
      const std::vector<std::unordered_set<GridLocation>>& goals,
      size_t max_task_assignments)
      : base_env_(base_env),
        max_task_assignments_(max_task_assignments) {
    BuildAssignments(starts, goals);
  }

  void BuildAssignments(
      const std::vector<TimedState>& starts,
      const std::vector<std::unordered_set<GridLocation>>& goals) {
    assignments_.clear();
    current_assignment_ = 0;
    std::vector<GridLocation> partial(starts.size());
    std::unordered_set<GridLocation> used_goals;

    std::function<void(size_t, int)> dfs = [&](size_t agent_idx, int cost) {
      if (assignments_.size() >= max_task_assignments_) {
        return;
      }
      if (agent_idx == starts.size()) {
        Assignment assignment;
        assignment.cost = cost;
        assignment.goals = partial;
        assignments_.push_back(assignment);
        return;
      }

      std::vector<GridLocation> candidates(goals[agent_idx].begin(),
                                           goals[agent_idx].end());
      std::sort(candidates.begin(), candidates.end());
      for (const auto& goal : candidates) {
        if (used_goals.count(goal) != 0u) {
          continue;
        }
        const int distance = ShortestPathDistance(
            GridLocation(starts[agent_idx].x, starts[agent_idx].y), goal);
        if (distance >= std::numeric_limits<int>::max() / 8) {
          continue;
        }
        partial[agent_idx] = goal;
        used_goals.insert(goal);
        dfs(agent_idx + 1, cost + distance);
        used_goals.erase(goal);
      }
    };

    dfs(0, 0);
    std::sort(assignments_.begin(), assignments_.end(),
              [](const Assignment& left, const Assignment& right) {
                return left.cost < right.cost;
              });
  }

  void setLowLevelContext(size_t agent_idx, const Constraints* constraints,
                          const GridLocation* task) {
    assert(constraints != nullptr);
    agent_idx_ = agent_idx;
    goal_ = task;
    constraints_ = constraints;
    last_goal_constraint_ = -1;
    if (goal_ == nullptr) {
      for (const auto& constraint : constraints->vertexConstraints) {
        last_goal_constraint_ =
            std::max(last_goal_constraint_, constraint.time);
      }
      return;
    }
    for (const auto& constraint : constraints->vertexConstraints) {
      if (constraint.x == goal_->x && constraint.y == goal_->y) {
        last_goal_constraint_ =
            std::max(last_goal_constraint_, constraint.time);
      }
    }
  }

  int admissibleHeuristic(const TimedState& state) {
    if (goal_ == nullptr) {
      return 0;
    }
    return ShortestPathDistance(GridLocation(state.x, state.y), *goal_);
  }

  bool isSolution(const TimedState& state) {
    bool at_goal = true;
    if (goal_ != nullptr) {
      at_goal = state.x == goal_->x && state.y == goal_->y;
    }
    return at_goal && state.time > last_goal_constraint_;
  }

  void getNeighbors(const TimedState& state, std::vector<Neighbor>& neighbors) {
    static const int kMoves[5][2] = {
        {0, 0}, {-1, 0}, {1, 0}, {0, 1}, {0, -1}};
    static const Action kActions[5] = {
        Action::Wait, Action::Left, Action::Right, Action::Up, Action::Down};

    neighbors.clear();
    for (int i = 0; i < 5; ++i) {
      TimedState next(state.time + 1, state.x + kMoves[i][0],
                      state.y + kMoves[i][1]);
      if (!StateValid(next) || !TransitionValid(state, next)) {
        continue;
      }
      bool at_goal = true;
      if (goal_ != nullptr) {
        at_goal = state.x == goal_->x && state.y == goal_->y;
      }
      neighbors.emplace_back(Neighbor(next, kActions[i],
                                      (i == 0 && at_goal) ? 0 : 1));
    }
  }

  int focalStateHeuristic(const TimedState& state, int /*g_score*/,
                          const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    for (size_t i = 0; i < solution.size(); ++i) {
      if (i == agent_idx_ || solution[i].states.empty()) {
        continue;
      }
      TimedState other = GetState(i, solution, state.time);
      if (state.equalExceptTime(other)) {
        ++conflicts;
      }
    }
    return conflicts;
  }

  int focalTransitionHeuristic(const TimedState& from, const TimedState& to,
                               int /*from_g*/, int /*to_g*/,
                               const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    for (size_t i = 0; i < solution.size(); ++i) {
      if (i == agent_idx_ || solution[i].states.empty()) {
        continue;
      }
      TimedState other_from = GetState(i, solution, from.time);
      TimedState other_to = GetState(i, solution, to.time);
      if (from.equalExceptTime(other_to) &&
          to.equalExceptTime(other_from)) {
        ++conflicts;
      }
    }
    return conflicts;
  }

  int focalHeuristic(const std::vector<TimedPlan>& solution) {
    int conflicts = 0;
    int max_time = 0;
    for (const auto& plan : solution) {
      max_time = std::max<int>(max_time,
                               static_cast<int>(plan.states.size()) - 1);
    }

    for (int t = 0; t <= max_time; ++t) {
      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first = GetState(i, solution, t);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second = GetState(j, solution, t);
          if (first.equalExceptTime(second)) {
            ++conflicts;
          }
        }
      }
      if (t == max_time) {
        continue;
      }
      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first_from = GetState(i, solution, t);
        TimedState first_to = GetState(i, solution, t + 1);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second_from = GetState(j, solution, t);
          TimedState second_to = GetState(j, solution, t + 1);
          if (first_from.equalExceptTime(second_to) &&
              first_to.equalExceptTime(second_from)) {
            ++conflicts;
          }
        }
      }
    }
    return conflicts;
  }

  bool getFirstConflict(const std::vector<TimedPlan>& solution,
                        Conflict& result) {
    int max_time = 0;
    for (const auto& plan : solution) {
      max_time = std::max<int>(max_time,
                               static_cast<int>(plan.states.size()) - 1);
    }

    for (int t = 0; t <= max_time; ++t) {
      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first = GetState(i, solution, t);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second = GetState(j, solution, t);
          if (first.equalExceptTime(second)) {
            result.time = t;
            result.agent1 = i;
            result.agent2 = j;
            result.type = Conflict::Vertex;
            result.x1 = first.x;
            result.y1 = first.y;
            return true;
          }
        }
      }

      if (t == max_time) {
        continue;
      }

      for (size_t i = 0; i < solution.size(); ++i) {
        TimedState first_from = GetState(i, solution, t);
        TimedState first_to = GetState(i, solution, t + 1);
        for (size_t j = i + 1; j < solution.size(); ++j) {
          TimedState second_from = GetState(j, solution, t);
          TimedState second_to = GetState(j, solution, t + 1);
          if (first_from.equalExceptTime(second_to) &&
              first_to.equalExceptTime(second_from)) {
            result.time = t;
            result.agent1 = i;
            result.agent2 = j;
            result.type = Conflict::Edge;
            result.x1 = first_from.x;
            result.y1 = first_from.y;
            result.x2 = first_to.x;
            result.y2 = first_to.y;
            return true;
          }
        }
      }
    }
    return false;
  }

  void createConstraintsFromConflict(
      const Conflict& conflict, std::map<size_t, Constraints>& constraints) {
    if (conflict.type == Conflict::Vertex) {
      Constraints item;
      item.vertexConstraints.emplace(
          VertexConstraint(conflict.time, conflict.x1, conflict.y1));
      constraints[conflict.agent1] = item;
      constraints[conflict.agent2] = item;
      return;
    }

    Constraints first;
    first.edgeConstraints.emplace(
        EdgeConstraint(conflict.time, conflict.x1, conflict.y1, conflict.x2,
                       conflict.y2));
    constraints[conflict.agent1] = first;

    Constraints second;
    second.edgeConstraints.emplace(
        EdgeConstraint(conflict.time, conflict.x2, conflict.y2, conflict.x1,
                       conflict.y1));
    constraints[conflict.agent2] = second;
  }

  void nextTaskAssignment(std::map<size_t, GridLocation>& tasks) {
    tasks.clear();
    if (num_task_assignments_ >= max_task_assignments_ ||
        current_assignment_ >= assignments_.size()) {
      return;
    }
    const Assignment& assignment = assignments_[current_assignment_++];
    for (size_t i = 0; i < assignment.goals.size(); ++i) {
      tasks[i] = assignment.goals[i];
    }
    ++num_task_assignments_;
  }

  void onExpandHighLevelNode(int /*cost*/) { ++high_level_expanded_; }

  void onExpandLowLevelNode(const TimedState& /*state*/, int /*f_score*/,
                            int /*g_score*/) {
    ++low_level_expanded_;
  }

  int highLevelExpanded() const { return high_level_expanded_; }
  int lowLevelExpanded() const { return low_level_expanded_; }
  size_t numTaskAssignments() const { return num_task_assignments_; }

 private:
  struct Assignment {
    int cost = 0;
    std::vector<GridLocation> goals;
  };

  TimedState GetState(size_t agent_idx, const std::vector<TimedPlan>& solution,
                      size_t time) const {
    assert(agent_idx < solution.size());
    if (time < solution[agent_idx].states.size()) {
      return solution[agent_idx].states[time].first;
    }
    assert(!solution[agent_idx].states.empty());
    return solution[agent_idx].states.back().first;
  }

  bool StateValid(const TimedState& state) const {
    assert(constraints_ != nullptr);
    return base_env_.LocationVaild(state.x, state.y) &&
           constraints_->vertexConstraints.count(
               VertexConstraint(state.time, state.x, state.y)) == 0u;
  }

  bool TransitionValid(const TimedState& from, const TimedState& to) const {
    assert(constraints_ != nullptr);
    return constraints_->edgeConstraints.count(
               EdgeConstraint(from.time, from.x, from.y, to.x, to.y)) == 0u;
  }

  int ShortestPathDistance(const GridLocation& start,
                           const GridLocation& goal) const {
    if (start == goal) {
      return 0;
    }
    if (!base_env_.LocationVaild(start.x, start.y) ||
        !base_env_.LocationVaild(goal.x, goal.y)) {
      return std::numeric_limits<int>::max() / 4;
    }

    std::queue<GridLocation> open;
    std::unordered_map<GridLocation, int> distance;
    open.push(start);
    distance[start] = 0;

    static const int kMoves[4][2] = {
        {-1, 0}, {1, 0}, {0, 1}, {0, -1}};
    while (!open.empty()) {
      GridLocation current = open.front();
      open.pop();
      const int current_distance = distance[current];
      for (const auto& move : kMoves) {
        GridLocation next(current.x + move[0], current.y + move[1]);
        if (!base_env_.LocationVaild(next.x, next.y) ||
            distance.count(next) != 0u) {
          continue;
        }
        if (next == goal) {
          return current_distance + 1;
        }
        distance[next] = current_distance + 1;
        open.push(next);
      }
    }
    return std::numeric_limits<int>::max() / 4;
  }

  const Environment& base_env_;
  size_t agent_idx_ = 0;
  const GridLocation* goal_ = nullptr;
  const Constraints* constraints_ = nullptr;
  int last_goal_constraint_ = -1;
  std::vector<Assignment> assignments_;
  size_t current_assignment_ = 0;
  size_t max_task_assignments_ = 0;
  size_t num_task_assignments_ = 0;
  int high_level_expanded_ = 0;
  int low_level_expanded_ = 0;
};

class SippEnvironment {
 public:
  SippEnvironment(const Environment& base_env, GridLocation goal,
                  const std::unordered_set<TimedEdge>* occupied_edges)
      : base_env_(base_env),
        goal_(goal),
        occupied_edges_(occupied_edges) {}

  float admissibleHeuristic(const GridLocation& state) {
    return static_cast<float>(std::abs(state.x - goal_.x) +
                              std::abs(state.y - goal_.y));
  }

  bool isSolution(const GridLocation& state) { return state == goal_; }

  GridLocation getLocation(const GridLocation& state) { return state; }

  void getNeighbors(
      const GridLocation& state,
      std::vector<libMultiRobotPlanning::Neighbor<GridLocation, Action, int>>&
          neighbors) {
    static const int kMoves[4][2] = {
        {0, 1}, {0, -1}, {-1, 0}, {1, 0}};
    static const Action kActions[4] = {
        Action::Up, Action::Down, Action::Left, Action::Right};

    neighbors.clear();
    for (int i = 0; i < 4; ++i) {
      GridLocation next(state.x + kMoves[i][0], state.y + kMoves[i][1]);
      if (base_env_.LocationVaild(next.x, next.y)) {
        neighbors.emplace_back(
            libMultiRobotPlanning::Neighbor<GridLocation, Action, int>(
                next, kActions[i], 1));
      }
    }
  }

  void onExpandNode(const GridLocation& /*state*/, int /*f_score*/,
                    int /*g_score*/) {}

  void onDiscover(const GridLocation& /*state*/, int /*f_score*/,
                  int /*g_score*/) {}

  bool isCommandValid(const GridLocation& from, const GridLocation& to,
                      const Action& /*action*/, int earliest_start_time,
                      int latest_start_time, int earliest_arrival_time,
                      int latest_arrival_time, int& arrival_time) {
    int candidate =
        std::max(earliest_arrival_time, earliest_start_time + 1);
    while (candidate <= latest_arrival_time &&
           candidate - 1 <= latest_start_time) {
      TimedEdge reverse(candidate - 1, to, from);
      if (occupied_edges_ == nullptr ||
          occupied_edges_->count(reverse) == 0u) {
        arrival_time = candidate;
        return true;
      }
      ++candidate;
    }
    return false;
  }

 private:
  const Environment& base_env_;
  GridLocation goal_;
  const std::unordered_set<TimedEdge>* occupied_edges_;
};

std::vector<std::unordered_set<GridLocation>> BuildPotentialGoals(
    const std::vector<Agent>& agents) {
  std::vector<std::unordered_set<GridLocation>> goals;
  goals.reserve(agents.size());
  for (const auto& agent : agents) {
    goals.emplace_back();
    if (!agent.potential_goals.empty()) {
      for (const auto& goal : agent.potential_goals) {
        goals.back().insert(ToGridLocation(goal));
      }
    }
    if (goals.back().empty()) {
      goals.back().insert(ToGridLocation(agent.goal));
    }
  }
  return goals;
}

void MergeIntervals(
    std::vector<libMultiRobotPlanning::SIPP<GridLocation, GridLocation, Action,
                                           int, SippEnvironment>::interval>*
        intervals) {
  if (intervals == nullptr || intervals->empty()) {
    return;
  }
  std::sort(intervals->begin(), intervals->end());
  size_t write = 0;
  for (size_t read = 1; read < intervals->size(); ++read) {
    if ((*intervals)[write].end == std::numeric_limits<int>::max() ||
        (*intervals)[read].start <= (*intervals)[write].end + 1) {
      (*intervals)[write].end =
          std::max((*intervals)[write].end, (*intervals)[read].end);
    } else {
      ++write;
      (*intervals)[write] = (*intervals)[read];
    }
  }
  intervals->erase(intervals->begin() + static_cast<std::ptrdiff_t>(write + 1),
                   intervals->end());
}

void AddPathOccupancy(
    const std::vector<Location>& path,
    std::map<GridLocation,
             std::vector<libMultiRobotPlanning::SIPP<
                 GridLocation, GridLocation, Action, int,
                 SippEnvironment>::interval>>* collision_intervals,
    std::unordered_set<TimedEdge>* occupied_edges) {
  if (path.empty()) {
    return;
  }

  size_t start_time = 0;
  GridLocation current = ToGridLocation(path[0]);
  for (size_t t = 1; t < path.size(); ++t) {
    GridLocation next = ToGridLocation(path[t]);
    if (next != current) {
      (*collision_intervals)[current].emplace_back(
          static_cast<int>(start_time), static_cast<int>(t) - 1);
      current = next;
      start_time = t;
    }
  }
  (*collision_intervals)[current].emplace_back(
      static_cast<int>(start_time), std::numeric_limits<int>::max());

  for (auto& item : *collision_intervals) {
    MergeIntervals(&item.second);
  }

  if (occupied_edges == nullptr) {
    return;
  }
  for (size_t t = 0; t + 1 < path.size(); ++t) {
    GridLocation from = ToGridLocation(path[t]);
    GridLocation to = ToGridLocation(path[t + 1]);
    if (from != to) {
      occupied_edges->insert(TimedEdge(static_cast<int>(t), from, to));
    }
  }
}

bool ConvertTimedPlans(const std::vector<TimedPlan>& plans,
                       std::vector<std::vector<Location>>* solution) {
  if (solution == nullptr) {
    return false;
  }
  solution->clear();
  solution->reserve(plans.size());
  for (const auto& plan : plans) {
    std::vector<Location> path = DensePathFromTimedPlan(plan);
    if (path.empty()) {
      return false;
    }
    solution->push_back(path);
  }
  return true;
}

class LibCBSAlgorithm : public BaseAlgorithm {
 public:
  LibCBSAlgorithm(const Environment& env, Options options)
      : env_(env), options_(options) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (HasDuplicateStarts(agents)) {
      std::cout << "Identical start states detected -> no solution!"
                << std::endl;
      return false;
    }

    MapfEnvironment mapf(env_, BuildGoals(agents));
    libMultiRobotPlanning::CBS<TimedState, Action, int, Conflict, Constraints,
                               MapfEnvironment>
        cbs(mapf);
    std::vector<TimedPlan> plans;
    if (!cbs.search(BuildStartStates(agents), plans)) {
      return false;
    }
    return ConvertTimedPlans(plans, solution);
  }

 private:
  const Environment& env_;
  Options options_;
};

class LibECBSAlgorithm : public BaseAlgorithm {
 public:
  LibECBSAlgorithm(const Environment& env, Options options)
      : env_(env), options_(options) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (HasDuplicateStarts(agents)) {
      std::cout << "Identical start states detected -> no solution!"
                << std::endl;
      return false;
    }

    MapfEnvironment mapf(env_, BuildGoals(agents));
    libMultiRobotPlanning::ECBS<TimedState, Action, int, Conflict, Constraints,
                                MapfEnvironment>
        ecbs(mapf, options_.suboptimality);
    std::vector<TimedPlan> plans;
    if (!ecbs.search(BuildStartStates(agents), plans)) {
      return false;
    }
    return ConvertTimedPlans(plans, solution);
  }

 private:
  const Environment& env_;
  Options options_;
};

class LibCBSTAAlgorithm : public BaseAlgorithm {
 public:
  LibCBSTAAlgorithm(const Environment& env, Options options)
      : env_(env), options_(options) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (HasDuplicateStarts(agents)) {
      std::cout << "Identical start states detected -> no solution!"
                << std::endl;
      return false;
    }

    const std::vector<TimedState> starts = BuildStartStates(agents);
    TaskAssignmentEnvironment mapf(env_, starts, BuildPotentialGoals(agents),
                                   options_.max_task_assignments);
    libMultiRobotPlanning::CBSTA<TimedState, Action, int, Conflict,
                                 Constraints, GridLocation,
                                 TaskAssignmentEnvironment>
        cbs_ta(mapf);
    std::vector<TimedPlan> plans;
    if (!cbs_ta.search(starts, plans)) {
      return false;
    }
    return ConvertTimedPlans(plans, solution);
  }

 private:
  const Environment& env_;
  Options options_;
};

class LibECBSTAAlgorithm : public BaseAlgorithm {
 public:
  LibECBSTAAlgorithm(const Environment& env, Options options)
      : env_(env), options_(options) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (HasDuplicateStarts(agents)) {
      std::cout << "Identical start states detected -> no solution!"
                << std::endl;
      return false;
    }

    const std::vector<TimedState> starts = BuildStartStates(agents);
    TaskAssignmentEnvironment mapf(env_, starts, BuildPotentialGoals(agents),
                                   options_.max_task_assignments);
    libMultiRobotPlanning::ECBSTA<TimedState, Action, int, Conflict,
                                  Constraints, GridLocation,
                                  TaskAssignmentEnvironment>
        ecbs_ta(mapf, options_.suboptimality);
    std::vector<TimedPlan> plans;
    if (!ecbs_ta.search(starts, plans)) {
      return false;
    }
    return ConvertTimedPlans(plans, solution);
  }

 private:
  const Environment& env_;
  Options options_;
};

class PrioritizedSIPPAlgorithm : public BaseAlgorithm {
 public:
  PrioritizedSIPPAlgorithm(const Environment& env, Options options)
      : env_(env), options_(options) {}

  bool Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) override {
    if (solution == nullptr) {
      return false;
    }
    if (HasDuplicateStarts(agents)) {
      std::cout << "Identical start states detected -> no solution!"
                << std::endl;
      return false;
    }

    using Sipp =
        libMultiRobotPlanning::SIPP<GridLocation, GridLocation, Action, int,
                                    SippEnvironment>;

    solution->clear();
    solution->reserve(agents.size());

    std::map<GridLocation, std::vector<Sipp::interval>> collision_intervals;
    std::unordered_set<TimedEdge> occupied_edges;

    for (const auto& agent : agents) {
      SippEnvironment sipp_env(env_, ToGridLocation(agent.goal),
                               &occupied_edges);
      Sipp sipp(sipp_env);
      for (const auto& item : collision_intervals) {
        sipp.setCollisionIntervals(item.first, item.second);
      }

      GridPlan plan;
      if (!sipp.search(ToGridLocation(agent.start), Action::Wait, plan)) {
        return false;
      }

      std::vector<Location> path = DensePathFromGridPlan(plan);
      if (path.empty()) {
        return false;
      }
      solution->push_back(path);
      AddPathOccupancy(path, &collision_intervals, &occupied_edges);
    }
    return true;
  }

 private:
  const Environment& env_;
  Options options_;
};

}  // namespace detail

std::shared_ptr<BaseAlgorithm> CreateLibCBS(const Environment& env,
                                            const Options& options) {
  return std::make_shared<detail::LibCBSAlgorithm>(env, options);
}

std::shared_ptr<BaseAlgorithm> CreateLibECBS(const Environment& env,
                                             const Options& options) {
  return std::make_shared<detail::LibECBSAlgorithm>(env, options);
}

std::shared_ptr<BaseAlgorithm> CreateLibCBSTA(const Environment& env,
                                              const Options& options) {
  return std::make_shared<detail::LibCBSTAAlgorithm>(env, options);
}

std::shared_ptr<BaseAlgorithm> CreateLibECBSTA(const Environment& env,
                                               const Options& options) {
  return std::make_shared<detail::LibECBSTAAlgorithm>(env, options);
}

std::shared_ptr<BaseAlgorithm> CreatePrioritizedSIPP(const Environment& env,
                                                    const Options& options) {
  return std::make_shared<detail::PrioritizedSIPPAlgorithm>(env, options);
}

}  // namespace libm_baselines
