# RTX 3070 benchmark

From Windows Command Prompt in the project root, run `gpu.cmd`. Use the NVIDIA CUDA Toolkit with nvcc and an x64 Visual Studio 2022 C++ toolchain. This standalone benchmark uses the frozen model. It needs neither PyTorch nor the FPGA. No data are sent anywhere. If nvcc is missing, install the [Windows x86_64 CUDA Toolkit](https://developer.nvidia.com/cuda-downloads) with the compiler and runtime libraries, reopen CMD, then check `nvcc --version`. The CUDA version displayed by nvidia-smi describes driver support. The command targets sm_86, the [RTX 3070 architecture](https://developer.nvidia.com/cuda/gpus). On multi-GPU machines select the CUDA ordinal with `gpu.cmd --device 1` if needed.

The launcher reuses an initialized x64 Visual Studio prompt or calls vswhere directly and loads vcvars64.bat. If automatic detection fails, open **x64 Native Tools Command Prompt for VS 2022**, change to the project directory and run the same command. The first two paths printed after setup identify the compilers.

Close games and other heavy GPU loads. Leave clocks at their usual settings. The first compile may take a while. Results go to `build/gpu/results.zip` on success. For a failed run inspect `build/gpu/run.txt` and the console. Each new run replaces these local benchmark outputs.

The builder generates tables and fully unrolled threshold comparisons from generated/integer.json. The host recomputes all outputs from the three layouts. On the GPU, each kernel must match all 4,096 replay and 4,096 stress outputs, with additional 1- and 37-row tail checks. Every output has the same 56 meaningful bits as the FPGA, stored in a 64-bit word. After each trial the last launch is checked against the expected scores and decision for every event.

- thread64 assigns one event to one CUDA thread. It indexes a 32 KiB table of biased 64-bit leaves, adds the packed fields and removes the bias.
- thread32 assigns one event to one thread and uses a 16 KiB table. Each group of eight trees accumulates down, flat and shifted residual in independent 13/13/6-bit fields. The generator checks the bounds. Up is reconstructed exactly.
- warp64 assigns one event to a warp. Each of 32 threads evaluates two trees. Warp shuffles select features and reduce the packed sum.

Resident trials use CUDA events around consecutive launches in one stream. The input is already on the GPU. These timings can include gaps in the submission stream. Divide batch size by median microseconds per batch to get millions of predictions/s. At batch one, this is a repeated one-row launch interval. It does not isolate the arithmetic latency of one GPU thread. Five trials rotate the kernel order. Each uses min(256, max(2, 2097152 / batch)) launches. For the closest comparison of burst size use 4,096 rows. Also report the highest median across larger batches with its batch size.

Round-trip trials use a host steady clock around a pinned 32-byte input per event, host-to-device copy, one kernel, an 8-byte result copy per event and stream synchronization. They use 501 single-event samples or 21 samples for larger batches. No timed trial allocates memory, constructs features, transfers the model or checks outputs. Replay rows repeat cyclically beyond 4,096 events. Kernels run in a single stream with five warm-up launches per configuration. The sweep is a comparison of these implementations and memory boundaries. It cannot establish a general GPU performance ceiling.

The FPGA measurements omit UART. Compare resident throughput separately from host round trips. Report GPU device name, driver and runtime, launch count, batch size and spread with the result. Keep the CPU-dependent loop separate from GPU service times.
