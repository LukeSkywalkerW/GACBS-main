#pragma once
#include "base/macro.cuh"
#include "base/agent.hpp"
namespace gpu_cbs {
class AgentList { 
 public:
  AgentList(const std::vector<Agent> agents) {
    size_ = agents.size();
    
    int* data = new int [4*size_];
    int now_id = 0;
    for (int i = 0 ; i < size_; i++) {
      data[now_id ++] =agents[i].start.x;
      data[now_id ++] =agents[i].start.y;
      data[now_id ++] =agents[i].goal.x;
      data[now_id ++] =agents[i].goal.y;
    }
    CHECK(cudaMalloc(&data_, 4*size_*sizeof(int)));
    CHECK(cudaMemcpy(data_, data, 4*size_*sizeof(int), cudaMemcpyHostToDevice)); 
  }
  ~AgentList() {
    cudaFree(data_);
  }
  __device__ int start_x(int x) {
    return data_[x*4];
  }
  __device__ int start_y(int x) {
    return data_[x*4+1];
  }
  __device__ int goal_x(int x) {
    return data_[x*4+2];
  }
  __device__ int goal_y(int x) {
    return data_[x*4+3];
  }
  __device__ int GetSize() { return size_;}
 private:
  int size_;
  int *data_;
};
};

