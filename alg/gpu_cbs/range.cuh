#pragma once
namespace gpu_cbs {
struct Range{
  Range() = default;
  __host__ __device__ Range(int l, int r):l(l), r(r) { }
  int l, r;
  __host__ __device__ int Length() const {if (l<0) return 0; else return r-l+1;}
};
}; 