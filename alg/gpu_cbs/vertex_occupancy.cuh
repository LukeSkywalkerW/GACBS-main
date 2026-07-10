#pragma once
#include "base/macro.cuh"

namespace gpu_cbs {
class VertexOccupancy { 
 public:
  VertexOccupancy(int block_num, int dimx, int dimy) {
    CHECK(cudaMalloc(&data_, block_num * dimx*dimy*sizeof(int)));
    CHECK(cudaMemset(data_, 255, block_num * dimx*dimy*sizeof(int)));
    dimx_ = dimx;
    dimy_ = dimy;
  }
  ~VertexOccupancy() {
    cudaFree(data_);
  }
  __device__ int SetDataEx(int b, int x, int y, const int &agent_id) {
    int id = GetID(b,x,y);
    return atomicExch(&data_[id], agent_id);
  }
  __device__ void SetData(int b, int x, int y, const int &agent_id) {
    int id = GetID(b,x,y);
    data_[id] = agent_id;
  }
  __device__ int GetID(int b,int x,int y) {
    return (b*dimx_+x)*dimy_+y;
  }
  int dimx() const {return dimx_;}
  int dimy() const {return dimy_;}
  
 private:
  int dimx_;
  int dimy_;
  int *data_;
};
};

