#pragma once
#include "base/macro.cuh"
#include "cuda.h"

namespace gpu_cbs {
class VertexConstraintsPool {
 public:
  VertexConstraintsPool(int capacity) {
    capacity_ = capacity;
    size_ = 0;
    CHECK(cudaMalloc(&data_, capacity * 3 * sizeof(int)));
		CHECK(cudaMemset(data_, 0, capacity * 3 * sizeof(int)));
  }
  ~VertexConstraintsPool() {
    cudaFree(data_);
  }
  __device__ int AddSize(int add) {
    int original_size = atomicAdd(&size_, add);
    return original_size;
  }

  __device__ void SetData(int pos, int t, int x, int y) { 
    data_[pos*3+0] = x; 
    data_[pos*3+1] = y; 
    data_[pos*3+2] = t; 
  }
  __device__ void Copy(int from, int to) { 
    data_[to*3+0] = data_[from*3+0]; 
    data_[to*3+1] = data_[from*3+1]; 
    data_[to*3+2] = data_[from*3+2]; 
  }
  // __device__ void GetData(int pos, int *t, int *x, int *y) { 
  //   (*t) = data_[pos*3];
  //   (*x) = data_[pos*3+1];
  //   (*y) = data_[pos*3+2];
  // }

  __device__ int VCCmp(int t, int x, int y, int mid) const {
    int add = mid * 3;
    if (x > data_[add + 0]) return 1;
    if (x < data_[add + 0]) return -1;
    if (y > data_[add + 1]) return 1;
    if (y < data_[add + 1]) return -1;
    if (t > data_[add + 2]) return 1;
    if (t < data_[add + 2]) return -1;
    return 0;
  }

  __device__ bool IsVcRestricted(int l, int r, int t, int x, int y) const {
    if (l<0)
      return false;
    // for (int i = l; i<=r; i++) {
    //   printf("data[0] = (%d %d %d) vs (%d %d %d)\n", x, y, t, data_[i*3+0],data_[i*3+1],data_[i*3+2]);
    // }
    while (l <= r) {
      int mid = (l + r) / 2;
      int cmp = VCCmp(t, x, y, mid);
      // printf("cmp_debug1: %d %d\n",mid,cmp);
      if (cmp == 0) return true;
      if (cmp > 0)
        l = mid + 1;
      else
        r = mid - 1;
        
    }
    return false;
  }

  __device__ int FindLargeID(int l, int r, int t, int x, int y) const {
    if (l<0)
      return -1;
    // printf("large data[0] = (%d %d %d) vs (%d %d %d)\n", x, y, t, data_[l*3+0],data_[l*3+1],data_[l*3+2]);
    // printf("l = %d, r = %d\n", l, r);
    l = l - 1;
    r = r + 1;
    while (l + 1  < r) {
      int mid = (l + r) / 2;
      int cmp = VCCmp(t, x, y, mid);
      // printf("cmp_debug: %d %d\n",mid,cmp);
      if (cmp == 0) return -2;
      if (cmp > 0)
        l = mid;
      else
        r = mid;
        
    }
    // printf("here\n");
    return r;
  }

  __device__ bool IsStopRestricted(int _l, int _r, int t, int x, int y) const {
    if (_l<0)
      return false;
    int l = _l - 1;
    int r = _r + 1;
    while (l + 1  < r) {
      int mid = (l + r) / 2;
      int cmp = VCCmp(t, x, y, mid);
      if (cmp > 0)
        l = mid;
      else
        r = mid;
    }
    if (r<=_r) {
      int add = r*3;
      // printf("(%d %d %d) vs (%d %d %d)\n", data_[add+2], data_[add+0], data_[add+1], t, x, y);
      if ((data_[add+0]==x) && (data_[add+1]==y) && (data_[add+2]>=t)) return true;
    }
    return false;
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
