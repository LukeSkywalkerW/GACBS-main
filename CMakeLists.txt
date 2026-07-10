cmake_minimum_required(VERSION 3.10)

project(gpu_cbs)

# 设置C++编译选项
set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS}; -arch=sm_60; -std=c++14")

get_filename_component(ROOT_DIR "${CMAKE_CURRENT_LIST_DIR}" ABSOLUTE)
include_directories(${ROOT_DIR})
set(LIBMULTIROBOTPLANNING_ROOT "D:/projects/libMultiRobotPlanning-main" CACHE PATH "Path to libMultiRobotPlanning")
if(EXISTS "${LIBMULTIROBOTPLANNING_ROOT}/include/libMultiRobotPlanning/cbs.hpp")
    include_directories("${LIBMULTIROBOTPLANNING_ROOT}/include")
else()
    message(FATAL_ERROR "libMultiRobotPlanning headers not found under ${LIBMULTIROBOTPLANNING_ROOT}/include")
endif()
set(CBSH2_RTC_ROOT "D:/projects/CBSH2-RTC-main" CACHE PATH "Path to CBSH2-RTC")
if(EXISTS "${CBSH2_RTC_ROOT}/inc/CBS.h")
    include_directories("${CBSH2_RTC_ROOT}/inc")
else()
    message(FATAL_ERROR "CBSH2-RTC headers not found under ${CBSH2_RTC_ROOT}/inc")
endif()
# 查找CUDA
find_package(CUDA REQUIRED)
find_package(Boost 1.58 REQUIRED COMPONENTS program_options)
find_package(yaml-cpp CONFIG REQUIRED)


if(DEFINED GRID_DIM)
    add_definitions(-DGRID_DIM=${GRID_DIM})
    add_definitions(-DBLOCK_DIM=${BLOCK_DIM})
endif()

set(CBSH2_RTC_SOURCES
    "${CBSH2_RTC_ROOT}/src/CBS.cpp"
    "${CBSH2_RTC_ROOT}/src/CBSHeuristic.cpp"
    "${CBSH2_RTC_ROOT}/src/CBSNode.cpp"
    "${CBSH2_RTC_ROOT}/src/common.cpp"
    "${CBSH2_RTC_ROOT}/src/Conflict.cpp"
    "${CBSH2_RTC_ROOT}/src/ConstraintPropagation.cpp"
    "${CBSH2_RTC_ROOT}/src/ConstraintTable.cpp"
    "${CBSH2_RTC_ROOT}/src/CorridorReasoning.cpp"
    "${CBSH2_RTC_ROOT}/src/IncrementalPairwiseMutexPropagation.cpp"
    "${CBSH2_RTC_ROOT}/src/Instance.cpp"
    "${CBSH2_RTC_ROOT}/src/MDD.cpp"
    "${CBSH2_RTC_ROOT}/src/MutexReasoning.cpp"
    "${CBSH2_RTC_ROOT}/src/RectangleReasoning.cpp"
    "${CBSH2_RTC_ROOT}/src/ReservationTable.cpp"
    "${CBSH2_RTC_ROOT}/src/SingleAgentSolver.cpp"
    "${CBSH2_RTC_ROOT}/src/SIPP.cpp"
    "${CBSH2_RTC_ROOT}/src/SpaceTimeAStar.cpp"
)

set_source_files_properties(
    ${CBSH2_RTC_SOURCES}
    alg/cbsh2/cbsh2_runner.cpp
    PROPERTIES COMPILE_DEFINITIONS "Conflict=CBSH2RTCConflict"
)

set(CUDA_SOURCES
    main.cu
    alg/gpu_cbs/gpu_cbs.cu
    alg/cbsh2/cbsh2_algorithm.cpp
    alg/cbsh2/cbsh2_runner.cpp
    alg/cbs/cbs_algorithm.cpp
    alg/lib_multi_robot_planning/baseline_algorithms.cpp
    ${CBSH2_RTC_SOURCES}
)

cuda_add_executable(main ${CUDA_SOURCES})
target_link_libraries(main 
  ${Boost_LIBRARIES}
  yaml-cpp::yaml-cpp
)


# cuda_add_executable(test test.cu)
