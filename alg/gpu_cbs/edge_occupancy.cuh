#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
class EdgeOccupancy { 
 public:
  EdgeOccupancy(int dimb, int dimx, int dimy, int dimz) {
    CHECK(cudaMalloc(&data_, dimb*dimx*dimy*dimz*sizeof(int)));
    CHECK(cudaMemset(data_, 255, dimb*dimx*dimy*dimz*sizeof(int)));
    dimb_ = dimb;
    dimx_ = dimx;
    dimy_ = dimy;
    dimz_ = dimz;
  }
  ~EdgeOccupancy() {
    cudaFree(data_);
  }
  __device__ void SetData(int b, int x, int y, int z, const int &agent_id) {
    int id = GetID(b,x,y,z);
    data_[id] = agent_id;
  }
  __device__ int SetDataEx(int b, int x, int y, int z, const int &agent_id) {
    int id = GetID(b,x,y,z);
    return atomicExch(&data_[id], agent_id);
  }
  __device__ int GetID(int b,int x,int y,int z) {
    return ((b*dimx_+x)*dimy_+y)*dimz_+z;
  }
  int dimx() const {return dimx_;}
  int dimy() const {return dimy_;}
  int dimz() const {return dimz_;}
  
 private:
  int dimb_;
  int dimx_;
  int dimy_;
  int dimz_;
  int *data_;
};
};

