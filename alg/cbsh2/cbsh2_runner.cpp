#include "alg/cbsh2/cbsh2_runner.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_set>

#ifndef Conflict
#define Conflict CBSH2RTCConflict
#endif
#include "CBS.h"
#undef Conflict

namespace cbsh2_runner {
namespace {

struct TempFiles {
  std::string base;
  std::string map;
  std::string agents;
  std::string paths;

  ~TempFiles() {
    if (!map.empty()) std::remove(map.c_str());
    if (!agents.empty()) std::remove(agents.c_str());
    if (!paths.empty()) std::remove(paths.c_str());
  }
};

std::string TempDirectory() {
  const char* temp = std::getenv("TEMP");
  if (temp == nullptr || temp[0] == '\0') temp = std::getenv("TMP");
  if (temp == nullptr || temp[0] == '\0') return ".";
  std::string path(temp);
  char last = path.empty() ? '\0' : path[path.size() - 1];
  if (last != '\\' && last != '/') path += "\\";
  return path;
}

TempFiles MakeTempFiles() {
  auto now = std::chrono::high_resolution_clock::now().time_since_epoch();
  long long ticks =
      std::chrono::duration_cast<std::chrono::nanoseconds>(now).count();
  TempFiles files;
  files.base = TempDirectory() + "gacbs_cbsh2_" + std::to_string(ticks);
  files.map = files.base + ".map";
  files.agents = files.base + ".agents";
  files.paths = files.base + ".paths";
  return files;
}

std::string CellKey(int x, int y) {
  return std::to_string(x) + "," + std::to_string(y);
}

bool WriteMapFile(const Problem& problem, const std::string& path,
                  std::string* error) {
  std::unordered_set<std::string> obstacles;
  for (const auto& obstacle : problem.obstacles) {
    obstacles.insert(CellKey(obstacle.x, obstacle.y));
  }

  std::ofstream out(path.c_str());
  if (!out.is_open()) {
    *error = "failed to create CBSH2 map file: " + path;
    return false;
  }

  out << problem.rows << "," << problem.cols << "\n";
  for (int x = 0; x < problem.rows; ++x) {
    for (int y = 0; y < problem.cols; ++y) {
      out << (obstacles.count(CellKey(x, y)) == 0 ? '.' : '@');
    }
    out << "\n";
  }
  return true;
}

bool WriteAgentFile(const Problem& problem, const std::string& path,
                    std::string* error) {
  std::ofstream out(path.c_str());
  if (!out.is_open()) {
    *error = "failed to create CBSH2 agents file: " + path;
    return false;
  }

  out << problem.agents.size() << "\n";
  for (const auto& agent : problem.agents) {
    out << agent.start.x << "," << agent.start.y << "," << agent.goal.x << ","
        << agent.goal.y << ",\n";
  }
  return true;
}

heuristics_type ParseHeuristics(const std::string& value) {
  if (value == "Zero" || value == "ZERO" || value == "zero") {
    return heuristics_type::ZERO;
  }
  if (value == "CG" || value == "cg") return heuristics_type::CG;
  if (value == "DG" || value == "dg") return heuristics_type::DG;
  return heuristics_type::WDG;
}

rectangle_strategy ParseRectangleReasoning(const std::string& value) {
  if (value == "None" || value == "none" || value == "NR") {
    return rectangle_strategy::NR;
  }
  if (value == "R") return rectangle_strategy::R;
  if (value == "RM") return rectangle_strategy::RM;
  if (value == "Disjoint" || value == "DR") return rectangle_strategy::DR;
  return rectangle_strategy::GR;
}

corridor_strategy ParseCorridorReasoning(const std::string& value) {
  if (value == "None" || value == "none" || value == "NC") {
    return corridor_strategy::NC;
  }
  if (value == "C") return corridor_strategy::C;
  if (value == "PC") return corridor_strategy::PC;
  if (value == "STC") return corridor_strategy::STC;
  if (value == "Disjoint" || value == "DC") return corridor_strategy::DC;
  return corridor_strategy::GC;
}

bool ParsePoint(const std::string& line, size_t* pos, Point* point) {
  size_t open = line.find('(', *pos);
  if (open == std::string::npos) return false;
  size_t comma = line.find(',', open + 1);
  if (comma == std::string::npos) return false;
  size_t close = line.find(')', comma + 1);
  if (close == std::string::npos) return false;

  point->x = std::stoi(line.substr(open + 1, comma - open - 1));
  point->y = std::stoi(line.substr(comma + 1, close - comma - 1));
  *pos = close + 1;
  return true;
}

bool ParsePathsFile(const std::string& path, size_t agent_count,
                    std::vector<std::vector<Point>>* paths,
                    std::string* error) {
  std::ifstream in(path.c_str());
  if (!in.is_open()) {
    *error = "failed to read CBSH2 path file: " + path;
    return false;
  }

  paths->assign(agent_count, std::vector<Point>());
  std::string line;
  size_t parsed_agents = 0;
  while (std::getline(in, line)) {
    size_t agent_pos = line.find("Agent ");
    size_t colon = line.find(':');
    if (agent_pos == std::string::npos || colon == std::string::npos) {
      continue;
    }

    int agent = std::stoi(line.substr(agent_pos + 6, colon - agent_pos - 6));
    if (agent < 0 || static_cast<size_t>(agent) >= agent_count) {
      *error = "CBSH2 produced an out-of-range agent id";
      return false;
    }

    size_t pos = colon + 1;
    Point point;
    while (ParsePoint(line, &pos, &point)) {
      (*paths)[agent].push_back(point);
    }
    ++parsed_agents;
  }

  if (parsed_agents != agent_count) {
    *error = "CBSH2 path file does not contain every agent";
    return false;
  }
  for (size_t i = 0; i < paths->size(); ++i) {
    if ((*paths)[i].empty()) {
      *error = "CBSH2 produced an empty path";
      return false;
    }
  }
  return true;
}

void ConfigureSolver(CBS* cbs, const Options& options) {
  cbs->setPrioritizeConflicts(options.prioritize_conflicts);
  cbs->setDisjointSplitting(options.disjoint_splitting);
  cbs->setBypass(options.bypass);
  cbs->setRectangleReasoning(ParseRectangleReasoning(options.rectangle_reasoning));
  cbs->setCorridorReasoning(ParseCorridorReasoning(options.corridor_reasoning));
  cbs->setHeuristicType(ParseHeuristics(options.heuristics));
  cbs->setTargetReasoning(options.target_reasoning);
  cbs->setMutexReasoning(options.mutex_reasoning);
  cbs->setSavingStats(false);
  cbs->setNodeLimit(options.node_limit);
}

bool ValidateProblem(const Problem& problem, std::string* error) {
  if (problem.rows <= 0 || problem.cols <= 0) {
    *error = "CBSH2 requires positive map dimensions";
    return false;
  }
  if (problem.agents.empty()) {
    *error = "CBSH2 requires at least one agent";
    return false;
  }
  return true;
}

}  // namespace

Options MakeRtcOptions() {
  Options options;
  return options;
}

Options MakeRtcSippOptions() {
  Options options = MakeRtcOptions();
  options.use_sipp = true;
  return options;
}

Options MakeBasicCbsOptions() {
  Options options;
  options.use_sipp = false;
  options.prioritize_conflicts = false;
  options.bypass = false;
  options.disjoint_splitting = false;
  options.mutex_reasoning = false;
  options.target_reasoning = false;
  options.heuristics = "Zero";
  options.rectangle_reasoning = "None";
  options.corridor_reasoning = "None";
  return options;
}

Result RunCBSH2(const Problem& problem, const Options& options) {
  Result result;
  std::string error;
  if (!ValidateProblem(problem, &error)) {
    result.error = error;
    return result;
  }

  TempFiles temp = MakeTempFiles();
  if (!WriteMapFile(problem, temp.map, &error) ||
      !WriteAgentFile(problem, temp.agents, &error)) {
    result.error = error;
    return result;
  }

  Instance instance(temp.map, temp.agents, static_cast<int>(problem.agents.size()));
  CBS cbs(instance, options.use_sipp, options.screen);
  ConfigureSolver(&cbs, options);

  double runtime = 0.0;
  int min_f_val = 0;
  int runs = std::max(1, options.restarts);
  for (int i = 0; i < runs; ++i) {
    cbs.clear();
    cbs.solve(options.time_limit, min_f_val);
    runtime += cbs.runtime;
    if (cbs.solution_found) {
      break;
    }
    min_f_val = static_cast<int>(cbs.min_f_val);
    cbs.randomRoot = true;
  }
  cbs.runtime = runtime;

  result.success = cbs.solution_found;
  result.cost = cbs.solution_cost;
  result.runtime = cbs.runtime;
  if (!result.success) {
    result.error = "CBSH2 did not find a solution within its limit";
    cbs.clearSearchEngines();
    return result;
  }

  cbs.savePaths(temp.paths);
  cbs.clearSearchEngines();

  if (!ParsePathsFile(temp.paths, problem.agents.size(), &result.paths, &error)) {
    result.success = false;
    result.error = error;
  }
  return result;
}

}  // namespace cbsh2_runner
