#pragma once

#include "alg/gpu_cbs/ll_node_pool.cuh"
#include <cuda_runtime.h>

namespace gpu_cbs {
class LLExpandList { 
 public:
  LLExpandList(int block_num, int list_num, int capacity) {
    CHECK(cudaMalloc(&data_, block_num * list_num * capacity * sizeof(LLNode)));
    CHECK(cudaMalloc(&size_, block_num * list_num * sizeof(int)));
    CHECK(cudaMemset(size_, 0, block_num * list_num * sizeof(int)));
    capacity_ = capacity;
    list_num_ = list_num;
  }
  ~LLExpandList() {
    cudaFree(data_);
    cudaFree(size_);
  }
  __device__ int GetTotalListID(int bid, int list_id) const {
    return bid * list_num_ + list_id;
  }
  __device__ int GetTotalID(int bid, int list_id, int x) const {
    return GetTotalListID(bid, list_id)*capacity_+x;
  }
  __device__ void PushBack(int bid, int list_id, const LLNode &x) {
    int total_list_id = GetTotalListID(bid, list_id);
    int size = atomicAdd(&(size_[total_list_id]), 1);
    data_[GetTotalID(bid, list_id, size)] = x;
  }
  __device__ int GetSize(int bid, int list_id) {
    return size_[GetTotalListID(bid, list_id)];
  }
  __device__ const LLNode& GetData(int bid, int list_id, int x) const {
    return data_[GetTotalID(bid, list_id, x)];
  }
  
  __device__ void Clear(int bid, int list_id) {
    size_[GetTotalListID(bid,list_id)] = 0;
  }
 private:
  int *size_;
  LLNode *data_;
  int capacity_;
  int list_num_;
};
};

