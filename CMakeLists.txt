cmake_minimum_required(VERSION 3.10)

project(gpu_cbs)

option(GACBS_GPU_ONLY "Build only GACBS GPU algorithms" OFF)

# 设置C++编译选项
set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(GACBS_CUDA_ARCH "60" CACHE STRING "CUDA SM architecture used to build GACBS (for example: 60, 89)")
set(GACBS_POOL_SCALE "1.0" CACHE STRING "Multiplier for fixed GPU search-pool capacities (for example: 1.0, 1.4)")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS}; -arch=sm_${GACBS_CUDA_ARCH}; -std=c++14")
add_definitions(-DGACBS_POOL_SCALE=${GACBS_POOL_SCALE})

get_filename_component(ROOT_DIR "${CMAKE_CURRENT_LIST_DIR}" ABSOLUTE)
include_directories(${ROOT_DIR})
if(NOT GACBS_GPU_ONLY)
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
endif()
# 查找CUDA
find_package(CUDA REQUIRED)
find_package(Boost 1.58 REQUIRED COMPONENTS program_options)
find_package(yaml-cpp CONFIG REQUIRED)
if(NOT TARGET yaml-cpp::yaml-cpp AND TARGET yaml-cpp)
    add_library(yaml-cpp::yaml-cpp ALIAS yaml-cpp)
endif()


if(DEFINED GRID_DIM)
    add_definitions(-DGRID_DIM=${GRID_DIM})
    add_definitions(-DBLOCK_DIM=${BLOCK_DIM})
endif()

if(NOT GACBS_GPU_ONLY)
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
endif()

if(GACBS_GPU_ONLY)
    set(CUDA_SOURCES main.cu alg/gpu_cbs/gpu_cbs.cu)
else()
    set(CUDA_SOURCES
        main.cu
        alg/gpu_cbs/gpu_cbs.cu
        alg/cbsh2/cbsh2_algorithm.cpp
        alg/cbsh2/cbsh2_runner.cpp
        alg/lib_multi_robot_planning/baseline_algorithms.cpp
        alg/paper_cpucbs/paper_cpucbs.cpp
        ${CBSH2_RTC_SOURCES}
    )
endif()

cuda_add_executable(main ${CUDA_SOURCES})
if(GACBS_GPU_ONLY)
    target_compile_definitions(main PRIVATE GACBS_GPU_ONLY=1)
endif()
target_link_libraries(main 
  ${Boost_LIBRARIES}
  yaml-cpp::yaml-cpp
)


# cuda_add_executable(test test.cu)
