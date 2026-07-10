#pragma once
#include "alg/gpu_cbs/hl_node.cuh"
namespace gpu_cbs {
class HLNodePool {
public:
 HLNodePool(int capacity) {
   CHECK(cudaMalloc(&nodes_, capacity * sizeof(HLNode)));
   size_ = 0;
   capacity_ = capacity;
 }
 ~HLNodePool() {
  CHECK(cudaFree(nodes_));
 }
 __device__ HLNode& operator [](int id) {return nodes_[id];}
 __device__ const HLNode& GetData(int id) const { return nodes_[id]; }
 __device__ HLNode* GetDataPtr(int id) { return &(nodes_[id]); }
 __device__ int PushBack(const HLNode &node) {
  int size = atomicAdd(&size_, 1);
  nodes_[size] = node;
  return size;
 }
 __device__ void SetSize(int size) { size_ = size; }
 __device__ int GetSize() const {return size_; }
 __device__ int capacity() const {return capacity_; }
private:
 HLNode *nodes_;
 int size_;
 int capacity_;
};
};