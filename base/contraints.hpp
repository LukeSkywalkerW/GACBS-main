#pragma once

#include <list>
#include <memory>
#include <unordered_map>
#include <utility>
#include <vector>
#include <map>
#include <boost/functional/hash.hpp>
#include <boost/program_options.hpp>
#include "base/location.hpp"
#include "base/ts_state.hpp"
struct Constraints {
  Constraints() { Clear(); }
  // std::unordered_map<Location, std::list<VertexConstraint>>
  // vertex_constraints; std::unordered_map<std::pair<Location, Location>,
  // std::vector<EdgeConstraint>>
  //    edge_constraints;
  std::map<Location, std::vector<int>> vertex_constraints;
  std::map<std::pair<Location, Location>, std::vector<int>> edge_constraints;
  bool IsVcRestricted(const TSState& state) const {
    auto iter = vertex_constraints.find(state.GetLocation());
    if (iter == vertex_constraints.end()) return false;
    for (auto& t : iter->second) {
      if (t == state.time) {
        return true;
      }
    }
    return false;
  }
  void Clear() {
    vertex_constraints.clear();
    edge_constraints.clear();
  }
  void AddEdgeConstraint(int t, int x1, int y1, int x2, int y2) {
    Location a1(x1, y1);
    Location a2(x2, y2);
    auto& ec = edge_constraints[std::make_pair(a1, a2)];
    auto iter = ec.begin();
    while (iter != ec.end()) {
      if ((*iter) == t) return;
      if ((*iter) > t) break;
      iter++;
    }
    ec.insert(iter, t);
  }
  void AddVertexConstraint(int t, int x1, int y1) {
    Location a1(x1, y1);
    auto& vx = vertex_constraints[a1];
    auto iter = vx.begin();
    while (iter != vx.end()) {
      if ((*iter) == t) return;
      if ((*iter) > t) break;
      iter++;
    }
    vx.insert(iter, t);
  }

  void Add(const Constraints& other) {
    for (const auto& iter1 : other.vertex_constraints) {
      for (const auto& iter2 : iter1.second) {
        AddVertexConstraint(iter2, iter1.first.x, iter1.first.y);
      }
    }
    for (const auto& iter1 : other.edge_constraints) {
      for (const auto& iter2 : iter1.second) {
        AddEdgeConstraint(iter2, iter1.first.first.x, iter1.first.first.y,
                          iter1.first.second.x, iter1.first.second.y);
      }
    }
  }
  bool IsEcRestricted(const TSState& state, const TSState& next_state) const {
    auto iter = edge_constraints.find(
        std::make_pair(state.GetLocation(), next_state.GetLocation()));
    if (iter == edge_constraints.end()) return false;
    for (auto& t : iter->second) {
      if (t == state.time) {
        return true;
      }
    }
    return false;
  }
  bool IsStopRestricted(const TSState& state) const {
    auto iter = vertex_constraints.find(state.GetLocation());
    if (iter == vertex_constraints.end()) return false;
    if (iter->second.empty()) return false;
    if (state.time > iter->second.back()) return false;
    return true;
  }
  bool IsRestricted(const TSState& state, const TSState& next_state) const {
    if (IsVcRestricted(next_state)) return true;
    return IsEcRestricted(state, next_state);
  }
  bool Overlap(const Constraints& other) const {
    for (const auto& vc1 : other.vertex_constraints) {
      auto iter = vertex_constraints.find(vc1.first);
      if (iter == vertex_constraints.end()) continue;
      for (const auto& vc2 : vc1.second) {
        for (const auto& vc3 : iter->second) {
          if (vc3 == vc2) return true;
        }
      }
    }
    for (const auto& ec1 : other.edge_constraints) {
      auto iter = edge_constraints.find(ec1.first);
      if (iter == edge_constraints.end()) continue;
      for (const auto& ec2 : ec1.second) {
        for (const auto& ec3 : iter->second) {
          if (ec2 == ec3) return true;
        }
      }
    }
    return false;
  }
  friend std::ostream& operator<<(std::ostream& os, const Constraints& c) {
    for (const auto& iter1 : c.vertex_constraints) {
      for (const auto& iter2 : iter1.second) {
        os << "vc:(" << iter2 << "," << iter1.first.x << "," << iter1.first.y
           << ")" << std::endl;
      }
    }
    for (const auto& iter1 : c.edge_constraints) {
      for (const auto& iter2 : iter1.second) {
        os << "ec:(" << iter2 << ",(" << iter1.first.first << ","
           << iter1.first.second << ")" << std::endl;
      }
    }
    return os;
  }
};

typedef std::shared_ptr<Constraints> ConstraintsPtr;
