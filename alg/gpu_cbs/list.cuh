#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
template <typename T>
class List { 
 public:
  List(int capacity) {
    CHECK(cudaMalloc(&data_, capacity*sizeof(T)));
    size_ = 0;
  }
  ~List() {
    cudaFree(data_);
  }
  __device__ int PushBack(int x) {
    int size = atomicAdd(&size_, 1);
    data_[size] = x;
    return size;
  }
  __device__ int GetSize() {
    return size_;
  }
    
  __device__ const T& GetData(int x) {
    return data_[x];
  }
  __device__ T* GetDataPtr(int x) {
    return &(data_[x]);
  }
  __device__ void SetData(int x, const T &y) {
    data_[x] = y;
  }
  __device__ void Clear() {
    size_ = 0;
  }
  __device__ void SetSize(int x) {
    size_ = x;
  }
  __device__ int AddSize(int add) {
    return atomicAdd(&size_, add);
  }
  __device__ void Copy(int from, int to) { 
    data_[to] = data_[from]; 
  }
  __device__ T* data() {return data_;}
  __device__ T& operator [](int id) {return data_[id];}

 private:
  int size_;
  T *data_;
};
};

