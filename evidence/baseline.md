# One-lane board record

The original single-lane design used a 100 MHz clock, one event per cycle and five cycles of latency. Both 4,096-event fixtures passed, with first and last output stamps of 5 and 4,100. Replay CRC32 was F835AE7B and stress CRC32 was F239AC1D.

The routed top used 6,921 LUTs, 3,954 registers, 35 block RAM tiles and no DSPs. The predictor used 6,455 LUTs and 3,284 flip-flops. Setup and hold slack were +1.713 and +0.045 ns. The original image had a CFGBVS-1 warning. The final XDC declares configuration bank voltage and CFGBVS.

The [board summary](one/board.json) and [routed hierarchy](one/hierarchy.rpt) were recovered from the first one-lane run. The [timing report](one/timing.rpt) identifies the high-fanout comparator. The archive includes the original [design](../baseline/rtl/replay.v) and predictor, constraints, serial protocol, test benches and build scripts. The launcher now uses the shared Vivado environment setup. Host names were removed from the reports. The board record binds the model and input CRCs. It has no programmed-image readback or bitstream digest. Placement and timing may differ on another build.

From the repository root run `baseline\sim.cmd fast` then `baseline\build.cmd fast`. Program `baseline\build\fast\lutbook.bit` and use `baseline\run.cmd COM3 fast`. Keep the historical predictor and inputs together. Training the main model does not update this frozen snapshot. The root-level `fast` target is the four-lane design.
