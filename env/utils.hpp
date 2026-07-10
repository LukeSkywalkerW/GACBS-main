#ifndef ENV_UTILS_HPP_
#define ENV_UTILS_HPP_

#include <algorithm>
#include <boost/functional/hash.hpp>
#include <unordered_map>
#include <vector>

#include "../base/conflict.hpp"
#include "../base/ts_state.hpp"




struct VertexOcp {
  int time, x, y;
  VertexOcp() = default;
  VertexOcp(int time, int x, int y) : time(time), x(x), y(y) {}
  bool operator==(const VertexOcp& other) const {
    return time == other.time && x == other.x && y == other.y;
  }
};

namespace std {
template <>
struct hash<VertexOcp> {
  size_t operator()(const VertexOcp& c) const {
    size_t seed = 0;
    boost::hash_combine(seed, c.time);
    boost::hash_combine(seed, c.x);
    boost::hash_combine(seed, c.y);
    return seed;
  }
};
}  // namespace std

struct EdgeOcp {
  int time, x1, y1, x2, y2;
  EdgeOcp() = default;
  EdgeOcp(int time, int x1, int y1, int x2, int y2)
      : time(time), x1(x1), y1(y1), x2(x2), y2(y2) {}
  bool operator==(const EdgeOcp& other) const {
    return time == other.time && x1 == other.x1 && y1 == other.y1 &&
           x2 == other.x2 && y2 == other.y2;
  }
};

namespace std {
template <>
struct hash<EdgeOcp> {
  size_t operator()(const EdgeOcp& c) const {
    size_t seed = 0;
    boost::hash_combine(seed, c.time);
    boost::hash_combine(seed, c.x1);
    boost::hash_combine(seed, c.y1);
    boost::hash_combine(seed, c.x2);
    boost::hash_combine(seed, c.y2);
    return seed;
  }
};
}  // namespace std

class Utils {
 public:
  static int GetCost(const std::vector<Location>& sol) {
    return static_cast<int>(sol.size()) - 1;
  }

  static bool GetFirstConflict(
      const std::vector<std::vector<Location>>& solutions, Conflict* conflict) {
    std::unordered_map<VertexOcp, size_t> vertex_ocp_map;
    std::unordered_map<EdgeOcp, size_t> edge_ocp_map;
    size_t max_time = 0;
    for (size_t agent_id = 0; agent_id < solutions.size(); agent_id++) {
      max_time =
          std::max(max_time, solutions[agent_id].size());
    }
    for (size_t time = 0; time < max_time; time++) {
      for (size_t agent_id = 0; agent_id < solutions.size(); agent_id++) {
        // if (time >= solutions[agent_id].size()) continue;
        int id = std::min(static_cast<int>(time),
                          static_cast<int>(solutions[agent_id].size() - 1));
        auto& now_loc = solutions[agent_id][id];
        VertexOcp vertex_ocp = VertexOcp(time, now_loc.x, now_loc.y);
        auto iter = vertex_ocp_map.find(vertex_ocp);
        if (iter != vertex_ocp_map.end()) {
          conflict->time = time;
          conflict->agent1 = iter->second;
          conflict->agent2 = agent_id;
          conflict->type = Conflict::Vertex;
          conflict->x1 = now_loc.x;
          conflict->y1 = now_loc.y;
          return true;
        }
        vertex_ocp_map[vertex_ocp] = agent_id;

        if (time + 1 < solutions[agent_id].size()) {
          auto& next_loc = solutions[agent_id][time + 1];
          auto edge_ocp =
              EdgeOcp(time, now_loc.x, now_loc.y, next_loc.x, next_loc.y);
          auto iter = edge_ocp_map.find(edge_ocp);
          if (iter != edge_ocp_map.end()) {
            conflict->time = time;
            conflict->agent1 = agent_id;
            conflict->agent2 = iter->second;
            conflict->type = Conflict::Edge;
            conflict->x1 = now_loc.x;
            conflict->y1 = now_loc.y;
            conflict->x2 = next_loc.x;
            conflict->y2 = next_loc.y;
            return true;
          }
          auto tmp_edge_ocp =
              EdgeOcp(time, next_loc.x, next_loc.y, now_loc.x, now_loc.y);
          edge_ocp_map[tmp_edge_ocp] = agent_id;
        }
      }
    }
    return false;
  }
};
#endif  // ENV_UTILS_HPP_
