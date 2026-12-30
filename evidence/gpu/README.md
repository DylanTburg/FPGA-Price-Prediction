# RTX 3070 results

The Windows run used CUDA 12.6.77, driver 617.42, MSVC x64 and an RTX 3070 with 46 SMs. [run.txt](run.txt) retains the build log and benchmark output with the local project directory removed. [samples.csv](samples.csv) contains the original 1,782 measurements. Each GPU kernel matched both fixtures, including tests of batches of 1 and 37 events. Compilation produced unused-variable warnings in alternative template branches. The compiler reported zero spill loads and stores for every kernel.

From the repository root, run `py -3 tools\check_gpu.py` to verify the hashes, check the recorded PASS lines and recompute the minimum, median and maximum throughput for all 30 configurations. It also checks the three single-event round-trip p99 values. The check reconstructs the generated header with Windows line endings. It requires only Python and leaves the live benchmark directory untouched. The archive does not contain individual GPU output words. Verifying device computations again requires a new run of `gpu.cmd`.

## Best medians for each batch

Resident trials measure repeated launches with CUDA events. The input and output stay on the GPU during the timed interval. Round trips use the host clock around input copy, launch, output copy and stream synchronization with pinned memory. See the [complete protocol](../../docs/CUDA.md).

| Events | Resident winner | µs per batch | Million/s | Round-trip winner | µs per batch | Million/s |
|---:|---|---:|---:|---|---:|---:|
| 1 | Warp64 | 6.901 | 0.145 | Warp64 | 24.3 | 0.041 |
| 32 | Warp64 | 6.885 | 4.648 | — | — | — |
| 256 | Warp64 | 7.087 | 36.121 | — | — | — |
| 4,096 | Thread64 | 8.103 | 505.468 | Thread32 | 52.4 | 78.168 |
| 65,536 | Thread32 | 26.761 | 2,448.937 | Thread32 | 287.7 | 227.793 |
| 1,048,576 | Thread32 | 359.328 | 2,918.158 | Thread32 | 3,744.8 | 280.009 |

The best resident kernel is selected by median throughput over five trials. At 4,096 events Thread64 ranged from 301.798 to 517.188 million/s. At 1,048,576 events Thread32 ranged from 2,912.970 to 2,919.198 million/s. Trial launch counts were 256 through 4,096 events, 32 at 65,536 and two at 1,048,576. Batches above 4,096 repeat the same fixture cyclically. No timer includes the time to collect a batch.

Warp64 had the lowest median single-event host time (24.3 µs) and a p99 of 61.2 µs. Thread32 had the lowest p99 (45.6 µs) with a 24.7 µs median. Each used 501 samples. Other round trips used 21 samples. The 6.901 µs resident result is the interval per launch, distinct from time spent inside one thread.

The FPGA completed a 4,096-row burst in 346 nominal 150 MHz periods (2.307 µs). Compare that burst with the 4,096-row resident GPU result, allowing for repeated GPU launches and the short FPGA measurement. The two larger resident rates exceeded the FPGA's 1,800 million/s theoretical peak. The board did not run these larger batches. CPU and FPGA results exclude transfers.
