#!/usr/bin/env bash
set -u

output_path="${1:-results/rtx4090d-environment.txt}"
executable_path="${2:-}"
output_dir="$(dirname -- "$output_path")"
mkdir -p -- "$output_dir"

probe_dir="$(mktemp -d)"
cleanup() {
  rm -rf -- "$probe_dir"
}
trap cleanup EXIT

{
  echo "capture_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "hostname=$(hostname)"
  echo
  echo "[system]"
  uname -a
  if [[ -r /etc/os-release ]]; then
    cat /etc/os-release
  fi

  echo
  echo "[nvidia-smi-summary]"
  if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi
    echo
    echo "[nvidia-smi-query]"
    nvidia-smi \
      --query-gpu=timestamp,name,uuid,driver_version,memory.total,pstate,persistence_mode,power.draw,power.limit,power.default_limit,power.max_limit,clocks.current.sm,clocks.current.memory \
      --format=csv,noheader,nounits
    echo
    echo "[nvidia-smi-power-performance]"
    nvidia-smi -q -d POWER,PERFORMANCE
  else
    echo "AUTHOR_INPUT_NEEDED: nvidia-smi was not found."
  fi

  echo
  echo "[cuda-toolkit]"
  if command -v nvcc >/dev/null 2>&1; then
    command -v nvcc
    nvcc --version
    if [[ -e /usr/local/cuda ]]; then
      readlink -f /usr/local/cuda
    fi

    cat > "$probe_dir/cuda_version_probe.cu" <<'CUDA_PROBE'
#include <cuda.h>
#include <cuda_runtime_api.h>
#include <cstdio>

static void print_version(const char* label, int version) {
  std::printf("%s=%d.%d\n", label, version / 1000, (version % 1000) / 10);
}

int main() {
  int driver_version = 0;
  int runtime_version = 0;
  cudaError_t runtime_status = cudaRuntimeGetVersion(&runtime_version);
  CUresult driver_status = cuDriverGetVersion(&driver_version);
  if (driver_status == CUDA_SUCCESS) {
    print_version("cuda_driver_api_version", driver_version);
  } else {
    std::printf("cuda_driver_api_version_error=%d\n", static_cast<int>(driver_status));
  }
  if (runtime_status == cudaSuccess) {
    print_version("cuda_runtime_api_version", runtime_version);
  } else {
    std::printf("cuda_runtime_api_version_error=%s\n", cudaGetErrorString(runtime_status));
  }
  return (driver_status == CUDA_SUCCESS && runtime_status == cudaSuccess) ? 0 : 1;
}
CUDA_PROBE
    if nvcc "$probe_dir/cuda_version_probe.cu" -lcuda -o "$probe_dir/cuda_version_probe"; then
      echo
      echo "[cuda-runtime-probe]"
      "$probe_dir/cuda_version_probe"
    else
      echo "AUTHOR_INPUT_NEEDED: CUDA runtime probe did not compile."
    fi
  else
    echo "AUTHOR_INPUT_NEEDED: nvcc was not found; toolkit/runtime versions were not captured."
  fi

  echo
  echo "[experiment-executable]"
  if [[ -n "$executable_path" && -f "$executable_path" ]]; then
    sha256sum -- "$executable_path"
    ldd "$executable_path" 2>&1 || true
  else
    echo "AUTHOR_INPUT_NEEDED: pass the experiment executable as the second argument."
  fi
} > "$output_path"

sha256sum -- "$output_path"
echo "Environment evidence written to: $output_path"
