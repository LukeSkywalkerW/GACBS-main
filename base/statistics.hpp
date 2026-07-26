#pragma once

#include <cstdint>

class Statistics {
 public:
  Statistics() { Reset(); }

  // GACBS is normally invoked once per process, but an explicit reset keeps
  // diagnostics correct when a test or embedding invokes it repeatedly.
  void Reset() {
    low_level_search_time_ = 0;
    conflict_time_ = 0;
    initialize_time_ = 0;

    initial_low_level_task_count_ = 0;
    high_level_heap_pop_count_ = 0;
    high_level_buffer_selected_count_ = 0;
    high_level_conflict_check_count_ = 0;
    high_level_conflict_free_count_ = 0;
    high_level_split_count_ = 0;
    high_level_vertex_conflict_count_ = 0;
    high_level_edge_conflict_count_ = 0;
    high_level_children_created_count_ = 0;
    high_level_heap_cost_bound_clear_count_ = 0;
    high_level_buffer_cost_bound_skip_count_ = 0;
    first_conflict_time_sum_ = 0;
    first_conflict_time_max_ = 0;

    low_level_replan_task_assigned_count_ = 0;
    low_level_search_batch_count_ = 0;
    low_level_replan_task_completed_count_ = 0;
    low_level_replan_task_succeeded_count_ = 0;
    low_level_replan_task_infeasible_count_ = 0;
    low_level_replan_node_count_ = 0;
    low_level_replan_node_count_max_ = 0;

    high_level_node_pool_size_ = 0;
    agent_constraint_range_pool_size_ = 0;
    agent_path_pool_size_ = 0;
    vertex_constraint_pool_size_ = 0;
    edge_constraint_pool_size_ = 0;
  }

  void AddLowLevelSearchTime(double time) {
    low_level_search_time_+=time;
  }
  void AddConflictTime(double time) {
    conflict_time_+=time;
  }
  void AddInitlizeTime(double time) {
    initialize_time_+=time;
  }

  void SetInitialLowLevelTaskCount(std::uint64_t count) {
    initial_low_level_task_count_ = count;
  }
  void AddHighLevelHeapPop() { ++high_level_heap_pop_count_; }
  void AddHighLevelBufferNodeSelected() {
    ++high_level_buffer_selected_count_;
  }
  void AddHighLevelConflictCheck() { ++high_level_conflict_check_count_; }
  void AddHighLevelConflictFreeNode() { ++high_level_conflict_free_count_; }
  void AddHighLevelSplit(bool is_vertex_conflict, int conflict_time) {
    ++high_level_split_count_;
    if (is_vertex_conflict) {
      ++high_level_vertex_conflict_count_;
    } else {
      ++high_level_edge_conflict_count_;
    }
    first_conflict_time_sum_ += static_cast<std::uint64_t>(conflict_time);
    if (static_cast<std::uint64_t>(conflict_time) > first_conflict_time_max_) {
      first_conflict_time_max_ = static_cast<std::uint64_t>(conflict_time);
    }
  }
  void AddHighLevelChildrenCreated(std::uint64_t count) {
    high_level_children_created_count_ += count;
  }
  void AddHighLevelHeapCostBoundClear() {
    ++high_level_heap_cost_bound_clear_count_;
  }
  void AddHighLevelBufferCostBoundSkip() {
    ++high_level_buffer_cost_bound_skip_count_;
  }
  void AddLowLevelReplanTaskAssigned() {
    ++low_level_replan_task_assigned_count_;
  }
  void AddLowLevelSearchBatch() { ++low_level_search_batch_count_; }
  void AddLowLevelReplanTaskCompleted(bool has_path, int low_level_node_count) {
    ++low_level_replan_task_completed_count_;
    if (has_path) {
      ++low_level_replan_task_succeeded_count_;
    } else {
      ++low_level_replan_task_infeasible_count_;
    }
    const std::uint64_t node_count =
        low_level_node_count < 0 ? 0 :
        static_cast<std::uint64_t>(low_level_node_count);
    low_level_replan_node_count_ += node_count;
    if (node_count > low_level_replan_node_count_max_) {
      low_level_replan_node_count_max_ = node_count;
    }
  }
  void SetHighLevelResourceUsage(int high_level_node_pool_size,
                                 int agent_constraint_range_pool_size,
                                 int agent_path_pool_size,
                                 int vertex_constraint_pool_size,
                                 int edge_constraint_pool_size) {
    high_level_node_pool_size_ =
        high_level_node_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(high_level_node_pool_size);
    agent_constraint_range_pool_size_ =
        agent_constraint_range_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(agent_constraint_range_pool_size);
    agent_path_pool_size_ = agent_path_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(agent_path_pool_size);
    vertex_constraint_pool_size_ = vertex_constraint_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(vertex_constraint_pool_size);
    edge_constraint_pool_size_ = edge_constraint_pool_size < 0 ? 0 :
        static_cast<std::uint64_t>(edge_constraint_pool_size);
  }


  static Statistics& GetInstance(void) {
    static Statistics this_singleton;
    return this_singleton;
  }
  double conflict_time() const {return conflict_time_;}
  double low_level_search_time() const {return low_level_search_time_;}
  double initialize_time() const {return initialize_time_;}
  std::uint64_t initial_low_level_task_count() const {
    return initial_low_level_task_count_;
  }
  std::uint64_t high_level_heap_pop_count() const {
    return high_level_heap_pop_count_;
  }
  std::uint64_t high_level_buffer_selected_count() const {
    return high_level_buffer_selected_count_;
  }
  std::uint64_t high_level_conflict_check_count() const {
    return high_level_conflict_check_count_;
  }
  std::uint64_t high_level_conflict_free_count() const {
    return high_level_conflict_free_count_;
  }
  std::uint64_t high_level_split_count() const { return high_level_split_count_; }
  std::uint64_t high_level_vertex_conflict_count() const {
    return high_level_vertex_conflict_count_;
  }
  std::uint64_t high_level_edge_conflict_count() const {
    return high_level_edge_conflict_count_;
  }
  std::uint64_t high_level_children_created_count() const {
    return high_level_children_created_count_;
  }
  std::uint64_t high_level_heap_cost_bound_clear_count() const {
    return high_level_heap_cost_bound_clear_count_;
  }
  std::uint64_t high_level_buffer_cost_bound_skip_count() const {
    return high_level_buffer_cost_bound_skip_count_;
  }
  std::uint64_t first_conflict_time_sum() const {
    return first_conflict_time_sum_;
  }
  std::uint64_t first_conflict_time_max() const {
    return first_conflict_time_max_;
  }
  std::uint64_t low_level_replan_task_assigned_count() const {
    return low_level_replan_task_assigned_count_;
  }
  std::uint64_t low_level_search_batch_count() const {
    return low_level_search_batch_count_;
  }
  std::uint64_t low_level_replan_task_completed_count() const {
    return low_level_replan_task_completed_count_;
  }
  std::uint64_t low_level_replan_task_succeeded_count() const {
    return low_level_replan_task_succeeded_count_;
  }
  std::uint64_t low_level_replan_task_infeasible_count() const {
    return low_level_replan_task_infeasible_count_;
  }
  std::uint64_t low_level_replan_node_count() const {
    return low_level_replan_node_count_;
  }
  std::uint64_t low_level_replan_node_count_max() const {
    return low_level_replan_node_count_max_;
  }
  std::uint64_t high_level_node_pool_size() const {
    return high_level_node_pool_size_;
  }
  std::uint64_t agent_constraint_range_pool_size() const {
    return agent_constraint_range_pool_size_;
  }
  std::uint64_t agent_path_pool_size() const {
    return agent_path_pool_size_;
  }
  std::uint64_t vertex_constraint_pool_size() const {
    return vertex_constraint_pool_size_;
  }
  std::uint64_t edge_constraint_pool_size() const {
    return edge_constraint_pool_size_;
  }

 private:
  double low_level_search_time_;
  double conflict_time_;
  double initialize_time_;

  std::uint64_t initial_low_level_task_count_;
  std::uint64_t high_level_heap_pop_count_;
  std::uint64_t high_level_buffer_selected_count_;
  std::uint64_t high_level_conflict_check_count_;
  std::uint64_t high_level_conflict_free_count_;
  std::uint64_t high_level_split_count_;
  std::uint64_t high_level_vertex_conflict_count_;
  std::uint64_t high_level_edge_conflict_count_;
  std::uint64_t high_level_children_created_count_;
  std::uint64_t high_level_heap_cost_bound_clear_count_;
  std::uint64_t high_level_buffer_cost_bound_skip_count_;
  std::uint64_t first_conflict_time_sum_;
  std::uint64_t first_conflict_time_max_;

  std::uint64_t low_level_replan_task_assigned_count_;
  std::uint64_t low_level_search_batch_count_;
  std::uint64_t low_level_replan_task_completed_count_;
  std::uint64_t low_level_replan_task_succeeded_count_;
  std::uint64_t low_level_replan_task_infeasible_count_;
  std::uint64_t low_level_replan_node_count_;
  std::uint64_t low_level_replan_node_count_max_;

  std::uint64_t high_level_node_pool_size_;
  std::uint64_t agent_constraint_range_pool_size_;
  std::uint64_t agent_path_pool_size_;
  std::uint64_t vertex_constraint_pool_size_;
  std::uint64_t edge_constraint_pool_size_;
};
