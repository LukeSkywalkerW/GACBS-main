
#define PATH_CAPACITY 2048
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <unordered_map>
#include <vector>

#include "alg/gpu_conf.h"
#include "alg/gpu_cbs/gpu_cbs.cuh"
#include "alg/gpu_cbs/hl_constraint_state.cuh"
#include "base/statistics.hpp"
namespace gpu_cbs {

__global__ void SetupRandomSeed(unsigned long long seed, curandState* states) {
  int thread_id = blockIdx.x * blockDim.x + threadIdx.x;
  curand_init(seed, thread_id, 0, &states[thread_id]);
}

struct GACBSResourceUsage {
  int high_level_node_pool_size;
  int agent_constraint_range_pool_size;
  int agent_path_pool_size;
  int vertex_constraint_pool_size;
  int edge_constraint_pool_size;
  int corridor_constraint_pool_size;
};

// Written by PushHLHeap after one child has completed its already-scheduled
// low-level replanning task. This is copied to the host only in diagnostics
// mode, after the existing completion synchronization.
struct HLSplitChildReplanResult {
  int parent_node_id;
  int parent_cost;
  int child_node_id;
  int child_index;
  int child_cost;
  int replan_agent_id;
  int split_conflict_time;
  bool split_is_vertex_conflict;
  bool has_path;
};

__global__ void SnapshotGACBSResourceUsage(GPUCBSData *data,
                                            GACBSResourceUsage *usage) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  usage->high_level_node_pool_size = data->hl_node_pool->GetSize();
  usage->agent_constraint_range_pool_size =
      data->agent_constraint_range_pool->GetSize();
  usage->agent_path_pool_size = data->agent_path_pool->GetSize();
  usage->vertex_constraint_pool_size = data->vertex_constraints_pool->size();
  usage->edge_constraint_pool_size = data->edge_constraints_pool->size();
  usage->corridor_constraint_pool_size =
      data->corridor_constraints_pool->size();
}

__global__ void TestCorridorConstraintPrimitive(GPUCBSData *data,
                                                bool *passed) {
  if (blockIdx.x != 0 || threadIdx.x != 0) return;
  CorridorConstraintsPool *pool = data->corridor_constraints_pool;
  pool->SetSize(2);
  pool->SetData(0, 3, 1, 2, 5, 8);
  pool->SetData(1, 4, 1, 2, 10, 12);
  const bool restriction_checks =
      !pool->IsRestricted(0, 1, 4, 1, 2) &&
      pool->IsRestricted(0, 1, 5, 1, 2) &&
      pool->IsRestricted(0, 1, 8, 1, 2) &&
      !pool->IsRestricted(0, 1, 9, 1, 2) &&
      pool->IsRestricted(0, 1, 10, 1, 2) &&
      pool->IsRestricted(0, 1, 12, 1, 2) &&
      !pool->IsRestricted(0, 1, 13, 1, 2) &&
      !pool->IsRestricted(0, 1, 6, 2, 1);
  const bool stop_checks =
      pool->IsStopRestricted(0, 1, 7, 1, 2) &&
      pool->IsStopRestricted(0, 1, 9, 1, 2) &&
      !pool->IsStopRestricted(0, 1, 13, 1, 2);
  const bool insertion_checks =
      pool->FindLargeID(0, 1, 3, 1, 2, 5, 8) == -2 &&
      pool->FindLargeID(0, 1, 9, 1, 2, 9, 9) == 1;
  *passed = restriction_checks && stop_checks && insertion_checks;
  pool->SetSize(0);
}

namespace {

enum class GACBSMemoryFailure {
  kNone,
  kAlgorithmPool,
  kCudaRuntime,
};

GACBSMemoryFailure CheckGACBSMemoryFailure(bool* gpu_is_out_of_memory) {
  bool cpu_is_out_of_memory = false;
  const cudaError_t status = cudaMemcpy(
      &cpu_is_out_of_memory, gpu_is_out_of_memory,
      sizeof(cpu_is_out_of_memory), cudaMemcpyDeviceToHost);
  if (status == cudaErrorMemoryAllocation) {
    // Clear the asynchronous CUDA error before freeing the run's resources.
    cudaGetLastError();
    return GACBSMemoryFailure::kCudaRuntime;
  }
  CHECK(status);
  return cpu_is_out_of_memory ? GACBSMemoryFailure::kAlgorithmPool
                              : GACBSMemoryFailure::kNone;
}

void RecordGACBSMemoryFailure(GACBSMemoryFailure failure,
                              const char* stage) {
  if (failure == GACBSMemoryFailure::kNone) return;
  Statistics::GetInstance().SetGACBSOutOfMemory(
      failure == GACBSMemoryFailure::kCudaRuntime ? "cuda_runtime"
                                                   : "algorithm_pool",
      stage);
}

struct HostHLStateFingerprint {
  unsigned long long primary;
  unsigned long long secondary;
  int constraint_atom_count;
  int node_id;
};

struct HLStateFingerprintGroup {
  size_t begin;
  size_t end;
  size_t first_pair_offset;
};

bool SameFingerprint(const HostHLStateFingerprint &lhs,
                     const HostHLStateFingerprint &rhs) {
  return lhs.primary == rhs.primary && lhs.secondary == rhs.secondary &&
         lhs.constraint_atom_count == rhs.constraint_atom_count;
}

bool FingerprintLess(const HostHLStateFingerprint &lhs,
                     const HostHLStateFingerprint &rhs) {
  if (lhs.primary != rhs.primary) return lhs.primary < rhs.primary;
  if (lhs.secondary != rhs.secondary) return lhs.secondary < rhs.secondary;
  if (lhs.constraint_atom_count != rhs.constraint_atom_count) {
    return lhs.constraint_atom_count < rhs.constraint_atom_count;
  }
  return lhs.node_id < rhs.node_id;
}

std::vector<unsigned char> CompareExactHLStatePairs(
    GPUCBSData *data, const std::vector<HLStatePair> &pairs) {
  std::vector<unsigned char> same_state(pairs.size(), 0);
  if (pairs.empty()) return same_state;

  HLStatePair *gpu_pairs;
  unsigned char *gpu_same_state;
  CHECK(cudaMalloc(&gpu_pairs, pairs.size() * sizeof(HLStatePair)));
  CHECK(cudaMalloc(&gpu_same_state, pairs.size() * sizeof(unsigned char)));
  CHECK(cudaMemcpy(gpu_pairs, pairs.data(),
                   pairs.size() * sizeof(HLStatePair),
                   cudaMemcpyHostToDevice));
  constexpr int kAuditBlockSize = 256;
  const int grid_size = static_cast<int>(
      (pairs.size() + kAuditBlockSize - 1) / kAuditBlockSize);
  CompareHLConstraintStatePairs<<<grid_size, kAuditBlockSize>>>(
      data, gpu_pairs, static_cast<int>(pairs.size()), gpu_same_state);
  CHECK(cudaMemcpy(same_state.data(), gpu_same_state,
                   pairs.size() * sizeof(unsigned char),
                   cudaMemcpyDeviceToHost));
  CHECK(cudaFree(gpu_pairs));
  CHECK(cudaFree(gpu_same_state));
  return same_state;
}

void AuditExactHLConstraintStates(GPUCBSData *data, int node_count) {
  const auto audit_start = std::chrono::steady_clock::now();
  std::uint64_t exact_unique_state_count = 0;
  std::uint64_t exact_duplicate_count = 0;
  std::uint64_t signature_candidate_group_count = 0;
  std::uint64_t fingerprint_collision_group_count = 0;
  std::uint64_t fingerprint_collision_node_count = 0;
  std::uint64_t exact_compare_pair_count = 0;
  std::uint64_t constraint_atom_sum = 0;
  std::uint64_t constraint_atom_max = 0;
  bool self_check_passed = false;
  bool distinct_check_performed = false;
  bool distinct_check_passed = false;

  if (node_count > 0) {
    HLStateFingerprint *gpu_fingerprints;
    CHECK(cudaMalloc(&gpu_fingerprints,
                     static_cast<size_t>(node_count) *
                         sizeof(HLStateFingerprint)));
    constexpr int kAuditBlockSize = 256;
    const int grid_size = (node_count + kAuditBlockSize - 1) /
                          kAuditBlockSize;
    ComputeHLStateFingerprints<<<grid_size, kAuditBlockSize>>>(
        data, gpu_fingerprints, node_count);

    std::vector<HLStateFingerprint> gpu_fingerprint_values(node_count);
    CHECK(cudaMemcpy(gpu_fingerprint_values.data(), gpu_fingerprints,
                     static_cast<size_t>(node_count) *
                         sizeof(HLStateFingerprint),
                     cudaMemcpyDeviceToHost));
    CHECK(cudaFree(gpu_fingerprints));

    const std::vector<unsigned char> self_check = CompareExactHLStatePairs(
        data, std::vector<HLStatePair>{HLStatePair{0, 0}});
    self_check_passed = self_check.size() == 1 && self_check[0] != 0;
    for (int node_id = 1; node_id < node_count; ++node_id) {
      const HLStateFingerprint &first = gpu_fingerprint_values[0];
      const HLStateFingerprint &candidate =
          gpu_fingerprint_values[node_id];
      if (first.primary == candidate.primary &&
          first.secondary == candidate.secondary &&
          first.constraint_atom_count == candidate.constraint_atom_count) {
        continue;
      }
      const std::vector<unsigned char> distinct_check =
          CompareExactHLStatePairs(
              data, std::vector<HLStatePair>{HLStatePair{0, node_id}});
      distinct_check_performed = true;
      distinct_check_passed =
          distinct_check.size() == 1 && distinct_check[0] == 0;
      break;
    }

    std::vector<HostHLStateFingerprint> fingerprints;
    fingerprints.reserve(node_count);
    for (int node_id = 0; node_id < node_count; ++node_id) {
      const HLStateFingerprint fingerprint = gpu_fingerprint_values[node_id];
      fingerprints.push_back(HostHLStateFingerprint{
          fingerprint.primary, fingerprint.secondary,
          fingerprint.constraint_atom_count, node_id});
      const std::uint64_t atom_count =
          fingerprint.constraint_atom_count < 0 ? 0 :
          static_cast<std::uint64_t>(fingerprint.constraint_atom_count);
      constraint_atom_sum += atom_count;
      constraint_atom_max = std::max(constraint_atom_max, atom_count);
    }
    std::sort(fingerprints.begin(), fingerprints.end(), FingerprintLess);

    std::vector<HLStateFingerprintGroup> candidate_groups;
    std::vector<HLStatePair> first_pass_pairs;
    for (size_t begin = 0; begin < fingerprints.size();) {
      size_t end = begin + 1;
      while (end < fingerprints.size() &&
             SameFingerprint(fingerprints[begin], fingerprints[end])) {
        ++end;
      }
      if (end - begin > 1) {
        const size_t pair_offset = first_pass_pairs.size();
        const int first_node_id = fingerprints[begin].node_id;
        for (size_t index = begin + 1; index < end; ++index) {
          first_pass_pairs.push_back(
              HLStatePair{first_node_id, fingerprints[index].node_id});
        }
        candidate_groups.push_back(
            HLStateFingerprintGroup{begin, end, pair_offset});
      }
      begin = end;
    }

    exact_unique_state_count = static_cast<std::uint64_t>(node_count);
    signature_candidate_group_count = candidate_groups.size();
    exact_compare_pair_count = first_pass_pairs.size();
    const std::vector<unsigned char> first_pass_results =
        CompareExactHLStatePairs(data, first_pass_pairs);

    for (const HLStateFingerprintGroup &group : candidate_groups) {
      std::vector<int> unresolved_nodes;
      const size_t candidate_count = group.end - group.begin - 1;
      for (size_t offset = 0; offset < candidate_count; ++offset) {
        const int node_id = fingerprints[group.begin + offset + 1].node_id;
        if (first_pass_results[group.first_pair_offset + offset] != 0) {
          ++exact_duplicate_count;
        } else {
          unresolved_nodes.push_back(node_id);
        }
      }
      if (unresolved_nodes.empty()) continue;

      ++fingerprint_collision_group_count;
      fingerprint_collision_node_count += unresolved_nodes.size();
      std::vector<int> residual_representatives;
      for (const int node_id : unresolved_nodes) {
        if (residual_representatives.empty()) {
          residual_representatives.push_back(node_id);
          continue;
        }

        std::vector<HLStatePair> residual_pairs;
        residual_pairs.reserve(residual_representatives.size());
        for (const int representative : residual_representatives) {
          residual_pairs.push_back(HLStatePair{representative, node_id});
        }
        exact_compare_pair_count += residual_pairs.size();
        const std::vector<unsigned char> residual_results =
            CompareExactHLStatePairs(data, residual_pairs);
        bool is_duplicate = false;
        for (const unsigned char is_same : residual_results) {
          if (is_same != 0) {
            is_duplicate = true;
            break;
          }
        }
        if (is_duplicate) {
          ++exact_duplicate_count;
        } else {
          residual_representatives.push_back(node_id);
        }
      }
    }
    exact_unique_state_count -= exact_duplicate_count;
  }

  const auto audit_end = std::chrono::steady_clock::now();
  const double audit_time_seconds =
      std::chrono::duration_cast<std::chrono::duration<double>>(
          audit_end - audit_start)
          .count();
  Statistics::GetInstance().SetHighLevelStateAudit(
      audit_time_seconds, node_count < 0 ? 0 :
      static_cast<std::uint64_t>(node_count), exact_unique_state_count,
      exact_duplicate_count, signature_candidate_group_count,
      fingerprint_collision_group_count, fingerprint_collision_node_count,
      exact_compare_pair_count, constraint_atom_sum, constraint_atom_max,
      self_check_passed, distinct_check_performed, distinct_check_passed);
}

struct HLSplitImpactPair {
  int parent_cost;
  bool is_vertex_conflict;
  int conflict_time;
  bool child_seen[2] = {false, false};
  bool child_has_path[2] = {false, false};
  int child_cost[2] = {-1, -1};
  bool classified = false;
};

class HLSplitImpactCollector {
 public:
  void RegisterSplit(int parent_node_id, int parent_cost,
                     bool is_vertex_conflict, int conflict_time) {
    const auto inserted = splits_.emplace(
        parent_node_id, HLSplitImpactPair{parent_cost, is_vertex_conflict,
                                          conflict_time});
    if (!inserted.second) {
      // A high-level node is split at most once. Keep the original record if
      // an unexpected duplicate is encountered, without perturbing search.
      ++audit_.orphan_child_results;
      return;
    }
    ++audit_.split_pairs_started;
  }

  void RecordChild(const HLSplitChildReplanResult& result) {
    const auto split = splits_.find(result.parent_node_id);
    if (split == splits_.end()) {
      ++audit_.orphan_child_results;
      return;
    }
    HLSplitImpactPair& pair = split->second;
    if (result.child_index < 0 || result.child_index > 1) {
      ++audit_.invalid_child_index_results;
      return;
    }
    if (pair.child_seen[result.child_index]) {
      ++audit_.duplicate_child_results;
      return;
    }
    if (result.parent_cost != pair.parent_cost ||
        result.split_is_vertex_conflict != pair.is_vertex_conflict ||
        result.split_conflict_time != pair.conflict_time) {
      ++audit_.parent_cost_mismatch_results;
    }

    const int child_index = result.child_index;
    pair.child_seen[child_index] = true;
    pair.child_has_path[child_index] = result.has_path;
    pair.child_cost[child_index] = result.child_cost;
    ++audit_.child_results_observed;
    if (!result.has_path) {
      ++audit_.infeasible_children;
    } else {
      ++audit_.feasible_children;
      if (result.child_cost > pair.parent_cost) {
        ++audit_.cost_increase_children;
      } else if (result.child_cost == pair.parent_cost) {
        ++audit_.cost_unchanged_children;
      } else {
        ++audit_.cost_decrease_children;
      }
    }

    if (pair.child_seen[0] && pair.child_seen[1] && !pair.classified) {
      pair.classified = true;
      ++audit_.split_pairs_completed;
      const bool first_increases_or_fails =
          !pair.child_has_path[0] || pair.child_cost[0] > pair.parent_cost;
      const bool second_increases_or_fails =
          !pair.child_has_path[1] || pair.child_cost[1] > pair.parent_cost;
      HighLevelConflictImpactClass impact_class;
      if (first_increases_or_fails && second_increases_or_fails) {
        impact_class = HighLevelConflictImpactClass::kCardinal;
        ++audit_.cardinal_conflicts;
        if (pair.is_vertex_conflict) {
          ++audit_.vertex_cardinal_conflicts;
        } else {
          ++audit_.edge_cardinal_conflicts;
        }
      } else if (first_increases_or_fails || second_increases_or_fails) {
        impact_class = HighLevelConflictImpactClass::kSemiCardinal;
        ++audit_.semi_cardinal_conflicts;
        if (pair.is_vertex_conflict) {
          ++audit_.vertex_semi_cardinal_conflicts;
        } else {
          ++audit_.edge_semi_cardinal_conflicts;
        }
      } else {
        impact_class = HighLevelConflictImpactClass::kNonCardinal;
        ++audit_.non_cardinal_conflicts;
        if (pair.is_vertex_conflict) {
          ++audit_.vertex_non_cardinal_conflicts;
        } else {
          ++audit_.edge_non_cardinal_conflicts;
        }
      }
      samples_.push_back(HighLevelConflictImpactSample{
          result.parent_node_id, pair.parent_cost, pair.conflict_time,
          pair.is_vertex_conflict,
          {pair.child_has_path[0], pair.child_has_path[1]},
          {pair.child_cost[0], pair.child_cost[1]}, impact_class});
    }
  }

  HighLevelConflictImpactAudit Finalize() const {
    HighLevelConflictImpactAudit result = audit_;
    result.split_pairs_incomplete =
        result.split_pairs_started - result.split_pairs_completed;
    return result;
  }

  const std::vector<HighLevelConflictImpactSample>& samples() const {
    return samples_;
  }

 private:
  std::unordered_map<int, HLSplitImpactPair> splits_;
  HighLevelConflictImpactAudit audit_;
  std::vector<HighLevelConflictImpactSample> samples_;
};

}  // namespace

bool GPUCBS::Search(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution) {
  Statistics::GetInstance().Reset();
  Statistics::GetInstance().SetInitialLowLevelTaskCount(agents.size());

  int grid_dim = GRID_DIM;
  int block_dim = BLOCK_DIM;
  int path_capacity = PATH_CAPACITY;

  int hl_max_node_num = 100000;

  int task_num = std::max(static_cast<int>(agents.size()), GRID_DIM);

  int ll_heap_size = 2e9/(grid_dim*block_dim);
  int ll_node_pool_size = 2e8/(grid_dim);
  int average_constraint_size = 20;
  int average_corridor_constraint_size = 4;
  int ll_hash_fun_num = 3;
  int ll_hash_num = 1003001;

  GPUCBSData cpu_data;

  NEW1(HLHeap, cpu_data, hl_heap, hl_max_node_num);
  NEW1(HLNodePool, cpu_data, hl_node_pool, hl_max_node_num);

  NEW3(VertexOccupancy, cpu_data, vertex_occupancy, grid_dim, env_.dimx(),
       env_.dimy());
  NEW4(EdgeOccupancy, cpu_data, edge_occupancy, grid_dim, env_.dimx(),
       env_.dimy(), 5);

  NEW1(TaskList, cpu_data, task_list, task_num);
  NEW_ENV(cpu_data, env, env_);
  CorridorTopology cpu_corridor_topology(
      env_.dimx(), env_.dimy(), env_.is_obstacle());
  CHECK(cudaMalloc(&cpu_data.corridor_topology, sizeof(CorridorTopology)));
  CHECK(cudaMemcpy(cpu_data.corridor_topology, &cpu_corridor_topology,
                   sizeof(CorridorTopology), cudaMemcpyHostToDevice));
  Statistics::GetInstance().SetGACBSCorridorTopologyStats(
      cpu_corridor_topology.corridor_count(),
      cpu_corridor_topology.interior_cell_count(),
      cpu_corridor_topology.max_length());
  NEW1(AgentList, cpu_data, agent_list, agents);

  NEW1(AgentPathPool, cpu_data, agent_path_pool,
       hl_max_node_num * agents.size());
  NEW1(PathPool, cpu_data, path_pool,
       (hl_max_node_num + agents.size()) * path_capacity);
  NEW2(TmpPathList, cpu_data, tmp_path_list, grid_dim, path_capacity);
  NEW1(AgentConstraintRangePool, cpu_data, agent_constraint_range_pool,
       hl_max_node_num * agents.size());
  NEW1(VertexConstraintsPool, cpu_data, vertex_constraints_pool,
       average_constraint_size * hl_max_node_num);
  NEW1(EdgeConstraintsPool, cpu_data, edge_constraints_pool,
       average_constraint_size * hl_max_node_num);
  NEW1(CorridorConstraintsPool, cpu_data, corridor_constraints_pool,
       average_corridor_constraint_size * hl_max_node_num);

  NEW3(LLHeapSet, cpu_data, ll_heap_set, grid_dim, block_dim, ll_heap_size);
  NEW2(LLNodePool, cpu_data, ll_node_pool, grid_dim, ll_node_pool_size);
  NEW2(LLNodePool, cpu_data, ll_tmp_node_pool, grid_dim, block_dim*5);
  NEW3(LLHashSet, cpu_data, ll_hash_set, grid_dim, ll_hash_fun_num,
       ll_hash_num);
  NEW3(LLExpandList, cpu_data, ll_expand_list, grid_dim, block_dim, 5);

  NEW_CURAND_STATES(cpu_data, curand_states, grid_dim*block_dim);
  SetupRandomSeed<<<grid_dim, block_dim>>>(random_seed_,
                                             cpu_data.curand_states);

  NEW_GPU_CBS_DATA(GPUCBSData, gpu_data, cpu_data);

  if (collect_diagnostics_) {
    bool corridor_constraint_self_test_passed = false;
    bool *gpu_corridor_constraint_self_test_passed;
    CHECK(cudaMalloc(&gpu_corridor_constraint_self_test_passed, sizeof(bool)));
    TestCorridorConstraintPrimitive<<<1, 1>>>(
        gpu_data, gpu_corridor_constraint_self_test_passed);
    CHECK(cudaMemcpy(&corridor_constraint_self_test_passed,
                     gpu_corridor_constraint_self_test_passed, sizeof(bool),
                     cudaMemcpyDeviceToHost));
    CHECK(cudaFree(gpu_corridor_constraint_self_test_passed));
    Statistics::GetInstance().SetGACBSCorridorConstraintSelfTestPassed(
        corridor_constraint_self_test_passed);
  }

  bool res = CoreSearch(agents, solution, gpu_data);

  if (collect_diagnostics_ &&
      !Statistics::GetInstance().gacbs_out_of_memory()) {
    GACBSResourceUsage cpu_resource_usage;
    GACBSResourceUsage *gpu_resource_usage;
    CHECK(cudaMalloc(&gpu_resource_usage, sizeof(GACBSResourceUsage)));
    SnapshotGACBSResourceUsage<<<1, 1>>>(gpu_data, gpu_resource_usage);
    CHECK(cudaMemcpy(&cpu_resource_usage, gpu_resource_usage,
                     sizeof(GACBSResourceUsage), cudaMemcpyDeviceToHost));
    Statistics::GetInstance().SetHighLevelResourceUsage(
        cpu_resource_usage.high_level_node_pool_size,
        cpu_resource_usage.agent_constraint_range_pool_size,
        cpu_resource_usage.agent_path_pool_size,
        cpu_resource_usage.vertex_constraint_pool_size,
        cpu_resource_usage.edge_constraint_pool_size,
        cpu_resource_usage.corridor_constraint_pool_size);
    AuditExactHLConstraintStates(
        gpu_data, cpu_resource_usage.high_level_node_pool_size);
    CHECK(cudaFree(gpu_resource_usage));
  }

  cudaFree(cpu_data.hl_heap);
  cudaFree(cpu_data.hl_node_pool);
  cudaFree(cpu_data.vertex_occupancy);
  cudaFree(cpu_data.edge_occupancy);
  cudaFree(cpu_data.task_list);
  cudaFree(cpu_data.agent_list);
  cudaFree(cpu_data.env);
  cudaFree(cpu_data.corridor_topology);
  cudaFree(cpu_data.agent_path_pool);
  cudaFree(cpu_data.path_pool);
  cudaFree(cpu_data.tmp_path_list);
  cudaFree(cpu_data.agent_constraint_range_pool);
  cudaFree(cpu_data.vertex_constraints_pool);
  cudaFree(cpu_data.edge_constraints_pool);
  cudaFree(cpu_data.corridor_constraints_pool);
  cudaFree(cpu_data.ll_heap_set);
  cudaFree(cpu_data.ll_node_pool);
  cudaFree(cpu_data.ll_hash_set);
  cudaFree(cpu_data.ll_tmp_node_pool);
  cudaFree(cpu_data.curand_states);
  cudaFree(gpu_data);
  return res;
}

__device__ void PrefixSum(int size, int *prefix_sum, int *temp) {
  int thread_num = blockDim.x;
  int tid = threadIdx.x;
  int base = 0;
  for (int base_id = 0; base_id < size; base_id += 2 * thread_num) {
    int n = min(size - base_id, 2 * thread_num);
    if (tid * 2 < n)
      temp[tid * 2] = prefix_sum[base_id+tid*2];
    else
      temp[tid * 2] = 0;
    if (tid * 2 + 1 < n)
      temp[tid * 2 + 1] = prefix_sum[base_id+tid*2+1];
    else
      temp[tid * 2 + 1] = 0;

    __syncthreads();

    for (unsigned int stride = 1; stride <= thread_num; stride *= 2) {
      int index = (tid + 1) * stride * 2 - 1;
      if (index < 2 * thread_num) temp[index] += temp[index - stride];
      __syncthreads();
    }

    for (unsigned int stride = thread_num / 2; stride > 0; stride /= 2) {
      int index = (threadIdx.x + 1) * stride * 2 - 1;
      if (index + stride < 2 * thread_num) temp[index + stride] += temp[index];
      __syncthreads();
    }
    if (tid * 2 < n)
      prefix_sum[base_id + tid * 2] = base + temp[tid * 2];
    if (tid * 2 + 1 < n)
      prefix_sum[base_id + tid * 2 + 1] = base + temp[tid * 2 + 1];
    base = base + temp[2 * thread_num - 1];
    __syncthreads();
  }
}

__device__ void Deduplicate(int original_size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  int bid = blockIdx.x;
  int thread_id = bid * blockDim.x + tid;
  auto *node_pool = data->ll_node_pool;
  auto *hash_set = data->ll_hash_set;
  auto *curand_states = data->curand_states;
  int size = node_pool->GetSize(bid);
  int func_num = hash_set->func_num();
  int exchange_node_id = -1;
  for (int i = original_size + tid; i < size; i += thread_num) {
    exchange_node_id = -1;
    auto *current_node = node_pool->GetDataPtr(bid, i);
    bool need_evit = true;
    for (int j = 0; j < func_num; j++) {
      int hash_pos = hash_set->GetHashVal(bid, j, *current_node);
      int id = hash_set->GetData(bid, j, hash_pos);
      if (id == -1 || node_pool->GetData(bid, id).is_deleted) {
        exchange_node_id = hash_set->SetVal(bid, j, hash_pos, i);
        need_evit = false;
        break;
      }
      auto *hash_node = node_pool->GetDataPtr(bid, id);
      if (hash_node->StateEq(*current_node)) {
        current_node->is_deleted = true;
        need_evit = false;
        break;
      }
    }
    if (need_evit) {
      float random_float = curand_uniform(&curand_states[thread_id]);
      int j = floor(random_float * (func_num));
      int hash_pos = hash_set->GetHashVal(bid, j, *current_node);
      exchange_node_id = hash_set->SetVal(bid, j, hash_pos, i);
    }
    if (exchange_node_id >= 0) {
      auto *node_current = node_pool->GetDataPtr(bid, i);
      auto *node_exchange = node_pool->GetDataPtr(bid, exchange_node_id);
      if (node_current->StateEq(*node_exchange)) {
        node_exchange->is_deleted = true;
      }
    }
  }
}

__device__ void UndoHash(int original_size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *hash_set = data->ll_hash_set;
  auto *tmp_node_pool = data->ll_tmp_node_pool;
  int size = node_pool->GetSize(bid);
  int func_num = hash_set->func_num();
  if (tid == 0) {
     tmp_node_pool->SetSize(bid, size - original_size);
  }
  for (int i = original_size + tid; i < size; i += thread_num) {
    const LLNode &node = node_pool->GetData(bid, i);
    tmp_node_pool->SetData(bid, i - original_size, node);
    for (int j = 0; j < func_num; j++) {
      int hash_pos = hash_set->GetHashVal(bid, j, node);
      int id = hash_set->GetData(bid, j, hash_pos);
      if (id == i) {
        hash_set->SetVal(bid, j, hash_pos, -1);
        break;
      }
    }
  }
}
__device__ void CompactNodePool(int original_size, int *prefix_sum,
                                GPUCBSData *data) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *tmp_node_pool = data->ll_tmp_node_pool;
  int size = tmp_node_pool->GetSize(bid);
  for (int i = tid; i < size; i += thread_num) {
    auto &node = tmp_node_pool->GetData(bid, i);
    if (!node.is_deleted) {
      node_pool->SetData(bid, original_size + prefix_sum[i] - 1,
                         node);
    }
  }
  if (tid == 0 && size>0) {
    node_pool->SetSize(bid, original_size + prefix_sum[size - 1]);
  }
}

__device__ void Compact(int original_size, int *prefix_sum,
                        int *prefix_sum_temp, GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *ll_tmp_node_pool = data->ll_tmp_node_pool;
  UndoHash(original_size, data);
  __syncthreads();
  int size = ll_tmp_node_pool->GetSize(bid);
  for (int i = tid; i < size; i+=thread_num)
    if (!(ll_tmp_node_pool->GetData(bid, i).is_deleted))
      prefix_sum[i] = 1;
    else
      prefix_sum[i] = 0;
  __syncthreads();
  PrefixSum(size, prefix_sum, prefix_sum_temp);
  __syncthreads();
  CompactNodePool(original_size, prefix_sum, data);
  __syncthreads();
  Deduplicate(original_size, data);  // Redo Hash
}

__device__ void PushToHeap(int original_size, GPUCBSData *data,
                           bool *is_out_of_memory) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  auto *heap_set = data->ll_heap_set;
  int size = node_pool->GetSize(bid);
  int heap_num = heap_set->heap_num();
  // printf("size:%d %d\n", original_size, size);
  for (int i = original_size + tid; i < size; i += thread_num) {
    const LLNode &t1 = node_pool->GetData(bid, i);
    if (!(t1.is_deleted)) {
      bool is_ok = heap_set->Push(node_pool, bid, i % heap_num, i);
      if (!is_ok) {
        *is_out_of_memory = true;
        printf("heap_set is out of memory\n");
        return;
      }
    }
  }
}

__device__ void AddNodePool(LLExpandList *expand_list,
                            int *prefix_sum,
                            int *original_size, GPUCBSData *data,
                            bool *is_out_of_memory) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *node_pool = data->ll_node_pool;
  if (node_pool->GetSize(bid) + prefix_sum[thread_num - 1] >
      node_pool->capacity()) {
    if (tid == 0) {
      printf("node_pool is out of memory\n");
      *is_out_of_memory = true;
    }
    return;
  }

  int current_max_id = node_pool->GetSize(bid) + prefix_sum[tid];
  int size = expand_list->GetSize(bid, tid);
  for (int i = 0; i < size; i++) {
    node_pool
        ->SetData(bid, current_max_id - i - 1,
                  expand_list->GetData(bid, tid,  size - i - 1));
  }
  __syncthreads();
  if (tid == 0) {
    *original_size = node_pool->GetSize(bid);
    node_pool->SetSize(bid, *original_size + prefix_sum[thread_num - 1]);
  }
}

__device__ void Expand(int current_node_id, int goal_node_cost,
                       const Task &task, int *dirx, int *diry,
                       LLExpandList *expand_list, GPUCBSData *data) {
  if (current_node_id == -1) return;
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *node_pool = data->ll_node_pool;
  auto *env = data->env;
  auto *vc_pool = data->vertex_constraints_pool;
  auto *ec_pool = data->edge_constraints_pool;
  auto *cc_pool = data->corridor_constraints_pool;
  auto *agent_list = data->agent_list;
  const Range &vc_range = task.vc_range;
  const Range &ec_range = task.ec_range;
  const Range &cc_range = task.cc_range;
  int goal_x = agent_list->goal_x(task.agent_id);
  int goal_y = agent_list->goal_y(task.agent_id);

  auto &current_node = node_pool->GetData(bid, current_node_id);
  if (current_node.is_deleted) return;
  if (current_node.f < goal_node_cost) {
    for (int k = 0; k < 5; k++) {
      int next_t = current_node.t + 1;
      int next_x = current_node.x + dirx[k];
      int next_y = current_node.y + diry[k];
      if (!env->LocationVaild(next_x, next_y)) continue;
      if (vc_pool->IsVcRestricted(vc_range.l, vc_range.r, next_t,
                                  next_x, next_y))
        continue;
      if (ec_pool->IsEcRestricted(ec_range.l, ec_range.r, current_node.t,
                                  current_node.x, current_node.y, next_x,
                                  next_y)) {
        continue;
      }
      if (cc_pool->IsRestricted(cc_range.l, cc_range.r, next_t, next_x,
                                next_y)) {
        continue;
      }
      int f = next_t + (std::abs(goal_x - next_x) + std::abs(goal_y - next_y));
      expand_list->PushBack(
          bid, tid, LLNode(next_t, next_x, next_y, f, current_node_id, false));
    }
  }
}

__device__ int PopHeap(Task *task,
                       GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *agent_list = data->agent_list;
  int goal_x = agent_list->goal_x(task->agent_id);
  int goal_y = agent_list->goal_y(task->agent_id);
  auto* node_pool = data->ll_node_pool;
  auto* heap_set = data->ll_heap_set;
  int current_node_id = heap_set->Pop(node_pool, bid, tid);
  auto &vc_range = task->vc_range;
  auto* vc_pool = data->vertex_constraints_pool;
  auto &cc_range = task->cc_range;
  auto* cc_pool = data->corridor_constraints_pool;
  if (current_node_id >= 0) {
    auto &current_node = node_pool->GetData(bid, current_node_id);
    if (current_node.x == goal_x && current_node.y == goal_y &&
        !vc_pool->IsStopRestricted(vc_range.l, vc_range.r, current_node.t,
                                   current_node.x, current_node.y) &&
        !cc_pool->IsStopRestricted(cc_range.l, cc_range.r, current_node.t,
                                   current_node.x, current_node.y)) {
      int id = atomicAdd(&(task->goal_node_num), 1);
      task->goal_node_ids[id] = current_node_id;
    }
  }
  return current_node_id;
}

__device__ void ReduceGoalList(int goal_node_num, int *goal_node_ids,
                               GPUCBSData *data) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  auto *node_pool = data->ll_node_pool;
  for (unsigned int s = (goal_node_num + 1) / 2; s > 0; s = (s + 1) / 2) {
    if (tid + s < goal_node_num) {
      int id1 = goal_node_ids[tid];
      int id2 = goal_node_ids[tid + s];
      if (node_pool->GetData(bid, id1).f > node_pool->GetData(bid, id2).f) {
        goal_node_ids[tid] = id2;
      }
    }
    __syncthreads();
    if (s == 1) break;
  }
}

__device__ void GetPath(GPUCBSData *data,
                        Task *task,
                        bool *is_out_of_memory) {
  __shared__ int path_pool_base;
  __shared__ int path_size;
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *path_pool = data->path_pool;
  auto *tmp_path_list = data->tmp_path_list;
  int hl_node_id = task->hl_node_id;
  auto *hl_node = data->hl_node_pool->GetDataPtr(hl_node_id);
  if (tid == 0) {
    auto *ll_node_pool = data->ll_node_pool;
    int id = task->goal_node_ids[0];
    tmp_path_list->SetSize(bid, 0);
    while (id >= 0) {
      if (tmp_path_list->GetSize(bid) >
       PATH_CAPACITY) {
        *is_out_of_memory = true;
        printf("tmp path is out of memory.\n");
        break;
      }
      auto &node = ll_node_pool->GetData(bid, id);
      tmp_path_list->PushBack(bid, node.x, node.y);
      id = node.from_id;
    }
    path_size = tmp_path_list->GetSize(bid);
    path_pool_base = path_pool->AddSize(path_size);
    if (path_pool_base + path_size > path_pool->capacity()) {
      printf("path pool is out of memory.\n");
      *is_out_of_memory = true;
    }
    int agent_id = task->agent_id;
    data->agent_path_pool->SetData(
        hl_node->agent_path_range.l + agent_id,
        Range(path_pool_base, path_pool_base + path_size - 1));
    hl_node->max_time = -1;
    hl_node->cost += path_size - 1;
  }
  __syncthreads();
  if (*is_out_of_memory)
    return;
  for (int i = tid; i < path_size; i+= thread_num) {
    data->path_pool->SetData(path_pool_base + i,
                             tmp_path_list->GetX(bid, path_size - i - 1),
                             tmp_path_list->GetY(bid, path_size - i - 1));
  }
  for (int i = hl_node->agent_path_range.l + tid;
       i <= hl_node->agent_path_range.r; i += thread_num) {
    auto &range = data->agent_path_pool->GetData(i);
    atomicMax(&(hl_node->max_time), range.Length());
  }
  __syncthreads();
}


__global__ void InitFirstConflictTime(int *first_conflict_time) {
  *first_conflict_time = INT_MAX;
}
__global__ void InitDataForEachIteration(GPUCBSData *data) {
  data->have_at_least_one_work_finish = false;
}

__global__ void Work(bool is_continue_run, GPUCBSData *data,
                     bool *is_out_of_memory) {
  __shared__ int prefix_sum_temp[BLOCK_DIM*2];
  __shared__ int goal_x, goal_y;

  __shared__ int dirx[5];
  __shared__ int diry[5];
  __shared__ int agent_id;
  __shared__ int original_size;

  __shared__ int prefix_sum[BLOCK_DIM*5];
  __shared__ bool has_smaller_node;
  __shared__ bool is_all_heap_empty;
  

  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  auto *agent_list = data->agent_list;
  auto *node_pool = data->ll_node_pool;
  auto *heap_set = data->ll_heap_set;
  auto *hash_set = data->ll_hash_set;
  auto *vc_pool = data->vertex_constraints_pool;
  auto *cc_pool = data->corridor_constraints_pool;
  auto *task_list = data->task_list;
  auto *expand_list = data->ll_expand_list;
  int task_size = task_list->GetSize();
  
  if (tid == 0) {
    dirx[0] = 1;
    diry[0] = 0;

    dirx[1] = 0;
    diry[1] = 1;

    dirx[2] = 0;
    diry[2] = -1;

    dirx[3] = -1;
    diry[3] = 0;

    dirx[4] = 0;
    diry[4] = 0;
  }
  __syncthreads();
  for (int task_id = bid; task_id < task_size; task_id += block_num) {
    auto *task = task_list->GetDataPtr(task_id);


    if (task->state == TaskState::kIdle ||
        task->state == TaskState::kFinished) {
      continue;
    }
    if (task->state == TaskState::kNotInit) {
      heap_set->Clear(bid, tid);

    }
    __syncthreads();
    if (tid == 0) {
      agent_id = task->agent_id;
      goal_x = agent_list->goal_x(agent_id);
      goal_y = agent_list->goal_y(agent_id);
      if (task->state== TaskState::kNotInit) {
        int start_x = agent_list->start_x(agent_id);
        int start_y = agent_list->start_y(agent_id);
        int f = std::abs(goal_x - start_x) + std::abs(goal_y - start_y);
        node_pool->SetSize(bid, 1);
        node_pool->SetData(bid, 0, LLNode(0, start_x, start_y, f, -1, false));
        heap_set->ClearNonEmptyHeapNum(bid);
        heap_set->Push(node_pool, bid, 0, 0);
        task->goal_node_num = 0;
        task->goal_node_cost = INT_MAX;
        if (vc_pool->IsVcRestricted(task->vc_range.l, task->vc_range.r, 0,
                                    start_x, start_y) ||
            cc_pool->IsRestricted(task->cc_range.l, task->cc_range.r, 0,
                                  start_x, start_y)) {
          task->state = TaskState::kFinished;
          data->have_at_least_one_work_finish = true;
        } else {
          task->state = TaskState::kWorking;
          auto *hl_node_pool = data->hl_node_pool;
          auto &hl_node = hl_node_pool->GetData(task->hl_node_id);
          data->agent_path_pool->SetData(hl_node.agent_path_range.l + agent_id,
                                         Range(-1, -1));
        }
      }
    }
    __syncthreads();
    if (task->state == TaskState::kFinished) {
      data->have_at_least_one_work_finish = true;
      if (is_continue_run)
        continue;
      else
        return;
    }
    int func_num = hash_set->func_num();
    int hash_size = hash_set->hash_size();
    for (int i = 0; i < func_num; i++) {
      for (int j = tid; j < hash_size; j += thread_num) {
        hash_set->SetVal(bid, i, j, -1);
      }
    }
    __syncthreads();
    while (true) {
      if (!is_continue_run && data->have_at_least_one_work_finish) return;
      if (tid == 0) {
        is_all_heap_empty = true;
      }
      __syncthreads();
      int current_node_id = PopHeap(task, data);
      if (current_node_id != -1) {
        is_all_heap_empty = false;
      }
      __syncthreads();
      if (is_all_heap_empty)
        break;
      ReduceGoalList(task->goal_node_num, task->goal_node_ids, data);

      __syncthreads();
      
      if (tid == 0) {
        task->goal_node_num = min(task->goal_node_num, 1);
        if (task->goal_node_num == 1) {
          task->goal_node_cost = node_pool->GetData(bid, task->goal_node_ids[0]).f;
        }
        has_smaller_node = false;
      }
      __syncthreads();
      if (task->goal_node_num == 1 && current_node_id != -1) {
        auto& node = data->ll_node_pool->GetData(bid, current_node_id);
        if (node.f < task->goal_node_cost)
          has_smaller_node = true;
      }
      __syncthreads();
      if (task->goal_node_num == 1 && has_smaller_node == false) {
        GetPath(data, task, is_out_of_memory);
        if (tid == 0) {
          data->have_at_least_one_work_finish = true;
          task->state = TaskState::kFinished;
        }

        #ifdef DELETE_NODE_TEST
        {
          __shared__ int deleted_node_num;
          if (tid == 0) {
            deleted_node_num = 0;
          }
          int node_pool_size = node_pool->GetSize(bid);
          __syncthreads();
          for (int i = tid; i< node_pool_size; i+=thread_num) {
            if (node_pool->GetData(bid,i).is_deleted) {
              atomicAdd(&deleted_node_num, 1);
            }
          }
          __syncthreads();
          if (tid == 0) {
            printf("deleted ratio: %d/%d = %lf\n", deleted_node_num, node_pool_size,  
                                        1.0*deleted_node_num/node_pool_size);
          }
        }
        #endif 

        if (is_continue_run)
          break;
        else
          return;
      }
      if (*is_out_of_memory) return;
      __syncthreads();
      expand_list->Clear(bid, tid);
      Expand(current_node_id, task->goal_node_cost, *task,
               dirx, diry, expand_list, data);

      prefix_sum[tid] = expand_list->GetSize(bid, tid);
      __syncthreads();
      PrefixSum(thread_num, prefix_sum, prefix_sum_temp);
      __syncthreads();
      AddNodePool(expand_list, prefix_sum, &original_size,
                    data, is_out_of_memory);
      __syncthreads();
      if (*is_out_of_memory) return;
      Deduplicate(original_size, data);
      __syncthreads();
      Compact(original_size, prefix_sum, prefix_sum_temp, data);
      __syncthreads();
      PushToHeap(original_size, data, is_out_of_memory);
      __syncthreads();
      if (*is_out_of_memory) return;
      __syncthreads();
    }
    data->have_at_least_one_work_finish = true;
    task->state = TaskState::kFinished;
  }
}

__global__ void SetInitialTask(Task* task, int size, GPUCBSData *data) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  auto *agent_path_pool = data->agent_path_pool;
  auto *agent_constraint_range_pool = data->agent_constraint_range_pool;
  if (tid == 0) {
    task_list->SetSize(size);
    agent_constraint_range_pool->SetSize(size);
    agent_path_pool->SetSize(size);
    data->have_at_least_one_work_finish = false;
  }
  for (int i = tid; i < size; i += thread_num) {
    task_list->SetData(i, task[i]);
    agent_path_pool->SetData(i, Range(-1, -1));
    agent_constraint_range_pool->SetData(
        i, ConstraintRange(Range(-1, -1), Range(-1, -1), Range(-1, -1)));
  }
}

__global__ void InitFirstNode(GPUCBSData *data) {
  __shared__ int cost_sum[BLOCK_DIM];
  __shared__ int cost_max[BLOCK_DIM];
  __shared__ bool have_low_level_fail;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *hl_node_pool = data->hl_node_pool;
  auto *agent_path_pool = data->agent_path_pool;
  auto *hl_heap = data->hl_heap;
  auto *task_list = data->task_list;
  int task_size = task_list->GetSize();
  for (int i = tid; i < task_size; i += thread_num) {
    task_list->GetDataPtr(tid)->state = TaskState::kIdle;
  }
  if (tid==0) {
    have_low_level_fail = false;
  }
  __syncthreads();
   for (int i = tid; i < task_size; i += thread_num) {
    auto range  = agent_path_pool->GetData(i);
    if (range.l<0)
      have_low_level_fail = true;
  }
  __syncthreads();
  if (have_low_level_fail) {
    if (tid==0) {
      hl_heap->Clear();
      data->buffer_node_id = -1;
    }
    return ;
  }
  
  
  cost_sum[tid] = 0;
  cost_max[tid] = 0;
  for (int i = tid; i < task_size; i += thread_num) {
    auto range  = agent_path_pool->GetData(i);
    // printf("agent %d: %d %d\n", i, range.l,range.r);
    cost_sum[tid] += range.Length() - 1;
    cost_max[tid] = max(cost_max[tid], range.Length() - 1);
  }
  for (unsigned int s = thread_num; s > 0; s = s / 2) {
    if (tid + s < thread_num) {
      cost_sum[tid] += cost_sum[tid + s];
      cost_max[tid] = max(cost_max[tid], cost_sum[tid + s]);
    }
    __syncthreads();
  }
  __syncthreads();
  if (tid == 0) {
    hl_node_pool->SetSize(1);
    auto *first_node = hl_node_pool->GetDataPtr(0);
    first_node->cost = cost_sum[0];
    first_node->max_time = cost_max[0];
    first_node->agent_constraint_range = Range(0, task_size - 1);
    first_node->agent_path_range = Range(0, task_size - 1);
    first_node->replan_agent_id = -1;
    first_node->parent_node_id = -1;
    first_node->parent_cost = first_node->cost;
    first_node->split_child_index = -1;
    first_node->split_is_vertex_conflict = false;
    first_node->split_conflict_time = -1;
    hl_heap->Clear();
    hl_heap->Push(hl_node_pool, 0);
    data->buffer_node_id = -1;
  }
  
}

__global__ void ResizeTaskList(GPUCBSData *data) {
  auto *task_list = data->task_list;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  if (tid == 0) {
    task_list->SetSize(GRID_DIM);
  }
  for (int i = tid; i < GRID_DIM; i += thread_num) {
    task_list->GetDataPtr(i)->state = TaskState::kIdle;
  }
}

bool GPUCBS::BuildInitialNode(const std::vector<Agent>& agents,
                              GPUCBSData *data) {
  int size = agents.size();
  auto *cpu_task = new Task[size];
  for (int i = 0; i< agents.size(); i++) {
    cpu_task[i] =
        Task(0, i, Range(-1, -1), Range(-1, -1), Range(-1, -1),
             TaskState::kNotInit);
  }
  Task* gpu_task;
  CHECK(cudaMalloc(&gpu_task, size * sizeof(Task)));
  CHECK(cudaMemcpy(gpu_task, cpu_task, size * sizeof(Task),
                   cudaMemcpyHostToDevice));
  SetInitialTask<<<1, BLOCK_DIM>>>(gpu_task, size, data);
  delete[] cpu_task;
  CHECK(cudaFree(gpu_task));
  NEW_BASE_TYPE(bool, cpu_is_error, gpu_is_error);
  Work<<<GRID_DIM, BLOCK_DIM>>>(true, data, gpu_is_error);
  const GACBSMemoryFailure memory_failure =
      CheckGACBSMemoryFailure(gpu_is_error);
  if (memory_failure != GACBSMemoryFailure::kNone) {
    cudaFree(gpu_is_error);
    RecordGACBSMemoryFailure(memory_failure, "initial_low_level");
    return false;
  }
  InitFirstNode<<<1, BLOCK_DIM>>>(data);
  ERROR_CHECK(cpu_is_error, gpu_is_error, "start is not reachable to goal");
  cudaFree(gpu_is_error);
  ResizeTaskList<<<1, BLOCK_DIM>>>(data);
  return true;
}



__global__ void GetIdleTask(GPUCBSData *data, int *gpu_idle_block_id,
                            bool *gpu_is_have_work_task) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  int size = task_list->GetSize();
  for (int i = tid; i < size; i+= thread_num) {
    auto &task = task_list->GetData(i);
    if (task.state == TaskState::kIdle) {
      (*gpu_idle_block_id) = i;
    } else {
      (*gpu_is_have_work_task) = true;
    }
  }
}

__global__ void GetHLNode(GPUCBSData *data, int *current_cost,
                          int *current_node_id, int *status) {
  auto *hl_node_pool = data->hl_node_pool;
  if (data->buffer_node_id >= 0) {
    (*current_node_id) = data->buffer_node_id;
    data->buffer_node_id = -1;
    (*status) = 2;
  } else {
    auto *hl_heap = data->hl_heap;
    (*current_node_id) = hl_heap->Pop(hl_node_pool);
    if ((*current_node_id) < 0) {
      (*status) = 0;
      return;
    }
    (*status) = 1;
  }
  (*current_cost) = data->hl_node_pool->GetData((*current_node_id)).cost;
  data->conflict_state = ConflictState::kNoConflict;
}

__global__ void ClearHeap(GPUCBSData *data) {
  data->hl_heap->Clear();
}

__global__ void BuildNewHLNode(GPUCBSData *data, int parent_node_id,
                               int *first_child_node_id,
                               bool *is_error) {
  __shared__ int new_base_id, new_constraint_range_base_id, new_path_base_id;
  __shared__ int larger_id;
  __shared__ int split_tid;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *agent_constraint_range_pool = data->agent_constraint_range_pool;
  auto *hl_node_pool = data->hl_node_pool;
  auto *agent_path_pool = data->agent_path_pool;
  // Each block creates one child.  The parent ID must be a launch value rather
  // than mutable device memory: block 0 writes its child ID while block 1 is
  // still reading the parent, and CUDA provides no grid-wide synchronization.
  auto &current_node = hl_node_pool->GetData(parent_node_id);
  int agent_size = data->agent_list->GetSize();
  int k = blockIdx.x;
  __syncthreads();

  // copy node
  auto &original_agent_constraint_range = current_node.agent_constraint_range;
  auto &original_agent_path_range = current_node.agent_path_range;
  if (tid == 0) {
    new_constraint_range_base_id =
          agent_constraint_range_pool->AddSize(agent_size);
    new_path_base_id = agent_path_pool->AddSize(agent_size);
    auto new_constraint_range =
          Range(new_constraint_range_base_id,
                new_constraint_range_base_id + agent_size - 1);
    auto new_agent_path_range =
          Range(new_path_base_id, new_path_base_id + agent_size - 1);
    int cost = current_node.cost -
                 agent_path_pool
                     ->GetData(original_agent_path_range.l + data->conflict[k])
                     .Length() + 1;
    int hl_node_id = hl_node_pool->PushBack(
          HLNode(cost, new_constraint_range, new_agent_path_range,
                 data->conflict[k], parent_node_id, current_node.cost, k,
                 data->conflict_state == ConflictState::kVertexConflict,
                 data->conflict[2]));
      // printf("Build %d frome %d\n", hl_node_id, original_node_id);
    if (k == 0)
      (*first_child_node_id) = hl_node_id;
    else
      data->buffer_node_id = hl_node_id;
  }
  __syncthreads();
  for (int i = tid; i < agent_size; i += thread_num) {
    agent_path_pool->Copy(original_agent_path_range.l + i,
                          new_path_base_id + i);
    agent_constraint_range_pool->Copy(original_agent_constraint_range.l + i,
                                  new_constraint_range_base_id + i);

  }
  __syncthreads();
  if (data->conflict_state == ConflictState::kVertexConflict) {
    int agent_id = data->conflict[k];
    int t = data->conflict[2];
    int x = data->conflict[3];
    int y = data->conflict[4];
    auto *vc_pool = data->vertex_constraints_pool;
    auto &original_vc_range =
        agent_constraint_range_pool
            ->GetData(original_agent_constraint_range.l + agent_id)
            .vc;
    int original_vc_range_size =
              original_vc_range.Length();

    if (tid == 0) {
      new_base_id = vc_pool->AddSize(original_vc_range_size + 1);
      larger_id = vc_pool->FindLargeID(original_vc_range.l, original_vc_range.r,
                                       t, x, y);
      if (vc_pool->size() > vc_pool->capacity()) {
        printf("vc_pool is out of memory\n");
        (*is_error) = true;
      }
      if (larger_id == -2) {
        int bid = blockIdx.x;
        printf(
            "Error in merging vc_cmp, bid = %d (%d, %d, %d), "
            "vc_range(%d, %d)\n",
            bid, t, x, y, original_vc_range.l, original_vc_range.r);
        (*is_error) = true;
      } else if (larger_id == -1) {
        split_tid = 0;
      } else {
        split_tid = larger_id - original_vc_range.l;
      }
    }

    __syncthreads();
    if (*is_error) {
      return;
    }
    for (int i = tid; i < original_vc_range_size + 1; i += thread_num) {
      if (i < split_tid)
        vc_pool->Copy(original_vc_range.l + i, new_base_id + i);
      else if (i == split_tid)
        vc_pool->SetData(new_base_id + i, t, x, y);
      else
        vc_pool->Copy(original_vc_range.l + i - 1, new_base_id + i);
    }
    if (tid == 0) {
      agent_constraint_range_pool
          ->GetDataPtr(new_constraint_range_base_id + agent_id)
          ->vc =
          Range(new_base_id, new_base_id + (original_vc_range_size + 1) - 1);
    }

  } else {  // edge_conflict
    int agent_id = data->conflict[k];
    int t = data->conflict[2];
    int x1 = data->conflict[3 + k * 2];
    int y1 = data->conflict[4 + k * 2];
    int x2 = data->conflict[5 - k * 2];
    int y2 = data->conflict[6 - k * 2];

    auto *ec_pool = data->edge_constraints_pool;
    auto &original_ec_range =
        agent_constraint_range_pool
            ->GetData(original_agent_constraint_range.l + agent_id)
            .ec;

    int original_ec_range_size = original_ec_range.Length();

    if (tid == 0) {
      new_base_id = ec_pool->AddSize(original_ec_range_size + 1);
      larger_id = ec_pool->FindLargeID(original_ec_range.l, original_ec_range.r,
                                       t, x1, y1, x2, y2);
      if (ec_pool->size() > ec_pool->capacity()) {
        printf("ec_pool is out of memory\n");
        (*is_error) = true;
      }
      if (larger_id == -2) {
        int bid = blockIdx.x;
        printf("conflict: %d and %d\n", data->conflict[0], data->conflict[1]);
        printf("original_agent_constraint_range = (%d, %d)\n",
               original_agent_constraint_range.l,
               original_agent_constraint_range.r);
        printf(
            "Error in merging ec_cmp. bid = %d, agent_id = %d (%d, %d, %d, %d, "
            "%d) "
            "ec_range(%d, %d)\n",
            bid, agent_id, t, x1, y1, x2, y2, original_ec_range.l,
            original_ec_range.r);
        (*is_error) = true;
      } else if (larger_id == -1) {
        split_tid = 0;
      } else {
        split_tid = larger_id - original_ec_range.l;
      }
    }

    __syncthreads();
    if (*is_error) {
      return;
    }

    for (int i = tid; i < original_ec_range_size + 1; i += thread_num) {
      if (i < split_tid)
        ec_pool->Copy(original_ec_range.l + i, new_base_id + i);
      else if (i == split_tid)
        ec_pool->SetData(new_base_id + i, t, x1, y1, x2, y2);
      else
        ec_pool->Copy(original_ec_range.l + i - 1, new_base_id + i);
    }
    if (tid == 0) {
      agent_constraint_range_pool
          ->GetDataPtr(new_constraint_range_base_id + agent_id)
          ->ec =
          Range(new_base_id, new_base_id + (original_ec_range_size + 1) - 1);
    }
  }
  __syncthreads();
}


__global__ void GetFinishedTask(GPUCBSData *data, int *finished_task_id) {
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto *task_list = data->task_list;
  int size = task_list->GetSize();
  for (int i = tid; i < size; i+= thread_num) {
    auto task = task_list->GetData(i);
    if (task.state == TaskState::kFinished) {
      (*finished_task_id) = i;
    }
  }
}


__global__ void AssignNodeToTask(GPUCBSData *data, int *idle_block_id,
                                 int *current_node_id) {
  auto agent_constraint_range_pool = data->agent_constraint_range_pool;
  auto *task = data->task_list->GetDataPtr(*idle_block_id);
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  int agent_id = hl_node.replan_agent_id;
  auto &constraint_range = agent_constraint_range_pool->GetData(
      hl_node.agent_constraint_range.l + agent_id);
  task->hl_node_id = *current_node_id;
  task->agent_id = agent_id;
  task->vc_range = constraint_range.vc;
  task->ec_range = constraint_range.ec;
  task->cc_range = constraint_range.cc;

  task->state = TaskState::kNotInit;
}

__global__ void PushHLHeap(GPUCBSData *data, int *finish_task_id,
                           bool *is_out_of_memory,
                           int *low_level_node_num,
                           HLSplitChildReplanResult *audit_result) {
  int low_level_node_pool_entries =
      data->ll_node_pool->GetSize(*finish_task_id);
  *low_level_node_num = low_level_node_pool_entries;
  auto *hl_node_pool = data->hl_node_pool;
  auto *task = data->task_list->GetDataPtr(*finish_task_id);
  auto &hl_node = hl_node_pool->GetData(task->hl_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  if (agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).l ==
      -1) {
    // printf("low_level plan not successful\n");
    *low_level_node_num = -low_level_node_pool_entries - 1;
    if (audit_result != nullptr) {
      audit_result->parent_node_id = hl_node.parent_node_id;
      audit_result->parent_cost = hl_node.parent_cost;
      audit_result->child_node_id = task->hl_node_id;
      audit_result->child_index = hl_node.split_child_index;
      audit_result->child_cost = -1;
      audit_result->replan_agent_id = task->agent_id;
      audit_result->split_conflict_time = hl_node.split_conflict_time;
      audit_result->split_is_vertex_conflict =
          hl_node.split_is_vertex_conflict;
      audit_result->has_path = false;
    }
    task->state = TaskState::kIdle;
    return;
  }

  auto *hl_heap = data->hl_heap;
  bool res = hl_heap->Push(hl_node_pool, task->hl_node_id);
  // printf(
  //     "push hl_node[%d], max_time = %d , path range(%d, %d)\n",
  //     task->hl_node_id, hl_node_pool->GetData(task->hl_node_id).max_time,
  //     agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).l,
  //     agent_path_pool->GetData(hl_node.agent_path_range.l + task->agent_id).r);
  if (res == false) {
    printf("hl_heap is out of memory");
    *low_level_node_num = -low_level_node_pool_entries - 1;
    *is_out_of_memory = true;
    return;
  }
  if (audit_result != nullptr) {
    audit_result->parent_node_id = hl_node.parent_node_id;
    audit_result->parent_cost = hl_node.parent_cost;
    audit_result->child_node_id = task->hl_node_id;
    audit_result->child_index = hl_node.split_child_index;
    audit_result->child_cost = hl_node.cost;
    audit_result->replan_agent_id = task->agent_id;
    audit_result->split_conflict_time = hl_node.split_conflict_time;
    audit_result->split_is_vertex_conflict =
        hl_node.split_is_vertex_conflict;
    audit_result->has_path = true;
  }
  task->state = TaskState::kIdle;
}

__device__ int GetDir(int x1, int y1, int x2, int y2) {
  // __shared__ int dirx[5] = {1, 0, 0, -1, 0};
  // __shared__ int diry[5] = {0, 1, -1, 0, 0};
  if (x1 == x2) {
    if (y1 < y2) return 1;
    if (y1 > y2) return 2;
    return 4;
  }
  if (x1 < x2) return 0;
  return 3;
}

__global__ void GetFirstConflictTime(GPUCBSData *data, int *current_node_id,
                                     int *first_conflict_time) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;

  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  auto *path_pool = data->path_pool;
  int agent_num = hl_node.agent_path_range.Length();
  // printf("agent_num:%d\n", agent_num);
  auto *vo = data->vertex_occupancy;
  auto *eo = data->edge_occupancy;
  int base = hl_node.agent_path_range.l;
  // if (bid ==0 && tid == 0) {
  //   printf("hl_node[%d].max_time: %d\n", *current_node_id, hl_node.max_time);
  // }
  for (int t = bid; t<= hl_node.max_time; t+= block_num) {
    if (t * 2 >= *first_conflict_time) return;
    // printf("111\n");
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      // printf("222\n");
      auto &path_range =  agent_path_pool->GetData(base+agent);
      // printf("333\n");
      // range[0-5] max_time = 5, length = 6
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      // printf("path_range.l + t = %d\n", path_range.l + t);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      int res = vo->SetDataEx(bid, x, y, agent);
      // printf("bid: %d, tid: %d, path_range.l = %d, (%d, %d, %d):%d\n", blockIdx.x,tid, path_range.l, t, x, y, res);
      if (res != -1) {
        atomicMin(first_conflict_time, t * 2);
        // printf("vc by %d and %d at time=%d\n", res, agent,t);
        break;
      }
    }
    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base+agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      vo->SetData(bid, x, y, -1);
    }
    if (t * 2 + 1 >= *first_conflict_time) return;

    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base+agent);

      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        int res = eo->SetDataEx(bid, x1, y1, dir, agent);
        // printf("find time set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x1, y1, dir, res);
        if (res != -1) {
          atomicMin(first_conflict_time, t * 2+1);
          // printf("ec by %d and %d at time=%d\n", res, agent,t);
          break;
        }
        res = eo->SetDataEx(bid, x2, y2, 3 - dir, agent);
        // printf("find time set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x2, y2, 3- dir, res);
        if (res != -1) {
          atomicMin(first_conflict_time, t * 2+1);
          // printf("ec by %d and %d at time=%d\n", res, agent,t);
          break;
        }
      }
    }
    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base + agent);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        eo->SetData(bid, x1, y1, dir, -1);
        // printf("find time set -1 bid:%d, agent: %d, (%d, %d, %d) \n", bid, agent, x1, y1, dir);
        eo->SetData(bid, x2, y2, 3 - dir, -1);
        // printf("find time set -1 bid:%d, agent: %d, (%d, %d, %d) \n", bid, agent, x2, y2, 3- dir);
      }
    }
  }
}

__global__ void GetFirstConflict(GPUCBSData *data, int *current_node_id,
                                                   int *first_conflict_time,
                                                   bool *is_error) {
  int bid = blockIdx.x;
  int tid = threadIdx.x;
  int thread_num = blockDim.x;
  auto &hl_node = data->hl_node_pool->GetData(*current_node_id);
  auto *agent_path_pool = data->agent_path_pool;
  auto *path_pool = data->path_pool;
  int agent_num = hl_node.agent_path_range.Length();
  int t = *first_conflict_time / 2;
  int base = hl_node.agent_path_range.l;
  __shared__ int conflict_agents;
  if (tid == 0) {
    conflict_agents = 0;
  }
  __syncthreads();
  
  if (*first_conflict_time % 2 == 0) {
    // if (tid==0)
    //   printf("vertex_conflict\n");
    auto *vo = data->vertex_occupancy;
    for (int agent = tid; agent < agent_num; agent += thread_num) {
      if (conflict_agents != 0) break;
      auto &path_range =
          agent_path_pool->GetData(base + agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      int res = vo->SetDataEx(bid, x, y, agent);
      // printf("set time:%d, agent: %d, (%d, %d, %d) res=%d\n", t, agent, x, y,
      //        res);
      if (res != -1) {
        conflict_agents = (agent <<16) ^ res;
        break;
      }
    }
    __syncthreads();
    for (int agent = tid; agent < agent_num; agent += thread_num) {
      auto &path_range =
          agent_path_pool->GetData(base + agent);
      // if (path_range.l + t > path_range.r) continue;
      int id = min(path_range.l + t, path_range.r);
      int x = path_pool->GetX(id);
      int y = path_pool->GetY(id);
      vo->SetData(bid, x, y, -1);
    }
    if (tid == 0) {
        if (conflict_agents == 0) {
          printf("Cannot find conflict agents\n");
          (*is_error) = true;
        }
        data->conflict_state = ConflictState::kVertexConflict;
        int agent1 = (conflict_agents >> 16) & 0xFFFF;
        int agent2 = conflict_agents & 0xFFFF;
        auto &path_range = agent_path_pool->GetData(base + agent1);
        int id = min(path_range.l + t, path_range.r);
        int x = path_pool->GetX(id);
        int y = path_pool->GetY(id);
        data->conflict[0] = agent1;
        data->conflict[1] = agent2;
        data->conflict[2] = t;
        data->conflict[3] = x;
        data->conflict[4] = y;
    }
  } else {
    //  if (tid==0)
    //   printf("edge_conflict\n");
    auto *eo = data->edge_occupancy;
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      if (conflict_agents != 0) break;
      auto &path_range = agent_path_pool->GetData(base + agent);
      // printf("(%d, %d) %d\n", path_range.l, path_range.r, t);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        int res = eo->SetDataEx(bid, x1, y1, dir, agent);
        // printf("set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x1, y1, dir, res);
        if (res != -1) {
          // printf("eo1: bid:%d, conflict:%d && %d (%d,%d,%d)\n", bid, agent, res,
          //        x1, y1, dir);
          conflict_agents = (agent <<16) ^ res;
          break;
        }
        res = eo->SetDataEx(bid, x2, y2, 3 - dir, agent);
        // printf("set bid:%d, agent: %d, (%d, %d, %d) res=%d\n", bid, agent, x2, y2, 3 - dir, res);
        if (res != -1) {
          // printf("eo2: bid:%d, conflict:%d && %d (%d,%d,%d)\n", bid, agent, res,
          //        x2, y2, 3 - dir);
          conflict_agents = (agent <<16) ^ res;
          break;
        }
      }
    }

    __syncthreads();
    for (int agent = tid; agent< agent_num; agent+= thread_num) {
      auto &path_range =  agent_path_pool->GetData(base + agent);
      if (path_range.l + t + 1 > path_range.r) continue;
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      int dir = GetDir(x1, y1, x2, y2);
      if (dir != 4) {
        eo->SetData(bid, x1, y1, dir, -1);
        eo->SetData(bid, x2, y2, 3 - dir, -1);
      }
    }
    if (tid == 0) {
      if (conflict_agents == 0) {
        printf("Cannot find conflict agents\n");
        (*is_error) = true;
      }
      data->conflict_state = ConflictState::kEdgeConflict;
      int agent1 = (conflict_agents >> 16) & 0xFFFF;
      int agent2 = conflict_agents & 0xFFFF;
      auto &path_range = agent_path_pool->GetData(base + agent1);
      int x1 = path_pool->GetX(path_range.l + t);
      int y1 = path_pool->GetY(path_range.l + t);
      int x2 = path_pool->GetX(path_range.l + t + 1);
      int y2 = path_pool->GetY(path_range.l + t + 1);
      // printf("Final conflict agents: %d and %d\n", agent1, agent2);
      data->conflict[0] = agent1;
      data->conflict[1] = agent2;
      data->conflict[2] = t;
      data->conflict[3] = x1;
      data->conflict[4] = y1;
      data->conflict[5] = x2;
      data->conflict[6] = y2;
    }
  }
}

__global__ void GetSolution(int min_cost_node_id, GPUCBSData *data,
                            int *gpu_path_size, int *gpu_path) {
  int tid = threadIdx.x;
  int bid = blockIdx.x;
  int thread_num = blockDim.x;
  int block_num = gridDim.x;
  // printf("min_cost_node_id:%d\n", min_cost_node_id);
  auto &hl_node = data->hl_node_pool->GetData(min_cost_node_id);
  int agent_size = hl_node.agent_path_range.Length();
  for (int agent_id = bid; agent_id < agent_size; agent_id += block_num) {
    auto &range = data->agent_path_pool->GetData(
        hl_node.agent_path_range.l + agent_id);
    auto path_size = range.Length();
    int path_base = 2*PATH_CAPACITY*agent_id;
    // printf("agent_id: %d\n", agent_id);
    for (int i = tid; i < path_size; i += thread_num) {
      // printf("gpu_path[%d]: %d\n",  path_base + i * 2, data->path_pool->GetX(range.l + i));
      // printf("gpu_path[%d]: %d\n",  path_base + i * 2 + 1, data->path_pool->GetY(range.l + i));
      gpu_path[path_base + i * 2] = data->path_pool->GetX(range.l + i);
      gpu_path[path_base + i * 2 + 1] =
          data->path_pool->GetY(range.l + i);
    }
    if (tid == 0) {
      // printf("gpu_path_size[%d]: %d\n",  agent_id, path_size);
      gpu_path_size[agent_id] = path_size;
      // printf("ok!\n");
    }
  }
}

void GPUCBS::BuildSolution(const std::vector<Agent> &agents,
                               const int &min_cost_node_id, GPUCBSData *data,
                               std::vector<std::vector<Location>> *solution) {
  NEW_ARRAY(int, cpu_path, gpu_path, agents.size() * 2 * PATH_CAPACITY);
  NEW_ARRAY(int, cpu_path_size, gpu_path_size, agents.size());

  GetSolution<<<GRID_DIM, BLOCK_DIM>>>(min_cost_node_id, data, gpu_path_size,
                                gpu_path);
  
  CHECK(cudaMemcpy(cpu_path_size, gpu_path_size, agents.size() * sizeof(int),
                   cudaMemcpyDeviceToHost));
  CHECK(cudaMemcpy(cpu_path, gpu_path,
                   agents.size() * 2 * PATH_CAPACITY * sizeof(int),
                   cudaMemcpyDeviceToHost));
  // printf("finish gpu get solution\n");
  solution->clear();
  solution->resize(agents.size());
  for (size_t i = 0; i < agents.size(); i++) {
    int base = 2 * PATH_CAPACITY * i;
    for (int j = 0; j < cpu_path_size[i]; j++)
      (*solution)[i].emplace_back(
          Location(cpu_path[base + j * 2], cpu_path[base + j * 2 + 1]));
  }

  CHECK(cudaFree(gpu_path_size));
  delete cpu_path_size;
  CHECK(cudaFree(gpu_path));
  delete cpu_path;
}


bool GPUCBS::CoreSearch(const std::vector<Agent>& agents,
              std::vector<std::vector<Location>>* solution,
              GPUCBSData *data) {
  cudaEvent_t start, end;
  cudaEventCreate(&start); 
  cudaEventCreate(&end);  

  cudaEventRecord(start, 0);
  // Initialization Stage
  if (!BuildInitialNode(agents, data)) {
    Statistics::GetInstance().SetGACBSTimedOut(false);
    if (collect_diagnostics_) {
      Statistics::GetInstance().SetHighLevelConflictImpactAudit(
          HighLevelConflictImpactAudit{});
    }
    cudaEventDestroy(start);
    cudaEventDestroy(end);
    return false;
  }
  cudaEventRecord(end, 0);
  cudaEventSynchronize(end);
  float run_time;
  cudaEventElapsedTime(&run_time, start, end);
  Statistics::GetInstance().AddInitlizeTime(run_time/1000.0);

  NEW_BASE_TYPE(int, cpu_current_hl_node_id, gpu_current_hl_node_id);
  NEW_BASE_TYPE(int, cpu_idle_block_id, gpu_idle_block_id);
  bool* gpu_is_error;
  CHECK(cudaMalloc(&gpu_is_error, sizeof(bool)));
  CHECK(cudaMemset(gpu_is_error, 0, sizeof(bool)));
  NEW_BASE_TYPE(int, cpu_status, gpu_status);
  NEW_BASE_TYPE(int, cpu_current_cost, gpu_current_cost);
  NEW_BASE_TYPE(bool, cpu_is_have_work_task, gpu_is_have_work_task);
  NEW_BASE_TYPE(int, cpu_first_conflict_time, gpu_first_conflict_time);
  NEW_BASE_TYPE(int, cpu_finish_task_id, gpu_finish_task_id);
  NEW_BASE_TYPE(int, cpu_low_level_node_num, gpu_low_level_node_num);
  HLSplitChildReplanResult *gpu_split_child_result = nullptr;
  HLSplitImpactCollector split_impact_collector;
  if (collect_diagnostics_) {
    CHECK(cudaMalloc(&gpu_split_child_result,
                     sizeof(HLSplitChildReplanResult)));
  }

  int min_cost = 2147483647;
  int min_cost_node_id = -1;
  bool timed_out = false;
  bool out_of_memory = false;
  const auto record_memory_failure = [&out_of_memory](
                                       GACBSMemoryFailure failure,
                                       const char* stage) {
    if (failure == GACBSMemoryFailure::kNone) return false;
    RecordGACBSMemoryFailure(failure, stage);
    out_of_memory = true;
    return true;
  };
  const auto search_start = std::chrono::steady_clock::now();
  const auto time_limit_reached = [this, &search_start]() {
    return time_limit_seconds_ > 0.0 &&
           std::chrono::duration_cast<std::chrono::duration<double>>(
               std::chrono::steady_clock::now() - search_start)
                   .count() >= time_limit_seconds_;
  };
  while (!timed_out) {
    if (time_limit_reached()) {
      timed_out = true;
      break;
    }
    InitDataForEachIteration<<<1, 1>>>(data);
    while (true) {
      if (time_limit_reached()) {
        timed_out = true;
        break;
      }
      // Allocation Stage
      CHECK(cudaMemset(gpu_idle_block_id, 255, sizeof(int)));
      CHECK(cudaMemset(gpu_is_have_work_task, 0, sizeof(bool)));
      GetIdleTask<<<1, BLOCK_DIM>>>(data, gpu_idle_block_id,
                                     gpu_is_have_work_task);
      CHECK(cudaMemcpy(&cpu_idle_block_id, gpu_idle_block_id, sizeof(int),
                       cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_is_have_work_task, gpu_is_have_work_task,
                       sizeof(bool), cudaMemcpyDeviceToHost));
      if (cpu_idle_block_id < 0) break;
      GetHLNode<<<1, 1>>>(data, gpu_current_cost, gpu_current_hl_node_id,
                          gpu_status);
      CHECK(cudaMemcpy(&cpu_current_hl_node_id, gpu_current_hl_node_id,
                       sizeof(int), cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_status, gpu_status, sizeof(int),
                       cudaMemcpyDeviceToHost));
      CHECK(cudaMemcpy(&cpu_current_cost, gpu_current_cost, sizeof(int),
                       cudaMemcpyDeviceToHost));
      if (cpu_status == 0) {
        break;
      }
      if (cpu_status == 1) {
        Statistics::GetInstance().AddHighLevelHeapPop();
        if (cpu_current_cost >= min_cost) {
          Statistics::GetInstance().AddHighLevelHeapCostBoundClear();
          ClearHeap<<<1, 1>>>(data);
          break;
        }
        Statistics::GetInstance().AddHighLevelConflictCheck();
        CHECK(cudaMemset(gpu_is_have_work_task, 0, sizeof(bool)));
        cudaEventRecord(start, 0); 
        InitFirstConflictTime<<<1, 1>>>(gpu_first_conflict_time);
        GetFirstConflictTime<<<GRID_DIM, BLOCK_DIM>>>(
            data, gpu_current_hl_node_id, gpu_first_conflict_time);
        CHECK(cudaMemcpy(&cpu_first_conflict_time, gpu_first_conflict_time,
                         sizeof(int), cudaMemcpyDeviceToHost));
        // puts("777");
        // printf("  cpu_first_conflict_time:%d type= %d\n", 
        //        cpu_first_conflict_time / 2, cpu_first_conflict_time % 2);
        if (cpu_first_conflict_time == INT_MAX) {
          Statistics::GetInstance().AddHighLevelConflictFreeNode();
          cudaEventRecord(end, 0);
          cudaEventSynchronize(end);
          float run_time;
          cudaEventElapsedTime(&run_time, start, end);
          Statistics::GetInstance().AddConflictTime(run_time/1000.0);
          min_cost = cpu_current_cost;
          min_cost_node_id = cpu_current_hl_node_id;
          // printf("found solution: %d %d", min_cost, min_cost_node_id);
          continue;
        }
        GetFirstConflict<<<1, BLOCK_DIM>>>(data, gpu_current_hl_node_id,
                                                  gpu_first_conflict_time,
                                                  gpu_is_error);
        if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                  "first_conflict")) {
          break;
        }
        cudaEventRecord(end, 0);
        cudaEventSynchronize(end);
        float run_time;
        cudaEventElapsedTime(&run_time, start, end);
        Statistics::GetInstance().AddConflictTime(run_time/1000.0);
        Statistics::GetInstance().AddHighLevelSplit(
            cpu_first_conflict_time % 2 == 0, cpu_first_conflict_time / 2);
        if (collect_diagnostics_) {
          split_impact_collector.RegisterSplit(
              cpu_current_hl_node_id, cpu_current_cost,
              cpu_first_conflict_time % 2 == 0,
              cpu_first_conflict_time / 2);
        }

        BuildNewHLNode<<<2, BLOCK_DIM>>>(data, cpu_current_hl_node_id,
                                         gpu_current_hl_node_id, gpu_is_error);
        if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                  "high_level_child")) {
          break;
        }
        Statistics::GetInstance().AddHighLevelChildrenCreated(2);
      } else {
        Statistics::GetInstance().AddHighLevelBufferNodeSelected();
        if (cpu_current_cost >= min_cost) {
          Statistics::GetInstance().AddHighLevelBufferCostBoundSkip();
          continue;
        }
      }
      AssignNodeToTask<<<1, 1>>>(data, gpu_idle_block_id,
                                 gpu_current_hl_node_id);
      Statistics::GetInstance().AddLowLevelReplanTaskAssigned();
    }
    if (timed_out || out_of_memory) break;
    if (!cpu_is_have_work_task) break;
    cudaEventRecord(start, 0);
    // Calculation Stage
    Work<<<GRID_DIM, BLOCK_DIM>>>(false, data, gpu_is_error);
    cudaEventRecord(end, 0);
    cudaEventSynchronize(end);
    float run_time;
    cudaEventElapsedTime(&run_time, start, end);
    Statistics::GetInstance().AddLowLevelSearchTime(run_time/1000.0);
    Statistics::GetInstance().AddLowLevelSearchBatch();
    if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                              "low_level_replan")) {
      break;
    }
    if (time_limit_reached()) {
      timed_out = true;
      break;
    }
    // Filling Stage
    while (true) {
      if (time_limit_reached()) {
        timed_out = true;
        break;
      }
      CHECK(cudaMemset(gpu_finish_task_id, 255, sizeof(int)));
      GetFinishedTask<<<1, BLOCK_DIM>>>(data, gpu_finish_task_id);
      CHECK(cudaMemcpy(&cpu_finish_task_id, gpu_finish_task_id,
                         sizeof(int), cudaMemcpyDeviceToHost));
      if (cpu_finish_task_id < 0) break;
      PushHLHeap<<<1, 1>>>(data, gpu_finish_task_id, gpu_is_error,
                           gpu_low_level_node_num, gpu_split_child_result);
      CHECK(cudaMemcpy(&cpu_low_level_node_num, gpu_low_level_node_num,
                         sizeof(int), cudaMemcpyDeviceToHost));
      const bool cpu_low_level_task_has_path = cpu_low_level_node_num >= 0;
      const int cpu_low_level_node_pool_entries =
          cpu_low_level_task_has_path ? cpu_low_level_node_num :
          -cpu_low_level_node_num - 1;
      Statistics::GetInstance().AddLowLevelReplanTaskCompleted(
          cpu_low_level_task_has_path, cpu_low_level_node_pool_entries);
      if (collect_diagnostics_) {
        HLSplitChildReplanResult cpu_split_child_result;
        CHECK(cudaMemcpy(&cpu_split_child_result, gpu_split_child_result,
                         sizeof(HLSplitChildReplanResult),
                         cudaMemcpyDeviceToHost));
        split_impact_collector.RecordChild(cpu_split_child_result);
      }
      if (record_memory_failure(CheckGACBSMemoryFailure(gpu_is_error),
                                "high_level_heap")) {
        break;
      }
    }
    if (out_of_memory) break;
  }
  Statistics::GetInstance().SetGACBSTimedOut(timed_out);
  if (collect_diagnostics_) {
    Statistics::GetInstance().SetHighLevelConflictImpactAudit(
        split_impact_collector.Finalize());
    Statistics::GetInstance().SetHighLevelConflictImpactSamples(
        split_impact_collector.samples());
  }
  if (!timed_out && !out_of_memory && min_cost_node_id != -1) {
    BuildSolution(agents, min_cost_node_id, data, solution);
    
    #ifdef CONSTRAINT_CHECK 
    {
      printf("\n\n\nfinal check\n");
      NEW_BASE_TYPE(int, cpu_min_cost_node_id, gpu_min_cost_node_id);
      CHECK(cudaMemcpy(gpu_min_cost_node_id, &min_cost_node_id,
                          sizeof(int), cudaMemcpyHostToDevice));
      GetFirstConflictTime<<<GRID_DIM, BLOCK_DIM>>>(
              data, gpu_min_cost_node_id, gpu_first_conflict_time);
      CHECK(cudaMemcpy(&cpu_first_conflict_time, gpu_first_conflict_time,
                          sizeof(int), cudaMemcpyDeviceToHost));
      cudaFree(gpu_min_cost_node_id);
      printf("First conflict time: %d\n", cpu_first_conflict_time);
    }
    #endif 
  }

  CHECK(cudaFree(gpu_current_hl_node_id));
  CHECK(cudaFree(gpu_idle_block_id));
  CHECK(cudaFree(gpu_is_error));
  CHECK(cudaFree(gpu_status));
  CHECK(cudaFree(gpu_current_cost));
  CHECK(cudaFree(gpu_is_have_work_task));
  CHECK(cudaFree(gpu_first_conflict_time));
  CHECK(cudaFree(gpu_finish_task_id));
  CHECK(cudaFree(gpu_low_level_node_num));
  if (gpu_split_child_result != nullptr) {
    CHECK(cudaFree(gpu_split_child_result));
  }
  cudaEventDestroy(start);  // 销毁开始事件
  cudaEventDestroy(end); 
  // printf("886 successfully\n");
  return !timed_out && !out_of_memory && min_cost_node_id != -1;
}
};
