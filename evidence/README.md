# Measurement guide

[Article](../docs/report.md) · [All eight tables](../docs/measurements.md) · [Main commands](../README.md) · [Quote pipeline](../path/README.md)

Run `py -3 tools\check_evidence.py` from the root. The checks read saved results and regenerate the current quote RTL in a temporary directory. They cannot prove which bitstream was in the device or reconstruct missing raw responses. Each host test checked the returned bytes before writing its success record. Hostnames were removed from archived implementation reports. The local XDC path was made relative. The two Clang logs use <code>&lt;VS_LLVM_X64&gt;</code> for the compiler directory. Input and source digests, flags, measurements and trial order are unchanged.

## Prepared features

- [Original predictor](one/board.json) and [12-lane predictor](fpga/board.json) share the frozen model and fixture CRCs. See [one-lane reproduction](baseline.md) and [simulation](rtl.md). The 12-lane route’s 20 worst setup paths are in the harness. No predictor-only timing number is inferred. `profile.cmd` can analyze a local matching checkpoint.
- [MSVC stream summaries](cpu-stream.csv) and [single calls](cpu-latency.csv) come from the console. Column order is explicit. Gather32 at six workers reached a minimum of 82.222 and a median of 89.857 million/s. [Clang log](clang-stream.txt) contains five trials per worker count and kernel. Only MSVC has a separate prepared-feature latency measurement.
- [CUDA measurements](gpu/README.md) include all 1,782 samples. The 4,096-row size comes from the FPGA replay buffer. Batches above that length repeat rows. Neither peak bandwidth nor performance on larger arrays was measured on the board.

## Ordered quotes

The observed clock on the pinned i9-9900K core was about 4.7 GHz during the single-worker quote tests. This is an observation supplied by the operator. The TSC rate in the logs calibrates elapsed time and does not measure core frequency.

The [generator](../path/prepare.py) selects 4,096 consecutive rows at the start, midpoint and end of each test day. The first 32 rows establish history. The two synthetic streams test stress and a bad sequence at zero-based row 203. They are excluded from the historical timing summaries.

| Evidence | What it records |
|---|---|
| [Initial build](quote100/board.json) and [responses](quote100/fpga.json) | 100 MHz, E11 through E4106 |
| [Optimized build](quote150/board.json) and [responses](quote150/fpga.json) | 150 MHz, E9 through E4104 |
| [MSVC](cpu-quote.txt) and [Clang](clang-quote.txt) | Three single-worker kernels on the same quotes |
| [CUDA](gpu-quote.txt) | Resident launches and synchronized pinned-memory transfers |
| [Window summaries](windows.csv) | Underlying values used for Table VI, in chronological window order |

The 100 and 150 MHz runs deliberately reused the exact software tests and [preparation record](quote150/ready.json). The latter includes historical RTL hashes from the initial preparation. Use each build's **board.json** for the RTL and bitstream hash actually selected by the host. The [original quote sources](../baseline/quote100/) retain the old preparation script. The optimized run changed the RTL generator without changing the model, input bytes or golden replies. Both sets of board reply hashes match those golden files. The two FPGA runs are paired comparisons, not independent replications of the software tests.

Table VI gives equal weight to six windows. For the CPU, take the median of each window's 31-pass stream rate and the median across the six printed single-call medians. Within a window the code times each eligible call on 16 passes. It uses the lower indexed percentile. Timers remain in the reported values. The best CPU row per compiler is selected by the median stream rate. CUDA reports 31 trials after three warmups. The resident timer averages 64 submissions per trial. Round trips use one submission per trial. For the host-transfer rate divide 4,096 by the median window time in microseconds. The resident rate is the median of reported rates. Printed precision limits derived values.

The batch GPU test can use previously stored history for different rows at once. Its validation pass finds the first invalid row. The single-quote test picks events with valid prefixes already in GPU memory. It does not transfer the previous 32 quotes each time.

For each build, seven non-fault streams give 7 × (4,096 − 32) = 28,448 scored rows, including suppressed decisions. In [the injected fault](../path/prepare.py), row 203 is the first bad sequence. The 32 warmups, 171 valid scores and 3,893 errors in that stream bring the totals to 256 warmups, 28,619 scores and 3,893 errors. The fault stream repeats the stress prefix. A matching reply count is not a count of unique predictions.

The [Clang log](clang-quote.txt) and [MSVC log](cpu-quote.txt) include a median timer control of 8.333 ns. The article uses unadjusted times in the table. The median of the per-window P99 values differs from the P99 of pooled calls. The CPU denominator for 9.22× is 16.238 million/s on one worker. Prepared-vector multicore rates belong to a separate test.

The [quote kernel](../path/gpu.cu) takes a 32-byte quote with prior history resident on the GPU and returns a 24-byte response. The [prepared kernel](../cuda/benchmark.cu) takes a 32-byte feature vector and returns an 8-byte result. The 53.45 and 24.3 µs host timings also use different launch and trial schedules. Subtraction cannot isolate feature cost.

### Reading the hierarchy

[Quote replay](quote150/hierarchy.rpt) attributes 6,853 LUTs to `path_predictor` and places all 76 DSPs directly under `quote_engine`. [Prepared replay](fpga/hierarchy.rpt) attributes 3,650.6 LUTs on average to a predictor instance. Both describe the same 1,414 logical leaf bit tables. The first module receives 223 predicates and registers six addressed bits locally per tree. The second receives 16 features, shares tests in groups of eight trees and performs segmented 16-bit comparisons. The wide quantity comparisons are upstream of the quote forest in [the source](../path/specialize.py). Synthesis and cross-boundary optimizations can change attribution. The two routed totals alone cannot identify the cause of the difference.

Both replay designs report RAM timing optimization warnings (SYNTH-6). [Routed timing](quote150/timing.rpt) met all user-specified constraints. The [worst path](quote150/paths.rpt) uses 5.259 ns of routing out of 5.737 ns to reach a DSP input. [Power](quote150/power.rpt) is an estimate for the entire design, including memory and UART. No board power meter, CPU energy counter or GPU power sample was used.

## Physical Ethernet

One Python sender on the i9 desktop, one Nexys A7 responder, one outstanding UDP request. The [image manifest](ethernet/image.json) shares the engine, forest and threshold hashes of the 150 MHz build. The Ethernet image runs those stages at 50 MHz. Its [timing summary](ethernet/timing.rpt) reports positive slack. [Methodology warnings](ethernet/methodology.rpt) include three TIMING-18 and one XDCH-1. The detailed [TX](ethernet/tx.rpt) report lists maximum and minimum output delays of 4.5 and −2 ns. [RX](ethernet/rx.rpt) lists 22 ns setup and 2 ns hold relationships. Read these alongside the [assumed board delays](../path/net/nexys.xdc) and [design rule warnings](ethernet/drc.rpt). The passing packets do not characterize operating margin over voltage and temperature.

- [Stress CSV](ethernet/fpga-ethernet-stress-1798356746831043600.csv) and [summary](ethernet/fpga-ethernet-stress-1798356746831043600.json)
- [January 9 CSV](ethernet/fpga-ethernet-d9_0-1798356771829749200.csv) and [summary](ethernet/fpga-ethernet-d9_0-1798356771829749200.json)

Each CSV includes all 4,096 successful exchanges and the reply status. Timing excludes 32 warmup records and uses the nearest-rank P99. The historical run had 161 of 4,064 timed round trips above one millisecond, compared with 11 on stress. One run of each cannot establish a workload effect. The JSON digests describe the expected files checked by the sender. Captures contain timings and status, without raw packet bytes. There are no CPU or GPU Ethernet measurements.

## Constraint review

I checked both routed DRC summaries and the individual warnings. Neither [150 MHz replay](quote150/drc.rpt) nor [50 MHz Ethernet](ethernet/drc.rpt) lists an error or critical warning in these reports.

| Vivado check | Replay | Ethernet | What it means here |
|---|---:|---:|---|
| DPOP-2 | 76 | 76 | The multiplier stage inside each DSP has MREG disabled. Another internal pipeline stage could change power, timing and cycle alignment. |
| DPIP-1 | 3 | 0 | Three DSP inputs lack an input register. |
| PDCN-1569 | 6 | 6 | All six pins belong to `t2_53_1`. Tree 53 has residuals 0 and +1 only. Its two-bit signed residual therefore has a constant zero high bit. |
| REQP-1840 | 2 | 0 | Two reset sources drive RSTREGB of the same result RAM. |
| Total warnings | 87 | 82 | The repeated DSP messages account for most of the text. |

**Reset limitation.** In [replay.v](../path/replay.v) the button and clock-lock synchronizers release reset on clock edges, but assertion is asynchronous. Vivado warns about result memory corruption or invalid readback during assertion. Discard an interrupted run, wait for stable clock and reset release, and reload the whole window. The completed trials did not characterize reset during a transaction. A synchronous result RAM reset would need a new implementation and test. The separate [replay methodology report](quote150/methodology.rpt) has 18 SYNTH-6 memory timing advisories.

### Why the Ethernet warnings remain visible

- **Three TIMING-18 warnings.** Vivado flags TXD[0], TXD[1] and TXEN relative to rmii_ref. [The constraints](../path/net/nexys.xdc) set both min and max, and [the six routed paths](ethernet/tx.rpt) show −2.0 and +4.5 ns on all three ports. Data launches on the falling edge. The reported setup and hold relationships are +10 and −10 ns. Worst slacks are +4.789 and +7.531 ns respectively. The reports establish that those paths were timed. They do not explain why the methodology diagnostic persisted.
- **One XDCH-1 warning.** The 50 MHz sampler is shifted by +2 ns. The setup multiplier of two intentionally moves the default hold relationship too, as described in [AMD UG903](https://docs.amd.com/r/en-US/ug903-vivado-using-constraints/Multicycle-Paths-and-Clock-Phase-Shift). Each of the four [RX inputs](ethernet/rx.rpt) has a 22 ns setup relationship and a 2 ns hold relationship, with 15 and 3 ns input delays. The least setup and hold slack are +1.194 and +1.978 ns. A generic hold exception would change which symbol is checked.

These are path-specific slacks. The entire Ethernet image has +1.194 ns setup and +0.026 ns hold slack. The assumed PHY and trace delays have not been independently measured. I retained the original constraints, reports and warnings. The UDP exchanges verify function on one board.
