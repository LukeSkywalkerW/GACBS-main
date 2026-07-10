#pragma once
#include "alg/gpu_cbs/ll_node.cuh"
#include <cuda_runtime.h>
namespace gpu_cbs {
class LLHashSet {
 public:

	LLHashSet(int block_num, int func_num, int hash_size) {
		CHECK(cudaMalloc(&hash_table_, block_num * func_num * hash_size * sizeof(int)));  // change
    
    func_num_ = func_num;
    hash_size_ = hash_size;

		int *param = new int[block_num * func_num*3];
    for (int i = 0; i<block_num * func_num*3; i++) {
      param[i] = 1+rand()%(hash_size-1);
    }
    CHECK(cudaMalloc(&param_, block_num*func_num*3*sizeof(int)));
		CHECK(cudaMemcpy(param_ , param, block_num*func_num*3*sizeof(int), cudaMemcpyHostToDevice));
    delete param;
	}
	
	~LLHashSet() {
    CHECK(cudaFree(hash_table_));
    CHECK(cudaFree(param_));		
	}
  __device__ int func_num() const { return func_num_;}
	__device__ int hash_size() const { return hash_size_;}
  __device__ int GetTotalID(int bid, int func_id, int hash_pos) {
    return (bid*func_num_+func_id)*hash_size_ + hash_pos;
  }
  
	__device__ int SetVal(int bid, int func_id, int hash_pos, int val) {
    return atomicExch(&(hash_table_[GetTotalID(bid, func_id, hash_pos)]), val);
  }
  __device__ int GetHashVal(int bid, int func_id, const LLNode &node) {
    int base = (bid* func_num_ + func_id)*3;
    int first = ((long long) node.t)*param_[base]%(hash_size_);
    int second = node.x*param_[base+1]%(hash_size_);
    int third = node.y*param_[base+2]%(hash_size_);
    int res = (first + second + third) %(hash_size_);
    return res;
  }
  __device__ int GetData(int bid, int func_id, int hash_pos) {
    return hash_table_[GetTotalID(bid, func_id, hash_pos)];
  }

 private:
	int *hash_table_;
	int func_num_;
	int hash_size_;
	int *param_;
};
};