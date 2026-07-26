#pragma once

#include "base/macro.cuh"
#include "cuda.h"

namespace gpu_cbs {

// A compact range constraint for corridor reasoning:
//   <corridor_id, entry_x, entry_y, [time_begin, time_end]>
// It forbids an agent from occupying the selected corridor entrance during
// the inclusive time interval. Agent ownership is represented by the
// per-agent Range stored in ConstraintRange.
class CorridorConstraintsPool {
 public:
  CorridorConstraintsPool(int capacity)
      : size_(0), capacity_(capacity), data_(nullptr) {
    CHECK(cudaMalloc(&data_, capacity * kFieldCount * sizeof(int)));
    CHECK(cudaMemset(data_, 0, capacity * kFieldCount * sizeof(int)));
  }

  ~CorridorConstraintsPool() { cudaFree(data_); }

  __device__ int AddSize(int add) { return atomicAdd(&size_, add); }
  __device__ void SetSize(int size) { size_ = size; }

  __device__ void SetData(int pos, int corridor_id, int entry_x, int entry_y,
                          int time_begin, int time_end) {
    const int base = pos * kFieldCount;
    data_[base + kEntryX] = entry_x;
    data_[base + kEntryY] = entry_y;
    data_[base + kTimeBegin] = time_begin;
    data_[base + kTimeEnd] = time_end;
    data_[base + kCorridorId] = corridor_id;
  }

  __device__ void Copy(int from, int to) {
    const int from_base = from * kFieldCount;
    const int to_base = to * kFieldCount;
    for (int field = 0; field < kFieldCount; ++field) {
      data_[to_base + field] = data_[from_base + field];
    }
  }

  // Full ordering used when a new macro constraint is inserted into an
  // agent's immutable, sorted range.
  __device__ int ConstraintCmp(int corridor_id, int entry_x, int entry_y,
                               int time_begin, int time_end, int pos) const {
    const int base = pos * kFieldCount;
    if (entry_x != data_[base + kEntryX]) {
      return entry_x > data_[base + kEntryX] ? 1 : -1;
    }
    if (entry_y != data_[base + kEntryY]) {
      return entry_y > data_[base + kEntryY] ? 1 : -1;
    }
    if (time_begin != data_[base + kTimeBegin]) {
      return time_begin > data_[base + kTimeBegin] ? 1 : -1;
    }
    if (time_end != data_[base + kTimeEnd]) {
      return time_end > data_[base + kTimeEnd] ? 1 : -1;
    }
    if (corridor_id != data_[base + kCorridorId]) {
      return corridor_id > data_[base + kCorridorId] ? 1 : -1;
    }
    return 0;
  }

  __device__ int FindLargeID(int l, int r, int corridor_id, int entry_x,
                             int entry_y, int time_begin,
                             int time_end) const {
    if (l < 0) return -1;
    int left = l - 1;
    int right = r + 1;
    while (left + 1 < right) {
      const int mid = (left + right) / 2;
      const int cmp = ConstraintCmp(corridor_id, entry_x, entry_y,
                                    time_begin, time_end, mid);
      if (cmp == 0) return -2;
      if (cmp > 0) {
        left = mid;
      } else {
        right = mid;
      }
    }
    return right;
  }

  __device__ bool IsRestricted(int l, int r, int time, int x, int y) const {
    int pos = FindFirstEntry(l, r, x, y);
    if (pos < 0) return false;
    for (; pos <= r; ++pos) {
      const int base = pos * kFieldCount;
      if (data_[base + kEntryX] != x || data_[base + kEntryY] != y) break;
      if (time < data_[base + kTimeBegin]) return false;
      if (time <= data_[base + kTimeEnd]) return true;
    }
    return false;
  }

  // A path that stops at an entrance at time t remains there forever. It is
  // therefore invalid when any matching interval ends at or after t.
  __device__ bool IsStopRestricted(int l, int r, int time, int x,
                                   int y) const {
    int pos = FindFirstEntry(l, r, x, y);
    if (pos < 0) return false;
    for (; pos <= r; ++pos) {
      const int base = pos * kFieldCount;
      if (data_[base + kEntryX] != x || data_[base + kEntryY] != y) break;
      if (data_[base + kTimeEnd] >= time) return true;
    }
    return false;
  }

  __device__ const int* data() const { return data_; }
  __device__ int size() const { return size_; }
  __device__ int capacity() const { return capacity_; }

 private:
  enum Field {
    kEntryX = 0,
    kEntryY = 1,
    kTimeBegin = 2,
    kTimeEnd = 3,
    kCorridorId = 4,
    kFieldCount = 5,
  };

  __device__ int FindFirstEntry(int l, int r, int x, int y) const {
    if (l < 0) return -1;
    int left = l;
    int right = r + 1;
    while (left < right) {
      const int mid = left + (right - left) / 2;
      const int base = mid * kFieldCount;
      const bool before =
          data_[base + kEntryX] < x ||
          (data_[base + kEntryX] == x && data_[base + kEntryY] < y);
      if (before) {
        left = mid + 1;
      } else {
        right = mid;
      }
    }
    if (left > r) return -1;
    const int base = left * kFieldCount;
    return data_[base + kEntryX] == x && data_[base + kEntryY] == y
               ? left
               : -1;
  }

  int size_;
  int capacity_;
  int* data_;
};

}  // namespace gpu_cbs
