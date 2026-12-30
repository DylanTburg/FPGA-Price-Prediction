# RTL verification

Verilator 5.054 ran the two predictor test benches and the final 12-lane replay core with the simulation LUT6 model. The commands below assume Linux, a C++20 compiler, GNU Make and Verilator on PATH. Run them from the repository root.

```sh
mkdir -p build
verilator --binary -CFLAGS -std=c++20 -j 3 --timing -Wno-fatal --top-module predictor_tb --Mdir build/vfinal sim/lut6.v generated/twelve.v sim/predictor_tb.sv
build/vfinal/Vpredictor_tb
(
    cd baseline
    mkdir -p build
    verilator --binary -CFLAGS -std=c++20 -j 3 --timing -Wno-fatal --top-module predictor_tb --Mdir build/vone sim/lut6.v generated/predictor.v sim/predictor_tb.sv
    build/vone/Vpredictor_tb
)
verilator --binary -CFLAGS -std=c++20 -j 4 --timing -DTWELVE -DCLOCK150 -Wno-fatal --top-module quad_tb --Mdir build/vbanks sim/lut6.v generated/twelve.v rtl/uart.v rtl/replay.v sim/quad_tb.sv
build/vbanks/Vquad_tb
python3 tools/prove_decision.py
```

The proof requires Yosys on PATH. Yosys 0.72 checked the combinational final score reconstruction and class logic for every pattern of the 40 accumulator bits. Each predictor simulation compared the outputs on both fixtures and exercised bubbles and reset. The bank test checks order, launch and capture counts, padding and the byte interface, including output stalls. It excludes the UART physical interface, clock generator and routed delays. Simulation times do not measure hardware speed.

## Recorded output excerpts

```text
One-lane predictor
PASS 8192 vectors, all signed scores and classes, 5 cycles, bubbles and reset

Final predictor
PASS 8192 vectors, all signed scores and classes, 5 cycles, bubbles and reset

12-lane replay core
Checked fixture 0, CRC f835ae7b, first 5 last 346
Checked fixture 1, CRC f239ac1d, first 5 last 346
PASS replay and stress, 8192 ordered events, 24576 scores, 12 lanes

Yosys
PASS final scores and argmax for all 40 accumulator bits
```

## Quote engine

[Reproduction commands](../path/README.md#optional-rtl-verification) generate stress and sequence-fault fixtures, build the engine, UART and Ethernet testbenches, and run the extra regression. The two main sets, four wide-input sets and ten malformed streams each drive 4,096 inputs twice, back-to-back and with gaps, for 131,072 checked replies. The engine bench compares the 223 predicates on eligible rows. The UART bench runs two 64-packet sessions with reduced baud dividers. The Ethernet bench exercises 134 frames including 128 quote replies. Neither testbench models analog delays. See the [simulation summary](simulation.txt).
