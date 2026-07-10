#pragma once
#include "cuda.h"

namespace gpu_cbs {
class EdgeConstraintsPool {
 public:
  EdgeConstraintsPool(int capacity) {
    capacity_ = capacity;
    size_ = 0;
    CHECK(cudaMalloc(&data_, capacity * 5 * sizeof(int)));
		CHECK(cudaMemset(data_, 0, capacity * 5 * sizeof(int)));
  }
  ~EdgeConstraintsPool() {
    cudaFree(data_);
  }
  __device__ int AddSize(int add) {
    int original_size = atomicAdd(&size_, add);
    return original_size;
  }

  __device__ void SetData(int pos, int t, int x1, int y1, int x2, int y2) { 
    data_[pos*5+0] = x1; 
    data_[pos*5+1] = y1; 
    data_[pos*5+2] = x2; 
    data_[pos*5+3] = y2; 
    data_[pos*5+4] = t; 
  }
  __device__ void Copy(int from, int to) { 
    data_[to*5+0] = data_[from*5+0]; 
    data_[to*5+1] = data_[from*5+1]; 
    data_[to*5+2] = data_[from*5+2]; 
    data_[to*5+3] = data_[from*5+3]; 
    data_[to*5+4] = data_[from*5+4]; 
  }

  __device__ int EcCmp(int t,int x_1,int y_1, int x_2, int y_2, int mid) const
  {
    int add = mid*5;
    if (x_1 > data_[add+0])  return 1;
    if (x_1 < data_[add+0])  return -1;
    if (y_1 > data_[add+1])  return 1;
    if (y_1 < data_[add+1])  return -1;
    if (x_2 > data_[add+2])  return 1;
    if (x_2 < data_[add+2])  return -1;
    if (y_2 > data_[add+3])  return 1;
    if (y_2 < data_[add+3])  return -1;
    if (t > data_[add+4])  return 1;
    if (t < data_[add+4])  return -1;
    return 0;
  }
  
  __device__ bool IsEcRestricted(int l, int r, int t,int x_1,int y_1, int x_2, int y_2) const {
   if (l < 0)
    return false;
   while (l<=r) {
     int mid = (l+r) /2;
     int cmp = EcCmp(t,x_1,y_1,x_2,y_2,mid);
     if (cmp==0) return true;
     if (cmp > 0) l = mid + 1;
     else r = mid - 1;
   }
   return false;
  }

  __device__ int FindLargeID(int l, int r, int t, int x_1, int y_1, int x_2, int y_2) const {
    if (l < 0)
      return -1;
    l = l - 1;
    r = r + 1;
    while (l + 1  < r) {
      int mid = (l + r) / 2;
      int cmp = EcCmp(t, x_1, y_1, x_2, y_2, mid);
      if (cmp == 0) return -2;
      if (cmp > 0)
        l = mid;
      else
        r = mid;
    }
    return r;
  }
  __device__ const int* data() const {return data_;}
  __device__ int size() const {return size_;}
  __device__ int capacity() const {return capacity_;}
 private:
  int size_;
  int capacity_;
  int *data_;
};
};  // namespace gpu_cbs
