#pragma once
#include "alg/gpu_cbs/ll_node.cuh"
#include <cuda_runtime.h>
#include <cuda.h>
#include "base/macro.cuh"

namespace gpu_cbs {

class PathPool {
public:
  PathPool(int capacity) {
   CHECK(cudaMalloc(&data_, capacity * 2 * sizeof(int)));
   size_ = 0;
   capacity_ = capacity;
 }
 ~PathPool() {
  cudaFree(data_);
}
 __device__ int GetX(int id) { return data_[id*2]; }
 __device__ int GetY(int id) { return data_[id*2+1]; }
 __device__ void SetData(int id, int x,int y) { data_[id*2] = x; data_[id*2+1] = y; }
 
 __device__ int AddSize(int add) {
  int size = atomicAdd(&size_, add);
  return size;
 }

 __device__ int capacity() const {return capacity_; }
private:
 int *data_;
 int size_;
 int capacity_;
};
};