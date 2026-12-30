# Predicting Price Moves on an FPGA

A 64-tree CatBoost model runs directly in the lookup tables of a Nexys A7-100T. Nine clocks (60 ns at 150 MHz) separate a normalized quote arriving at the application interface from a registered mock order or a response explaining why no order was issued. All 24 bytes of each of the 32,768 replies matched the Python reference across eight streams. The FPGA returned 28,619 predictions and 4,149 status-only replies. In a separate mock trading test, the model lost 2,638 ticks over 2,723 trades before fees.

[Article PDF](docs/FPGA-Price-Prediction.pdf) · [Read the article](docs/report.md) · [Editable Word copy](docs/FPGA-Price-Prediction.docx) · [Run the quote experiment](path/README.md) · [Audit the results](evidence/README.md)

## Tested environment

- Windows 11, Command Prompt, 64-bit Python 3 and Vivado 2022.1 targeting the Nexys A7-100T.
- Core i9-9900K with Visual Studio 2022 x64 C++ tools, MSVC 19.44 and optional clang-cl 19.1.5. The pinned core ran at about 4.7 GHz during the single-worker quote tests.
- GeForce RTX 3070 with CUDA Toolkit 12.6.77 for GPU runs. The other targets run independently.

![Three quotes advance through one ordered pipeline](docs/figures/overlap.png)

I wanted to find out how long a small learned model would take on a market data path. That led to two FPGA designs. One works from the latest bid, ask, sizes and previous quotes. The other evaluates independent feature vectors on twelve lanes.

## One quote at a time

The [Verilog engine](path/engine.v) checks the packet, updates rolling state, evaluates the model and applies spread, size and halt checks. The [Python generator](path/specialize.py) compiles each imbalance threshold into an exact multiply and compare. The FPGA accepts one application packet per clock during local replay. RAM priming, serial transport and network processing sit outside the nine cycles.

One feature compares the current midpoint with the midpoint 32 updates ago. Each stream starts with 32 warmup replies, for 256 in total. I deliberately broke the sequence at index 203 in the eighth stream, after 171 predictions. The FPGA blocked orders and returned 3,893 error replies until reset.

| Local quote replay | Initial | Optimized |
|---|---:|---:|
| Clock and latency | 100 MHz, 11 cycles | 150 MHz, 9 cycles |
| Quote to response | 110 ns | 60 ns |
| Slice LUTs | 18,290 | 9,171 |
| DSP blocks | 0 | 76 |
| 4,096 responses including fill | 41.06 µs | 27.36 µs |

### Comparing the same application records

| Implementation | Single quote, median | Single quote, P99 | 4,096 quotes, million/s |
|---|---:|---:|---:|
| FPGA, local RAM | 60.0 ns | Fixed | 149.708 |
| i9 MSVC, AVX2 | 91.9 ns | 119.4 ns | 12.934 |
| i9 Clang, Indexed32 | 77.2 ns | 92.8 ns | 16.238 |
| RTX 3070, resident | 6.93 µs | N/A | 227.00 |
| RTX 3070, transfers | 53.45 µs | N/A | 47.71 |

I timed one CPU call at a time for latency and a complete loop for throughput. Each reported CPU percentile is the median of that percentile across six historical windows. The 8.33 ns timer control gives a rough Clang estimate of 68.9 ns after subtraction. The 60 ns FPGA interval follows from the nine registered stages at the nominal clock. The FPGA delivered 9.22× the throughput of the fastest single CPU worker on these ordered replays.

CUDA events average repeated launches with history already on the GPU. The GPU batch can reconstruct features for independent rows from a complete window. A live stream has to wait for those rows to arrive. The [measurement guide](evidence/README.md) explains why these numbers do not give a universal speedup.

### Ethernet demonstration

A Python sender on the i9 desktop exchanged 8,192 verified UDP requests and replies with the Nexys A7 over a direct cable. The [50 MHz Ethernet image](path/net/top.v) keeps the MAC and the same quote engine on the RMII clock. This avoids a separate crossing between them and makes nine cycles 180 ns. The sender times include the host OS and both directions of network travel. This demonstrates interoperability. No equivalent physical CPU or GPU round trips were measured. [Captures and timing caveats](evidence/README.md#physical-ethernet)

## How the model fits

For every depth-six tree, six threshold comparisons address one leaf. Each output bit becomes a 64-bit LUT6 truth table. The [feature guide](docs/features.md) covers training and fixed-point rounding.

![Tree 0 selects leaf 50 for the first historical feature vector](docs/figures/leaf.png)

On the same quote, the next tree returns −64 for down, 268 for flat and −203 for up. Those rounded scores sum to 1. Assuming they sum to zero would give −204 for up. Across all 4,096 leaves, 451 sums are 1, 419 are −1 and the rest are zero. Two bits per leaf can represent that sum, called the residual. The circuit recovers the up score with `up = residual − down − flat` after summing all 64 trees.

Using only the bits each score needed reduced the generated leaf LUT count from 2,304 to 1,937. Storing the residual in place of up reduced it to 1,414. Together these changes saved 38.6% of the leaf tables. The entire routed design also contains comparisons, adders, state and the test harness.

## Twelve lanes with prepared inputs

The separate [five-cycle predictor](generated/twelve.v) matched 24,576 scores and 8,192 classes. With the features already calculated, the predictor has no quote history to maintain. Each of the twelve lanes reads from its own memory bank, so all twelve can work independently. At 150 MHz the FPGA accepts one group per cycle. Counting from zero, the last group entered on edge 341 and came out on edge 346. A 4,096-input burst took 346 periods including fill and padding, or **1,775.723 million useful predictions/s**. One input still takes 33.33 ns from prepared features to scores and class.

![Prepared feature throughput with different test lengths](docs/figures/comparison.png)

The fastest CPU stream was Clang Indexed32 at 247.940 million/s on 16 workers. On the RTX 3070, Thread64 processed 505.468 million/s at the board’s 4,096-row depth. Thread32 reached 2,918.158 million/s at 1,048,576 resident rows, exceeding the FPGA's peak of 1,800 million/s. CPU workers used much longer hot streams. The GPU repeatedly launched kernels. The FPGA held a single short burst. See [raw CUDA samples](evidence/gpu/samples.csv) and [trial boundaries](docs/CUDA.md).

![GPU batch size and transfer effects](docs/figures/batch.png)

## What the predictions were worth

The model learned midpoint direction. A half-tick rise can earn the same label as a larger move while leaving the bid below the entry price. The integer classifier reached 58.53% balanced accuracy on 4,874,873 held-out LTCUSDT updates. In a separate simulated replay of 2,723 directional entries, the model improved the mean outcome by 0.144 tick over choosing the side at random, yet lost **2,638 ticks before fees**. That replay took all directional predictions. It did not apply the quote engine’s order checks. There is no live order entry, exchange adapter or fill engine.

## Quick start

Run from the directory containing this README in Windows CMD. Both checks use Python 3 and the standard library. The first regenerates the compact predictors and tests the software reference and serial framing. The second audits the [measurement tables](docs/measurements.md), the article, compiler logs, CUDA samples, routed reports, board summaries and UDP captures.

```cmd
py -3 tools\verify.py
py -3 tools\check_evidence.py
```

### Quote pipeline

For the full measurements, install the prerequisites in [the quote guide](path/README.md). Run the desired targets separately. To stay offline after installing Python dependencies, use `quote.cmd prepare --synthetic` in place of the historical preparation.

```cmd
quote.cmd prepare
quote.cmd cpu 2
quote.cmd clang 2
quote.cmd gpu
quote.cmd build
```

Program the exact packet.bit printed on success. Then run `quote.cmd board COM3` and `quote.cmd collect`. Collection requires the CPU, GPU and board logs on the same fixtures. Clang is optional. Ethernet uses a separate image and the isolated-link procedure in the [quote guide](path/README.md#physical-ethernet-demo).

### Prepared features on the FPGA

The environment variable and bitstream names below retain the original build names for compatibility. Use a Vivado command prompt, put Vivado on PATH or set `LUTBOOK_SETTINGS` to the full path of settings64.bat. The wrappers also check for Vivado 2022.1 on the project drive and system drive. The target part is xc7a100tcsg324-1. The released configuration uses the explicit `twelve` argument. The older default runs a different design.

```cmd
sim.cmd twelve && build.cmd twelve
```

The default twelve-lane attempt requests 150 MHz. A recognized timing failure triggers a new 125 MHz build. Inspect the final PASS line and program the indicated lutbook.bit in Hardware Manager. For the reported target this is `build\twelve150\lutbook.bit`. A build alone leaves the previously programmed image active. Rebuilding the same RTL does not guarantee identical placement or timing.

Close other serial terminals and substitute your board’s port for COM3. The run wrapper installs pyserial in a local environment. LED0 means busy, LED1 means complete and LED2 means fault.

```cmd
run.cmd COM3 twelve
```

For both fixtures expect first 5, last 346, 12 lanes and II 1. Check that the declared clock is 150 MHz for comparison with the report. The wrapper saves results.zip under the selected build directory. A failed Vivado attempt produces diagnostics.zip there when possible. The optional formal check uses Yosys on PATH via `python tools/prove_decision.py`.

### Original design and intermediate targets

The [one-lane baseline](evidence/baseline.md) includes the frozen predictor, board harness, constraints, test inputs and archived routed reports. The root scripts retain earlier modes so the same fixtures can exercise bank addressing, clock variants and pipeline depth. They are optional regression targets.

| Argument | Lanes | Clock | Purpose |
|---|---:|---:|---|
| fast (legacy default) | 4 | 100 MHz | Direct encoding |
| deep | 4 | 100 MHz | Nine-cycle pipeline |
| 125 | 4 | 125 MHz | Higher clock |
| six | 6 | 125 MHz | Partial last bank group |
| eight | 8 | 125 MHz | Width and residual encoding |
| ten | 10 | 125 MHz | Split comparisons |
| twelve | 12 | 150 or 125 MHz | Parallel score reconstruction and decision |

### Optional post-route analysis

Run `profile.cmd` in the project root with the existing `build/twelve150/routed.dcp`. The script opens the 150 MHz checkpoint and requests setup and hold paths between predictor registers, full-design timing, route status and a whole-device vectorless power estimate. The output is `build/profile/<timestamp>/results.zip`. The script does not rebuild, program the board or modify the checkpoint. A new route is a separate experiment. Inspect the reported start and end cells and confidence before interpreting the numbers. Internal slack excludes paths into and out of the predictor. Vectorless power relies on assumed activity and includes the replay system.

### Prepared features on the CPU and GPU

Install Visual Studio 2022 C++ x64 build tools. In a clean CMD window, run these separately while other heavy workloads are idle. Adjust processor affinity if CPU 2 is unavailable.

```cmd
cpu.cmd --cpu 2
scale.cmd
scale.cmd --clang
```

The first writes build/cpu.txt and build/cpu.csv. The second writes a timestamped log under build/scale. The Windows sweep targets a single processor group and the measured eight-core topology. Supporting a 96-core host requires modifying affinity, worker counts and data placement. For an optional same-machine comparison install clang-cl, put it on PATH and use `scale.cmd --clang`. It uses the same C++ source, AVX2 target, inputs and trial schedule. A missing compiler stops that test. The report includes both compiler runs.

To test the RTX 3070, install the NVIDIA CUDA Toolkit with nvcc and run `gpu.cmd`. It saves build/gpu/results.zip after all checks pass. See [CUDA test boundaries](docs/CUDA.md). No GPU is required for the CPU, training or FPGA workflows.

### Optional retraining

Run `train.cmd` in a separate working copy to download the pinned archives, retrain on CPU, regenerate artifacts and evaluate the holdout. It overwrites generated files. Use 64-bit Python 3.12 if your default interpreter lacks compatible wheels. Original training used CatBoost 1.2.10, NumPy 2.3.5 and pandas 2.2.3. The fitted model can vary with platform and dependencies. A new model requires new benchmarks and a rebuilt bitstream. The evidence checker deliberately rejects a model with a different digest.

To regenerate only the final predictor from the frozen integer model, run `py -3 tools\compact.py --twelve`. The generator checks leaf scores, residual range and accumulator bounds. The CUDA generator also checks the packed partial-sum ranges.

## Repository map

| Location | Purpose |
|---|---|
| path | Ordered quote RTL, software, packet protocol and Ethernet demo |
| baseline | Original inference design and archived 100 MHz quote sources |
| generated/integer.json | Shared quantized model and scale |
| generated/twelve.v | Final combinational LUT tables and registered pipeline |
| rtl/replay.v, rtl/uart.v | Banked test harness, clocks, reset and serial interface |
| board, sim | Vivado build, constraints and simulation tests |
| tools | Data preparation, training, code generation and verification |
| cpp, cuda | CPU and GPU implementations |
| evidence | Recorded CPU summaries, GPU log and raw samples, original and final board reports |

The original MSVC CPU CSVs transcribe the measured Windows console summaries. The FPGA reports omit the machine name. Saved Clang logs use a placeholder for the local compiler directory. The board summary stores input CRCs and local hashes. Raw response bytes, a programmed-image readback, the original market archives and Vivado build products are excluded. Data provenance and the feature definitions are in [the feature guide](docs/features.md).


## License

This project is licensed under the [MIT License](LICENSE).

The original training data remains subject to Binance's terms of use.
This project is a hardware experiment and does not include a live trading connection.
