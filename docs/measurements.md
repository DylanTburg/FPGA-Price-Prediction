# Measurement tables

[Read the article](report.md) or [verify the evidence](../evidence/README.md). Tables I–VIII retain their original identifiers for the audit scripts.

## I. Classification on 4,874,873 test updates

|Predictor|Accuracy|Balanced accuracy|Macro F1|
|---|---|---|---|
|Always flat|72.60%|33.33%|0.280|
|Imbalance rule|39.05%|43.56%|0.349|
|Floating point|47.58%|58.54%|0.445|
|Fixed point|47.58%|58.53%|0.445|

Fixed point uses signed, rounded leaf scores. Macro F1 averages the F1 scores of the three classes. [Data and feature definitions](features.md).

## II. Routed Artix-7 designs and board measurements

|Quantity|100 MHz baseline|12 lanes at 150 MHz|
|---|---|---|
|Lanes × clock frequency|1 × 100 MHz|12 × 150 MHz|
|LUTs per predictor, mean|6,455|3,650.6|
|Total LUTs|6,921|48,536|
|Registers|3,954|49,775|
|Replay BRAM tiles|35|60|
|DSP blocks|0|0|
|Setup / hold slack (ns)|1.713 / 0.045|0.247 / 0.023|
|Five-cycle latency (ns)|50.00|33.33|
|Burst rate (million/s)|99.90|1,775.72|

Independent feature vectors. These endpoints differ in logic, replication and clock. The original is a historical baseline. Mean predictor LUTs exclude the surrounding replay banks. [Routed evidence](../evidence/baseline.md).

## III. Prepared CPU throughput in million predictions/s

|Workers|AVX2|Indexed32|Gather32|
|---|---|---|---|
|1|20.558|22.401|15.483|
|2|40.219|42.547|30.380|
|4|81.839|85.552|59.575|
|6|121.583|121.390|89.857|
|8|157.821|166.841|120.019|
|16|193.820|188.104|132.597|

MSVC medians across five trials. See the [Clang sweep](../evidence/clang-stream.txt) for the same kernels. Clang Indexed32 reached 247.940 M/s with 16 workers.

## IV. Resident GPU medians in million predictions/s

|Events|Thread64|Thread32|Warp64|
|---|---|---|---|
|1|0.119|0.119|0.145|
|32|3.57|3.77|4.65|
|256|26.82|23.67|36.12|
|4,096|505.47|413.61|478.91|
|65,536|2,363.36|2,448.94|916.95|
|1,048,576|2,862.58|2,918.16|954.40|

Independent feature vectors already in GPU memory. Beyond 4,096 rows the input repeats. [Timing and kernel details](CUDA.md).

## V. Routed single-stream quote designs

|Quantity|Initial|Optimized|
|---|---|---|
|Clock (MHz)|100|150|
|Cycles to reply|11|9|
|Latency (ns)|110|60|
|4,096 replies (µs)|41.060|27.360|
|Slice LUTs|18,290|9,171|
|Registers|8,002|6,747|
|BRAM tiles|49|49|
|DSP blocks|0|76|
|Setup / hold (ns)|0.569 / 0.028|0.324 / 0.041|
|Estimated power (W)|0.234|0.528|

Ordered 32-byte quotes to 24-byte replies, local memory. Power is a whole-design Vivado estimate. [Build and warning notes](../evidence/README.md).

## VI. Quote latency and throughput on six historical windows

|Implementation|Single quote, median|Single quote, P99|4,096 quotes, M/s|
|---|---|---|---|
|FPGA, local RAM|60.0 ns|Fixed|149.708|
|i9 MSVC, AVX2|91.9 ns|119.4 ns|12.934|
|i9 Clang, Indexed32|77.2 ns|92.8 ns|16.238|
|RTX 3070, resident|6.93 µs|N/A|227.00|
|RTX 3070, transfers|53.45 µs|N/A|47.71|

Each CPU entry is the median of six window summaries, including the P99 column. FPGA latency comes from the pipeline schedule at nominal frequency. GPU single-quote submissions have no published P99 here. M/s counts millions of quotes per second over a 4,096-row window. [Values by window](../evidence/windows.csv).

## VII. Ethernet round trips in microseconds

|Window|Min|Median|P99|
|---|---|---|---|
|Stress|143.5|350.4|554.8|
|Jan. 9, start|138.2|355.1|6,517.6|

One outstanding UDP request. Times are host round trips, excluding 32 warmups per stream. [Methodology](../evidence/README.md#physical-ethernet).

## VIII. Simulated round trips at displayed quotes

|Position|Trades|Gains|Flat|Ticks|
|---|---|---|---|---|
|Long|1,374|14|230|−1,356|
|Short|1,349|11|232|−1,282|
|Total|2,723|25|462|−2,638|

Flat in this table means a break-even round trip. Skipped flat predictions are excluded. This is the ungated directional replay.
