#pragma once

class Statistics {
 public:
  Statistics() {
    low_level_search_time_ = 0;
    conflict_time_ = 0;
    initialize_time_ = 0;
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


  static Statistics& GetInstance(void) {
    static Statistics this_singleton;
    return this_singleton;
  }
  double conflict_time() const {return conflict_time_;}
  double low_level_search_time() const {return low_level_search_time_;}
  double initialize_time() const {return initialize_time_;}

 private:
  double low_level_search_time_;
  double conflict_time_;
  double initialize_time_;
};