#pragma once
#include <iostream>
#include <string>
#include <vector>

#include "location.hpp"
#include "ts_state.hpp"
struct Agent {
  std::string agent_name;
  int id;
  Location start;
  Location goal;
  std::vector<Location> potential_goals;
  Agent() = default;
  Agent(const std::string& agent_name, const int& id, const Location& start,
        const Location& goal)
      : agent_name(agent_name),
        id(id),
        start(start.x, start.y),
        goal(goal.x, goal.y),
        potential_goals(1, Location(goal.x, goal.y)) {}
  friend std::ostream& operator<<(std::ostream& os, const Agent& s) {
    os << s.agent_name << ": " << s.start << " " << s.goal;
    return os;
    // return os << "(" << s.x << "," << s.y << ")";
  }
};
