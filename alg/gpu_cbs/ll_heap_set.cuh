#pragma once
#include <cuda_runtime.h>
#include <cuda.h>
namespace gpu_cbs {

class LLHeapSet {
 public:

	LLHeapSet(int block_num, int heap_num, int capacity) {
		CHECK(cudaMalloc(&heap_, block_num * heap_num * capacity * sizeof(int)));

		CHECK(cudaMalloc(&size_, block_num * heap_num * sizeof(int)));
		CHECK(cudaMemset(size_, 0, block_num * heap_num * sizeof(int)));
	
		CHECK(cudaMalloc(&non_empty_heap_num_, block_num * sizeof(int)));
		CHECK(cudaMemset(non_empty_heap_num_ , 0, sizeof(int)));

		heap_num_ = heap_num;
		capacity_ = capacity;
	}
	
	~LLHeapSet() {
		cudaFree(heap_);
		cudaFree(size_);
		cudaFree(non_empty_heap_num_);
	}
	__device__ int heap_num() { return heap_num_;}
	__device__ int non_empty_heap_num(int bid) { return non_empty_heap_num_[bid];}
	__device__ int ClearNonEmptyHeapNum(int bid) { non_empty_heap_num_[bid] = 0;}
	__device__ void Clear(int bid, int heap_id) {
		size_[GetTotalHeapID(bid, heap_id)] = 0;
	}
	
	__device__ int GetTotalHeapID(int bid, int heap_id) {
		return bid*heap_num_+heap_id;
	}

	__device__ int GetTotalNodeID(int bid, int heap_id, int node_id) {
		return (bid*heap_num_+heap_id)*capacity_ + node_id;
	}

	__device__ bool Push(LLNodePool *node_pool, int bid, int heap_id, int node_id) {
		int total_heap_id = GetTotalHeapID(bid,heap_id);
		if (size_[total_heap_id]==capacity_)
			return false;
		if (size_[total_heap_id] == 0) {
			atomicAdd(&(non_empty_heap_num_[bid]), 1);
		}
		int base = GetTotalNodeID(bid, heap_id, 0);
    size_[total_heap_id]++;
		int now = size_[total_heap_id];
		heap_[base+now] = node_id;
		
		while (now > 1 && node_pool->GetData(bid, heap_[base+now]).f < node_pool->GetData(bid, heap_[base+now/2]).f) {
			Swap(&(heap_[base+now]), &(heap_[base+now/2]));
			now /= 2;
		}
		return true;
	}
	
	__device__ int Pop(LLNodePool *node_pool, int bid, int heap_id) {
		int total_heap_id = GetTotalHeapID(bid,heap_id);
		if (size_[total_heap_id]==0)
			return -1;
		if (size_[total_heap_id]==1) {
			atomicAdd(&(non_empty_heap_num_[bid]), -1);
		}
		int base = GetTotalNodeID(bid, heap_id, 0);
		int res = heap_[base+1];
		heap_[base+1] = heap_[base+size_[total_heap_id]];
		size_[total_heap_id]--;
    int size = size_[total_heap_id];
		int now = 1;
		while (now*2 <= size) {
			int smallest = now;
			for (int child:{ 2 * now, 2 * now+1}) {
				if (child <= size && node_pool->GetData(bid, heap_[base+child]).f <node_pool->GetData(bid, heap_[base+smallest]).f) {
					smallest = child;
				}
			}
			if (smallest == now) {
				break;
			}
			Swap(&(heap_[base+now]), &(heap_[base+smallest]));
			now = smallest;
		}
		return res;
	}
	

 private:
	__device__ static void Swap(int *x,  int *y) {
		int tmp = *x; *x = *y; *y = tmp;
	}

	int * heap_;
	int *size_;
	int capacity_;
	int heap_num_;
	int* non_empty_heap_num_;
};
};