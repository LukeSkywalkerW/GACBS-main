#pragma once
#include <driver_types.h>

#include "stdio.h"
#define CHECK(call)                                                   \
  {                                                                   \
    const cudaError_t error_code = call;                              \
    if (error_code != cudaSuccess) {                                  \
      printf("CUDA Error:\n");                                        \
      printf("    File:       %s\n", __FILE__);                       \
      printf("    Line:       %d\n", __LINE__);                       \
      printf("    Error code: %d\n", error_code);                     \
      printf("    Error text: %s\n", cudaGetErrorString(error_code)); \
      exit(1);                                                        \
    }                                                                 \
  }



#define NEW1(T, data, name, i)                            \
  T name##_cpu_tmp(i);                                    \
  CHECK(cudaMalloc(&(data.name), sizeof(T)));             \
  CHECK(cudaMemcpy(data.name, &name##_cpu_tmp, sizeof(T), \
                   cudaMemcpyHostToDevice));

#define NEW2(T, data, name, i, j)                         \
  T name##_cpu_tmp(i, j);                                 \
  CHECK(cudaMalloc(&(data.name), sizeof(T)));             \
  CHECK(cudaMemcpy(data.name, &name##_cpu_tmp, sizeof(T), \
                   cudaMemcpyHostToDevice));

#define NEW3(T, data, name, i, j, k)                        \
  T name##_cpu_tmp(i, j, k);                                \
  CHECK(cudaMalloc(&(data.name), sizeof(T)));               \
  CHECK(cudaMemcpy(data.name, &name##_cpu_tmp, sizeof(T),   \
                   cudaMemcpyHostToDevice));

#define NEW4(T, data, name, i, j, k, t)                      \
  T name##_cpu_tmp(i, j, k, t);                              \
  CHECK(cudaMalloc(&(data.name), sizeof(T)));                \
  CHECK(cudaMemcpy(data.name, &name##_cpu_tmp, sizeof(T),    \
                   cudaMemcpyHostToDevice));

#define NEW_ARRAY(T, cpu_name, gpu_name, num)                \
  T *cpu_name = new T[num];                                  \
  T* gpu_name;                                               \
  CHECK(cudaMalloc(&gpu_name, (num) * sizeof(T)));          

#define NEW_MIX_CBS_DATA(T, data_ptr, cpu_data)              \
  T *data_ptr;                                               \
  CHECK(cudaMalloc(&(data_ptr), sizeof(T)));                 \
  cudaMemcpy(data_ptr, cpu_data, sizeof(T), cudaMemcpyHostToDevice);

#define NEW_ENV(data, name, cpu_env)                                         \
  GPUEnv gpu_env_tmp(cpu_env.dimx(), cpu_env.dimy(), cpu_env.is_obstacle()); \
  CHECK(cudaMalloc(&(data.name), sizeof(GPUEnv)));                           \
  cudaMemcpy(data.name, &gpu_env_tmp, sizeof(GPUEnv), cudaMemcpyHostToDevice);

#define NEW_MIX_CBS_CONSTRAINTS(T, data_ptr, name, cpu_name) \
  T name##_tmp = T(cpu_name);                                \
  CHECK(cudaMalloc(&(data_ptr->name), sizeof(T)));           \
  cudaMemcpy(data_ptr->name, &name##_tmp, sizeof(T), cudaMemcpyHostToDevice);

#define NEW_BASE_TYPE(T, cpu_data, gpu_data) \
  T cpu_data;                                \
  T* gpu_data;                               \
  CHECK(cudaMalloc(&gpu_data, sizeof(T)));   \
  CHECK(cudaMemset(gpu_data, 0, sizeof(T)));

#define ERROR_CHECK(cpu_data, gpu_data, msg)                                  \
  CHECK(                                                                      \
      cudaMemcpy(&cpu_data, gpu_data, sizeof(bool), cudaMemcpyDeviceToHost)); \
  if (cpu_data) {                                                             \
    printf(msg);                                                              \
    exit(1);                                                                  \
  }

#define NEW_CURAND_STATES(data, name, num)                            \
  CHECK(cudaMalloc(&(data.name), (num) * sizeof(curandState)));


#define NEW_GPU_CBS_DATA(T, data_ptr, cpu_data)              \
  T *data_ptr;                                               \
  CHECK(cudaMalloc(&(data_ptr), sizeof(T)));                 \
  cudaMemcpy(data_ptr, &cpu_data, sizeof(T), cudaMemcpyHostToDevice);


  
