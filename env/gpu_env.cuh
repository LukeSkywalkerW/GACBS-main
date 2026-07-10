#pragma once

#include <cstdlib>
#include <vector>
#include <utility>
#include <cuda_runtime.h>
#include "base/macro.cuh"

class GPUEnv {
 public:
  GPUEnv(int dimx, int dimy, bool *is_obstacle) {
    dimx_ = dimx;
    dimy_ = dimy;
    CHECK(cudaMalloc(&is_obstacle_, dimx_ * dimy_ * sizeof(bool)));
    CHECK(cudaMemcpy(is_obstacle_, is_obstacle, dimx_ * dimy_ * sizeof(bool),
                     cudaMemcpyHostToDevice));
  }
  ~GPUEnv() {
    CHECK(cudaFree(is_obstacle_));
  }

  __device__ bool LocationVaild(const int& x, const int& y) const {
    return x >= 0 && x < dimx_ && y >= 0 && y < dimy_ &&
           !(is_obstacle_[GetID(x, y)]);
  }
  __device__ int GetID(int x, int y) const { return x * dimy_ + y; }

 private:
  int dimx_;
  int dimy_;
  bool* is_obstacle_;
};