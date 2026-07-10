#pragma once

#include <vector>

#include "../base/agent.hpp"
#include "../base/location.hpp"

class BaseAlgorithm {
 public:
  virtual bool Search(const std::vector<Agent>& agents, std::vector<std::vector<Location>>* solution) = 0;
  virtual ~BaseAlgorithm() = default;
};
