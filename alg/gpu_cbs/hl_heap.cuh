#pragma once
#include "alg/gpu_cbs/hl_node_pool.cuh"
#include <cuda_runtime.h>
#include <cuda.h>
namespace gpu_cbs {

class HLHeap {
 public:

	HLHeap(int capacity) {
		CHECK(cudaMalloc(&heap_, capacity * sizeof(int)));
		size_ = 0;
		capacity_ = capacity;
	}
	
	~HLHeap() {
		cudaFree(heap_);
	}
	
	__device__ void Clear() { size_ = 0;}
	
	__device__ bool Push(HLNodePool *node_pool, int node_id) {
		if (size_==capacity_)
			return false;
    size_++;
		heap_[size_] = node_id;
		int now = size_;
		while (now > 1 && (*node_pool)[heap_[now]].cost < (*node_pool)[heap_[now/2]].cost) {
			Swap(&(heap_[now]), &(heap_[now/2]));
			now /= 2;
		}
		return true;
	}
	
	__device__ int Pop(HLNodePool *node_pool) {
		if (size_== 0) {
			return -1;
		}
		int res = heap_[1];
		heap_[1] = heap_[size_];
		size_--;
		int now = 1;
		while (now*2 <= size_) {
			int smallest = now;
			for (int child:{ 2 * now, 2 * now+1}) {
				if (child <= size_ && (*node_pool)[heap_[child]].cost < (*node_pool)[heap_[smallest]].cost) {
					smallest = child;
				}
			}
			if (smallest == now) {
				break;
			}
			Swap(&(heap_[now]), &(heap_[smallest]));
			now = smallest;
		}
		return res;
	}
	

 private:
	__device__ static void Swap(int *x,  int *y) {
		int tmp = *x; *x = *y; *y = tmp;
	}

	int *heap_;
	int size_;
	int capacity_;
};
};