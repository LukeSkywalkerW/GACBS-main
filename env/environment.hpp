#ifndef ENV_ENVIRONMENT_HPP_
#define ENV_ENVIRONMENT_HPP_


#include <cstdlib>
#include <vector>
#include <utility>
#include "../base/conflict.hpp"
#include "../base/location.hpp"
class Environment {
 public:
  Environment(size_t dimx, size_t dimy, std::vector<Location> obstacles)
      : dimx_(dimx), dimy_(dimy) {
    is_obstacle_ = new bool[dimx * dimy];
    for (size_t i = 0; i < dimx * dimy; i++) is_obstacle_[i] = false;
    for (auto& obstacle : obstacles) {
      is_obstacle_[GetID(obstacle.x, obstacle.y)] = true;
    }
  }
  ~Environment() {
    delete is_obstacle_;
  }
  Environment(const Environment&) = delete;
  Environment& operator=(const Environment&) = delete;

  bool LocationVaild(const Location& l) const {
    return LocationVaild(l.x, l.y);
  }
  bool LocationVaild(const int& x, const int& y) const {
    return x >= 0 && x < dimx_ && y >= 0 && y < dimy_ &&
           !(is_obstacle_[GetID(x, y)]);
  }
  int GetID(int x, int y) const { return x * dimy_ + y; }
  bool* is_obstacle() const { return is_obstacle_; }
  int dimx() const {return dimx_;}
  int dimy() const {return dimy_;}

 private:
  int dimx_;
  int dimy_;
  bool* is_obstacle_;
};

#endif  // ENV_ENVIRONMENT_HPP_
