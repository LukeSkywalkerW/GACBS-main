#pragma once

#include <string>
#include <vector>

namespace cbsh2_runner {

struct Point {
  Point() = default;
  Point(int x_in, int y_in) : x(x_in), y(y_in) {}
  int x = 0;
  int y = 0;
};

struct Agent {
  Point start;
  Point goal;
};

struct Problem {
  int rows = 0;
  int cols = 0;
  std::vector<Point> obstacles;
  std::vector<Agent> agents;
};

struct Options {
  bool use_sipp = false;
  bool prioritize_conflicts = true;
  bool bypass = true;
  bool disjoint_splitting = false;
  bool mutex_reasoning = false;
  bool target_reasoning = true;
  std::string heuristics = "WDG";
  std::string rectangle_reasoning = "GR";
  std::string corridor_reasoning = "GC";
  double time_limit = 60.0;
  int node_limit = 1073741823;
  int screen = 0;
  int restarts = 1;
};

struct Result {
  bool success = false;
  int cost = -1;
  double runtime = 0.0;
  std::string error;
  std::vector<std::vector<Point>> paths;
};

Result RunCBSH2(const Problem& problem, const Options& options);

Options MakeRtcOptions();
Options MakeRtcSippOptions();
Options MakeBasicCbsOptions();

}  // namespace cbsh2_runner
