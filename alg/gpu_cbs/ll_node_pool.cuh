#pragma once
#include "alg/gpu_cbs/ll_node.cuh"
#include "cuda_runtime.h"
#include "cuda.h"
#include "base/macro.cuh"
namespace gpu_cbs {

class LLNodePool {
public:
  LLNodePool(int block_num, int capacity) {
   CHECK(cudaMalloc(&nodes_, block_num* capacity * sizeof(LLNode)));
   CHECK(cudaMalloc(&size_, block_num* sizeof(int)));
   CHECK(cudaMemset(size_,0, block_num* sizeof(int)));
   capacity_ = capacity;
 }
 LLNodePool() {
  CHECK(cudaFree(size_));
  CHECK(cudaFree(nodes_));
 }
 __device__ int GetID(int b,int x) { return b*capacity_+ x;}
 __device__ const LLNode& GetData(int b,int x) { return nodes_[GetID(b,x)]; }
 __device__ LLNode* GetDataPtr(int b,int x) { return &(nodes_[GetID(b,x)]); }
 __device__ void SetData(int b,int x, const LLNode &node) { nodes_[GetID(b,x)] = node; }
 __device__ void PushBack(int b, const LLNode &node) {
  int size = atomicAdd(&(size_[b]), 1);
  nodes_[GetID(b, size)] = node;
 }
 __device__ int GetSize(int b) const {return size_[b]; }
 __device__ void SetSize(int b, int x) const {size_[b] = x; }
 __device__ int capacity() const {return capacity_; }
private:
  LLNode *nodes_;
 int *size_;
 int capacity_;
};
};