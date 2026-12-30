# Predicting Price Moves on an FPGA

Dylan Thornburg

The other day, I was reading about Taalas, a company [recently acquired by AMD](https://newsroom.amd.com/news/amd-completes-acquisition-taalas-advance-ai-inference-innovation/) in a deal valued at [about $2.9 billion](https://ir.amd.com/financial-information/sec-filings/content/0000002488-26-000191/amd-20260926.htm), including contingent payments. Taalas had done something I’d never even thought about. They hardwired a large language model, [Llama 3.1 8B, directly into their custom HC1 chip](https://taalas.com/the-path-to-ubiquitous-ai/). That saves time and energy because the chip doesn’t have to fetch the same weights from memory over and over as it generates text.

Now, I don’t have the means to make my own custom chip, but I do have a Nexys A7-100T, and I figured I could try the same idea on a much smaller scale with its Artix-7 FPGA.

High-frequency trading (HFT) came to mind since firms already use FPGAs to [process market data and adjust orders](https://www.optiver.com/insights/technology-blog/fpga-hardware-at-optiver-making-impact-at-speed-and-scale/). What I specifically wanted to know was how quickly a trained financial model could react to a change in the best bid or ask if I put it directly in the FPGA’s lookup tables. Could it take the next quote while it was still working on the first one? Could it beat C++ on my CPU or CUDA on my GPU?

## What I timed

I started the clock when the FPGA accepted a decoded 32-byte quote, and I stopped it when the circuit registered a 24-byte reply with a mock order or a status code. In between, it updated the quote history, evaluated 64 decision trees, and checked whether the order was allowed.

An up prediction requests a one-unit buy at the ask, down requests a sale at the bid, and flat produces no order. I block orders if the displayed size is too small, trading is halted, or the spread exceeds one tick. A tick is the smallest price increment, 0.01 USDT here.

That took nine cycles, or 60 ns at 150 MHz. My i9-9900K was close at 77.2 ns including timer overhead. On a continuous replay, the FPGA handled 9.22 times as many quotes per second as my fastest single CPU worker. My RTX 3070 was faster still when it already had the whole batch in memory.

So yes, the FPGA was faster on a single quote, but the mock trades still lost money for reasons we'll get into later.

![Three consecutive quotes enter on edges 0, 1 and 2 and leave on edges 9, 10 and 11.](figures/overlap.png)

*Each quote takes 60 ns after warmup, but the FPGA can start the next one just 6.67 ns later.*

The learned values are wired into the circuit, so changing them means building a new bitstream. I fed quotes from local memory to keep serial and network delays out of the timing. I tested Ethernet separately, and all orders stayed inside the demo.

## How a tree ends up in the FPGA

I started with ten days of [Binance LTCUSDT futures quotes](https://github.com/binance/binance-public-data) from January 2024. I used the best bid and ask, the quantity available at each price, and the timestamp. For each example, I looked ten quote updates ahead. Had the midpoint between the bid and ask gone down, stayed flat, or gone up?

That gave me the training label. I built 16 inputs from current and past quotes, including the spread, size imbalance and recent price moves. I reset history daily, trained on every tenth eligible update from January 1–6 and used all eligible updates from January 7–8 for validation and January 9–10 for testing.

### Why I chose CatBoost

I picked the tree shape with the Artix-7 in mind. In an ordinary tree, going left or right can change the next question. In a [symmetric CatBoost tree](https://catboost.ai/docs/en/concepts/parameter-tuning), every node at a given depth asks the same question. I chose depth six so the six answers could select one of 64 leaves in a single lookup.

CatBoost learned the questions and the three scores for each leaf. It trained one tree at a time to correct the predictions so far. In hardware, all 64 trees can ask their six questions in parallel.

![Tree zero evaluates six comparisons and selects leaf 50.](figures/leaf.png)

*Tree 0 on the first replay quote. The spread equals its threshold, so bit 2 stays low. The six bits give 110010, or leaf 50.*

### Where the learned numbers go

I multiplied each score by 4,096 before rounding so small scores could survive the conversion to integers. One [six-input lookup table (LUT6)](https://docs.amd.com/r/2026.1-English/ug953-vivado-7series-libraries/LUT6) supplies one bit. My Python script packs bit 3 of all 64 down scores into one Verilog constant, `INIT`. Here it’s `A2CE890B22218581` in hex. Address 50 selects a one, exactly what belongs in bit 3 of −8. Other LUTs supply the remaining bits in parallel.

### Why I kept two extra bits

The three scores above add up to zero. That gave me an idea. If I know down and flat, can I just negate their sum to get up?

The next tree gives me −64, 268 and −203. They add up to 1, so my shortcut gives me −204 for up. After rounding, the scores for 870 of the 4,096 leaves added up to 1 or −1.

So I stored each leaf’s sum, called the residual. Two bits cover −1, 0 and 1. Across all 64 trees, the totals are −696 for down, 2,099 for flat and −1 for the residual. Subtracting down and flat from the residual gives me the exact up score of −1,404. Flat wins with 2,099.

At 12 bits per score, I’d need 64 × 3 × 12 = 2,304 leaf LUTs. Using only the bits each score needed cut that to 1,937. Replacing up with the residual brought it down to 1,414.

## Getting the quote engine to 150 MHz

I need the previous quote’s data before its prediction is ready, so I update history at the input. To track changes in displayed size over four or sixteen updates, I add the newest change and subtract the one that just fell out of the window. With no new quote, the window stays put.

### I only needed one bit from the division

Say I want to know how much more size is available at the bid (U) than at the ask (V), relative to the total. Division is expensive in hardware. All the tree needs to know is whether the result, scaled by 4,096 and rounded down, exceeds its threshold b.

> floor(4096 × (U − V) / (U + V)) > b

Since b is an integer, the first value that passes is b + 1. That means the scaled ratio before rounding has to be at least b + 1. Multiplying by the positive denominator and collecting terms gives me

> 8192 × U ≥ (4097 + b) × (U + V)

That extra 1 is necessary as with equal sizes and a threshold of zero, the correct answer is false. Using 4096 instead of 4097 would make the two sides equal and incorrectly return true. I check for positive sizes at the input so the denominator is always positive.

Both builds avoided division. The first multiplied U and V by separate constants in logic. In the final version, multiplying U by 8192 just shifts it left 13 places. The 31-bit sum is too wide for one DSP multiplier, so I multiply its low 16 and high 15 bits separately, shift the high product left 16 places and add the two.

### What changed on the board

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

*Vivado 2022.1 totals include the replay hardware. Power estimates use assumed switching activity.*

The first design’s longest path ran from block RAM into validation. I registered the RAM output before the timed interval and split the checks across stages so less work had to fit in one cycle. Together, the changes cut latency from 110 to 60 ns and freed 9,119 LUTs at the cost of 76 DSP blocks, two for each of the 38 imbalance tests.

## How close did the i9 get?

I ran six windows of 4,096 consecutive quotes on all three devices, one from the start, middle and end of each test day. I pinned one worker to a single i9-9900K core running at about 4.7 GHz and kept the fastest implementation for each compiler by throughput.

|Implementation|Single quote, median|Single quote, P99|4,096 quotes, M/s|
|---|---|---|---|
|FPGA, local RAM|60.0 ns|Fixed|149.708|
|i9 MSVC, AVX2|91.9 ns|119.4 ns|12.934|
|i9 Clang, Indexed32|77.2 ns|92.8 ns|16.238|
|RTX 3070, resident|6.93 µs|N/A|227.00|
|RTX 3070, transfers|53.45 µs|N/A|47.71|

*P99 is the time within which 99% of calls finished. I took the median of the six windows for each CPU statistic. The FPGA takes a fixed nine cycles. M/s is millions of quotes per second over a full window.*

How much of that 77.2 ns was I spending just reading the timer? Two back-to-back reads took 8.33 ns in the Clang test. Subtracting that puts the call at roughly 68.9 ns, pretty close to the FPGA’s 60 ns. I left the raw numbers in the table since that subtraction is only an estimate.

![Per-window CPU medians and P99 times alongside the fixed FPGA interval.](figures/tails.png)

*Each line runs from the median to P99 for one window. I used the same core for both CPU builds.*

So where did the 9.22× difference come from? With one timer around the whole loop, my fastest CPU worker averaged 61.6 ns per quote. The FPGA could start another every 6.67 ns. Counting from edge zero, it accepted the last quote on edge 4,095 and replied on edge 4,104. That’s 149.708 million quotes per second including fill. The feed averaged about 28 updates a second, so I was really testing how quickly I could work through a backlog.

### The GPU result depends on where the quotes start

If all 4,096 quotes are already in GPU memory (resident), I can give each quote its own group of [32 CUDA threads, called a warp](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html). Each warp can look back at earlier quotes to build its inputs without waiting for the other warps to finish. My RTX 3070 took about 18 µs for the whole window, beating the FPGA’s 27.36 µs. Including the trip to the GPU and back brought that to 85.85 µs. A live feed would also have to accumulate the batch.

For one quote, I kept the previous 32 on the GPU. The resident time averages repeated launches, while the transfer test times one upload, the computation, and the wait for the reply.

## What I checked beyond the benchmark

For each local replay build, I compared all 24 bytes of every FPGA response against a Python reference. All 32,768 responses matched, including 28,619 predictions and 4,149 status-only responses generated during initialization and error handling.

One feature compares the current midpoint with the midpoint 32 updates ago. Until that history exists, the FPGA returns a warmup code. That accounts for 256 replies across eight streams. In the eighth stream, I deliberately broke the sequence at index 203, after 171 predictions. The FPGA then blocked orders and returned 3,893 error replies before reset.

I also used Yosys to prove the twelve-lane predictor recovers the correct scores and winner for every combination of the 40 final accumulator bits, including ties.

### A cable between the PC and the Nexys

I’d been feeding the FPGA from its own memory. What if I ran a cable straight from my PC to the Nexys and sent the quotes that way? I sent one UDP request at a time from Python over a 100 Mb/s link. The FPGA handled ARP, checked the Ethernet frame, parsed IPv4 and UDP, ran the quote engine, and built the reply. All 8,192 exchanges passed.

I ran the Ethernet controller and quote engine together at 50 MHz to match the board’s Ethernet interface. That way I didn’t need a buffer between two clock domains. I shifted the receive clock by 2 ns to sample the incoming bits while they were stable. The same nine cycles now take 180 ns. My PC saw median round trips around 350 µs, but that includes Windows, Python, and both trips over the cable. I used this as a functional test. The repository covers the four timing warnings and the checks I ran on those pins.

## What twelve copies can do

My first experiment started with the 16 inputs already calculated. Without the history to maintain, I could give twelve copies of the predictor their own memory banks and run twelve independent quotes at a time. Each prediction took five cycles, or 33.33 ns.

It takes 342 groups to get through 4,096 inputs, with only four useful entries in the last group. Counting from zero, that group went in on edge 341 and came out on edge 346. At 150 MHz that works out to 2.307 µs, or 1.776 billion independent predictions per second.

![Prepared prediction rates for the original FPGA, CPU compilers, GPU and optimized FPGA.](figures/comparison.png)

*Both FPGA runs include pipeline fill. The CPU used 16 workers on long streams. The GPU used 4,096 resident rows. With 1,048,576 rows, the GPU reached 2.918 billion predictions per second.*

### Would different hardware change the outcome?

On prepared inputs, I’d put a [96-core EPYC 9654](https://www.amd.com/en/products/processors/server/epyc/4th-generation-9004-and-8004-series/amd-epyc-9654.html) at 1.94 billion predictions per second. That’s 7.8× my i9-9900K’s best median of 248 million and about 9% ahead of my Artix-7.

For that estimate, I used my [eight-worker result](https://github.com/DylanTburg/FPGA-Price-Prediction/blob/4d3a83448e7d1c09263b3389d23529fe82b793e3/evidence/clang-stream.txt) of 214 million per second, one worker per core. I scaled from 8 to 96 cores and from 4.7 to 3.55 GHz, assuming each core does the same work per cycle.

The FPGA would pull ahead again if I could run the same twelve lanes at 250 MHz on an [Alveo UL3524](https://www.amd.com/content/dam/amd/en/documents/products/accelerators/alveo/ul3524/ul3524-alveo-accelerator-card-product-brief.pdf#page=4). That would take me from 1.78 billion predictions per second at 150 MHz to 2.96 billion, a 67% gain. My separate nine-cycle quote engine would go from 60 ns to 36 ns per quote, a 40% drop in latency. That’s just from the clock change. The Alveo also has about 12× as many LUTs as my Artix-7.

Skipping the trip to the CPU could save more. Say a trading firm’s FPGA sends each quote to the CPU over PCIe for a prediction. A [2018 study](https://www.cl.cam.ac.uk/teaching/2425/R02/papers/p327-neugebauer.pdf#page=3) attributed about 900 ns of a 128-byte round trip to PCIe. If my 32-byte quote saw that delay, I’d spend 900 ns moving data and 69 ns on the i9. Running my quote engine [on that FPGA](https://www.xelera.io/post/xelera-silva-redefining-ultra-low-latency-ai-inference) at my original 150 MHz would cut that step from 969 ns to 60 ns.

I haven’t run any of these setups, so treat these numbers as estimates.

## What the model got right and what it cost

On 4,874,873 test updates, always guessing “flat” got almost three quarters right and missed every price move.

|Predictor|Accuracy|Balanced accuracy|Macro F1|
|---|---|---|---|
|Always flat|72.60%|33.33%|0.280|
|Imbalance rule|39.05%|43.56%|0.349|
|Floating point|47.58%|58.54%|0.445|
|Fixed point|47.58%|58.53%|0.445|

*Balanced accuracy gives each direction equal weight. Macro F1 averages the three classes’ F1 scores, which combine precision and recall. The imbalance rule uses one threshold chosen on the training days.*

Rounding the scores changed 1,172 test decisions, about 0.024%. The much bigger issue was what I’d asked the model to predict. I weighted classes inversely to their frequency during training so the model had more incentive to catch the rarer moves. But a half-tick move still earned the same label as one big enough to clear the spread.

Balanced accuracy fell from 65.95% and 61.39% on the two validation days to 59.96% and 57.27% on the test days. I can’t separate model aging from a change in market conditions over four days.

### A correct prediction can still lose money

Say I buy at the ask of 101 with the bid at 100. If the ask rises to 102 while the bid stays at 100, the midpoint goes up half a tick. The model called the direction correctly, but selling at the bid still costs me one tick.

To see what the predictions alone were worth, I tested 4,096 evenly spaced examples, half from each test day. I took every directional signal and bypassed the engine’s order checks. I entered one update after the signal and exited ten updates after it. I crossed the spread both ways, assuming immediate fills at displayed prices with no fees or market impact.

|Position|Trades|Gains|Flat|Ticks|
|---|---|---|---|---|
|Long|1,374|14|230|−1,356|
|Short|1,349|11|232|−1,282|
|Total|2,723|25|462|−2,638|

*“Flat” here means a trade broke even. The model lost 0.969 tick per trade. Picking a side with equal probability at those same entries would lose 1.113 ticks on average.*

The model picked a side on 66.5% of the examples. The 0.144 tick improvement over random still left me down 2,638 ticks. If I trained another model for this experiment, I’d start with the price I could actually buy or sell at.

Perhaps the coolest part of this whole project was the visibility. I can pick out bit 50 of a Verilog constant and trace it all the way back to one score in a tree I trained on my PC.

The complete Verilog implementation, training scripts, benchmarks and verification results are available on [GitHub](https://github.com/DylanTburg/FPGA-Price-Prediction).

*For other approaches to boosted trees on FPGAs, see [Summers et al.](https://arxiv.org/abs/2002.02534), [TreeLUT](https://arxiv.org/abs/2501.01511) and [FQTree](https://arxiv.org/abs/2608.12140).*

[Measurement tables](measurements.md) and [reproduction notes](../evidence/README.md)
