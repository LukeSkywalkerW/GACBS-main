#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
class TmpPathList { 
 public:
  TmpPathList(int block_num, int capacity) {
    CHECK(cudaMalloc(&data_, block_num * capacity*2*sizeof(int)));
    CHECK(cudaMalloc(&size_, block_num * sizeof(int)));
    CHECK(cudaMemset(size_ , 0, block_num * sizeof(int)));
    capacity_ = capacity;
  }
  ~TmpPathList() {
    cudaFree(size_);
    cudaFree(data_);
  }
  __device__ void PushBack(int b, int x, int y) {
    int size = atomicAdd(&(size_[b]), 1);
    data_[GetTotalID(b, size)*2] = x;
    data_[GetTotalID(b, size)*2+1] = y;
  }
  __device__ int GetSize(int b) {
    return size_[b];
  }
  __device__ int GetTotalID(int b, int id) {
    return b*capacity_+ id;
  }
  __device__ int GetX(int b,int id) {
    return data_[GetTotalID(b,id)*2];
  }
  __device__ int GetY(int b,int id) {
    return data_[GetTotalID(b,id)*2+1];
  }
  __device__ void SetSize(int b, int x) {
    size_[b] = x;
  }

 private:
  int* size_;
  int* data_;
  int capacity_;
};
};

