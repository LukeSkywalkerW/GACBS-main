#pragma once
namespace gpu_cbs {
struct LLNode {
	__host__ __device__ LLNode() {};
	__host__ __device__ LLNode(int t, int x, int y,int f, int from_id, bool is_deleted): t(t), x(x), y(y), f(f), from_id(from_id), is_deleted(is_deleted) {}
	int t, x, y, f, from_id; 
	bool is_deleted;
  __device__ bool StateEq(const LLNode &node) const {
		return (node.t==t) && (node.x==x) && (node.y==y);
	}
};

};