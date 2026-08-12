#pragma once

#include <algorithm>
#include <vector>

#include "base/macro.cuh"

namespace gpu_cbs {

// Static, map-level topology shared by every CT node. A corridor consists of
// a maximal chain of degree-two free cells between two non-degree-two cells.
// Endpoints are stored per corridor; only interior cells have a unique
// cell-to-corridor entry because an endpoint can belong to several corridors.
class CorridorTopology {
 public:
  CorridorTopology(int dimx, int dimy, const bool* is_obstacle)
      : dimx_(dimx), dimy_(dimy), cell_count_(dimx * dimy),
        corridor_count_(0), interior_cell_count_(0), max_length_(0),
        cell_to_corridor_(nullptr), cell_to_position_(nullptr),
        endpoint_a_(nullptr), endpoint_b_(nullptr), length_(nullptr) {
    std::vector<int> degree(cell_count_, -1);
    std::vector<int> cell_to_corridor(cell_count_, -1);
    std::vector<int> cell_to_position(cell_count_, -1);
    for (int x = 0; x < dimx_; ++x) {
      for (int y = 0; y < dimy_; ++y) {
        const int cell = CellId(x, y);
        if (is_obstacle[cell]) continue;
        degree[cell] = FreeNeighborCount(x, y, is_obstacle);
      }
    }

    std::vector<int> endpoint_a;
    std::vector<int> endpoint_b;
    std::vector<int> length;
    for (int start = 0; start < cell_count_; ++start) {
      if (degree[start] < 0 || degree[start] == 2) continue;
      const int start_x = start / dimy_;
      const int start_y = start % dimy_;
      for (int direction = 0; direction < 4; ++direction) {
        const int next_x = start_x + kDirectionX[direction];
        const int next_y = start_y + kDirectionY[direction];
        if (!IsFree(next_x, next_y, is_obstacle)) continue;
        const int first = CellId(next_x, next_y);
        if (degree[first] != 2 || cell_to_corridor[first] >= 0) continue;

        std::vector<int> interior;
        int previous = start;
        int current = first;
        bool valid = true;
        while (degree[current] == 2) {
          if (cell_to_corridor[current] >= 0) {
            valid = false;
            break;
          }
          interior.push_back(current);
          const int following = NextCell(current, previous, is_obstacle);
          if (following < 0) {
            valid = false;
            break;
          }
          previous = current;
          current = following;
        }
        if (!valid || current == start || degree[current] < 0 ||
            interior.empty()) {
          continue;
        }

        const int corridor_id = static_cast<int>(endpoint_a.size());
        for (int position = 0;
             position < static_cast<int>(interior.size()); ++position) {
          const int interior_cell = interior[position];
          cell_to_corridor[interior_cell] = corridor_id;
          // Endpoint A is position 0, interior cells are 1..length-1,
          // and endpoint B is position length.
          cell_to_position[interior_cell] = position + 1;
        }
        endpoint_a.push_back(start);
        endpoint_b.push_back(current);
        length.push_back(static_cast<int>(interior.size()) + 1);
      }
    }

    corridor_count_ = static_cast<int>(endpoint_a.size());
    interior_cell_count_ = static_cast<int>(
        std::count_if(cell_to_corridor.begin(), cell_to_corridor.end(),
                      [](int corridor_id) { return corridor_id >= 0; }));
    for (const int corridor_length : length) {
      max_length_ = std::max(max_length_, corridor_length);
    }

    CHECK(cudaMalloc(&cell_to_corridor_, cell_count_ * sizeof(int)));
    CHECK(cudaMemcpy(cell_to_corridor_, cell_to_corridor.data(),
                     cell_count_ * sizeof(int), cudaMemcpyHostToDevice));
    CHECK(cudaMalloc(&cell_to_position_, cell_count_ * sizeof(int)));
    CHECK(cudaMemcpy(cell_to_position_, cell_to_position.data(),
                     cell_count_ * sizeof(int), cudaMemcpyHostToDevice));
    const int allocation_count = std::max(1, corridor_count_);
    CHECK(cudaMalloc(&endpoint_a_, allocation_count * sizeof(int)));
    CHECK(cudaMalloc(&endpoint_b_, allocation_count * sizeof(int)));
    CHECK(cudaMalloc(&length_, allocation_count * sizeof(int)));
    if (corridor_count_ > 0) {
      CHECK(cudaMemcpy(endpoint_a_, endpoint_a.data(),
                       corridor_count_ * sizeof(int),
                       cudaMemcpyHostToDevice));
      CHECK(cudaMemcpy(endpoint_b_, endpoint_b.data(),
                       corridor_count_ * sizeof(int),
                       cudaMemcpyHostToDevice));
      CHECK(cudaMemcpy(length_, length.data(), corridor_count_ * sizeof(int),
                       cudaMemcpyHostToDevice));
    }
  }

  ~CorridorTopology() {
    cudaFree(cell_to_corridor_);
    cudaFree(cell_to_position_);
    cudaFree(endpoint_a_);
    cudaFree(endpoint_b_);
    cudaFree(length_);
  }

  CorridorTopology(const CorridorTopology&) = delete;
  CorridorTopology& operator=(const CorridorTopology&) = delete;

  __host__ __device__ int corridor_count() const { return corridor_count_; }
  __host__ __device__ int interior_cell_count() const {
    return interior_cell_count_;
  }
  __host__ __device__ int max_length() const { return max_length_; }

  __device__ int CorridorId(int x, int y) const {
    if (x < 0 || x >= dimx_ || y < 0 || y >= dimy_) return -1;
    return cell_to_corridor_[CellId(x, y)];
  }
  __device__ int EndpointA(int corridor_id) const {
    return corridor_id < 0 || corridor_id >= corridor_count_ ? -1
                                                               : endpoint_a_[corridor_id];
  }
  __device__ int EndpointB(int corridor_id) const {
    return corridor_id < 0 || corridor_id >= corridor_count_ ? -1
                                                               : endpoint_b_[corridor_id];
  }
  __device__ int Length(int corridor_id) const {
    return corridor_id < 0 || corridor_id >= corridor_count_ ? 0
                                                               : length_[corridor_id];
  }
  __device__ int Position(int corridor_id, int x, int y) const {
    if (corridor_id < 0 || corridor_id >= corridor_count_ ||
        x < 0 || x >= dimx_ || y < 0 || y >= dimy_) {
      return -1;
    }
    const int cell = CellId(x, y);
    if (cell == endpoint_a_[corridor_id]) return 0;
    if (cell == endpoint_b_[corridor_id]) return length_[corridor_id];
    return cell_to_corridor_[cell] == corridor_id
               ? cell_to_position_[cell]
               : -1;
  }
  __device__ int CellX(int cell_id) const {
    return cell_id < 0 ? -1 : cell_id / dimy_;
  }
  __device__ int CellY(int cell_id) const {
    return cell_id < 0 ? -1 : cell_id % dimy_;
  }

 private:
  static constexpr int kDirectionX[4] = {1, 0, 0, -1};
  static constexpr int kDirectionY[4] = {0, 1, -1, 0};

  __host__ __device__ int CellId(int x, int y) const { return x * dimy_ + y; }
  bool IsFree(int x, int y, const bool* is_obstacle) const {
    return x >= 0 && x < dimx_ && y >= 0 && y < dimy_ &&
           !is_obstacle[CellId(x, y)];
  }
  int FreeNeighborCount(int x, int y, const bool* is_obstacle) const {
    int count = 0;
    for (int direction = 0; direction < 4; ++direction) {
      count += IsFree(x + kDirectionX[direction], y + kDirectionY[direction],
                      is_obstacle)
                   ? 1
                   : 0;
    }
    return count;
  }
  int NextCell(int current, int previous, const bool* is_obstacle) const {
    const int x = current / dimy_;
    const int y = current % dimy_;
    for (int direction = 0; direction < 4; ++direction) {
      const int next_x = x + kDirectionX[direction];
      const int next_y = y + kDirectionY[direction];
      if (!IsFree(next_x, next_y, is_obstacle)) continue;
      const int next = CellId(next_x, next_y);
      if (next != previous) return next;
    }
    return -1;
  }

  int dimx_;
  int dimy_;
  int cell_count_;
  int corridor_count_;
  int interior_cell_count_;
  int max_length_;
  int* cell_to_corridor_;
  int* cell_to_position_;
  int* endpoint_a_;
  int* endpoint_b_;
  int* length_;
};

}  // namespace gpu_cbs
