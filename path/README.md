# From a quote packet to a mock order

This stateful pipeline processes one instrument in quote order. All targets consume the same application bytes. A prediction becomes an order intent only if the spread, available size and halt checks pass. Nothing submits a live order. There is no account connection, exchange protocol, inventory tracking, fill assumption or trading P&L attached to these replies.

## Windows setup

Use Windows CMD at the repository root. Install 64-bit Python 3 with the Windows launcher and venv. For CPU runs install the Visual Studio 2022 x64 C++ tools and optionally clang-cl. The GPU code targets the RTX 3070 with CUDA Toolkit 12.6 and a compatible host compiler. FPGA builds use Vivado 2022.1 with Artix-7 support. Use a configured Vivado prompt or set `LUTBOOK_SETTINGS` to your settings64.bat. The software benchmarks, local hardware test and Ethernet demo can run separately.

```cmd
quote.cmd prepare
quote.cmd cpu 2
quote.cmd clang 2
quote.cmd gpu
quote.cmd build
```

Preparation uses the existing .ml environment or creates it. It reads the pinned January 9 and 10 LTCUSDT archives from data, downloading missing files via tools/quotes.py. It checks each digest and generates three consecutive 4,096-row windows per day (start, middle, end), plus deterministic stress and fault streams. The fault stream repeats the stress data until a sequence error at row 203. To work entirely offline with just the two synthetic streams, use `quote.cmd prepare --synthetic` instead. Each prepare selects a new input set, so rerun the benchmarks together. The model is frozen. Training is unnecessary.

The compiler lookup checks PATH and installed x64 Visual Studio tools. To check the earlier inference-only scaling experiment use `scale.cmd --clang`. No permanent PATH change or MSBuild LLVM integration is needed.

**Program the exact path printed by the successful build** in Vivado Hardware Manager. The replay image is build\path\fpga150\packet.bit at 150 MHz. Only a recognized timing failure permits a fresh attempt at 125, then 100 MHz. Check the selected frequency. The serial test uses the .board environment and pyserial.

```cmd
quote.cmd board COM3
quote.cmd collect
```

Expect 4,096 exact replies per stream, first E9 and last E4104. Results go to build\path\results.zip, with CPU, optional Clang, GPU and replay board evidence. A failed implementation writes diagnostics.zip in the affected build directory. The board test requires the matching bitstream and a free COM port. Disconnect other serial terminals. UART transfer and BRAM priming sit outside the timed interval.

## Physical Ethernet demo

The MAC and the quote engine share the 50 MHz RMII clock so no queue crosses between them. The RX sampler uses a phase-shifted clock from the same MMCM. See the [constraint review](../evidence/README.md#constraint-review).

In the recorded run the desktop at 192.0.2.1 sent the quotes and the Nexys A7 at 192.0.2.2 responded. Use a dedicated cable and untagged 100 Mb/s full duplex. Keep auto-negotiation enabled on the peer. The hardware uses the factory PHY straps. The demo supports a single tester and one outstanding packet, on an isolated link. It has no authentication. No switch, internet, Npcap, packet sniffing, administrator command or global firewall change is required by the application.

1. Run `quote.cmd ethernet`. This is a separate 50 MHz design. Check the reported status, then program **build\path\ethernet\packet.bit**. Keep USB power on. Check that the Ethernet jack indicates link. The application LEDs latch receipt of a quote (0), a reply (1) and a protocol/sequence or busy error (2). Reset with CPU RESET if necessary and wait for link again.
2. Use the NIC connected to the board. Record existing settings before changing them. In Windows, run `ncpa.cpl`, select the dedicated adapter, Properties, Internet Protocol Version 4, Properties. Set 192.0.2.1 and mask 255.255.255.0 (/24). Leave gateway and DNS blank. Never change your active work/remote access adapter. Restore the adapter's previous settings when finished. The FPGA owns 192.0.2.2 and responds to ARP and UDP 49001. Ping is unsupported.
3. Click OK and close the adapter properties dialog. Confirm the wired interface actually shows 192.0.2.1 in `ipconfig`. A bind error 10049 occurs before any frame is sent. On that tester, from the project root run the following. Use stress for initial testing. Substitute d9_0 for the first historical block after a full prepare.

```cmd
py -3 path\net\client.py fpga
py -3 path\net\client.py fpga --set d9_0
```

The client checks the reset acknowledgement, sends 4,096 requests one by one, and compares every returned byte. It prints examples and saves raw CSV and summary JSON under build\path. It fails on loss, mismatch or timeout. Restart the client from reset. It deliberately avoids retries during the measurement.

### Optional software peer test

The published Ethernet experiment used only the FPGA as the responder. For a future comparison, keep one **tester** at 192.0.2.1 and swap the device at 192.0.2.2. Copy the locally generated build\path\sender.zip to the tester and extract it. It contains a standard-library Python client and matching fixtures. For the FPGA stage, connect that tester directly to the board and run `py -3 client.py fpga` in the extracted folder.

For the software stages disconnect the FPGA from the link. Put the i9/3070 workstation's isolated adapter at 192.0.2.2/24 with blank gateway and DNS. Connect the same tester. Ensure any stale neighbor mapping for 192.0.2.2 has expired after swapping devices. If necessary reconnect the dedicated adapter. Permit only the selected demo executable on UDP 49001 from the tester on this interface if the host firewall requires it. Keep the firewall enabled. Use the same link rate if possible, or record the negotiated speed at each end.

| Workstation CMD in project root | Tester CMD in extracted sender folder |
|---|---|
| `quote.cmd serve cpu` | `py -3 client.py cpu` |
| `quote.cmd serve clang` | `py -3 client.py clang` |
| `quote.cmd serve gpu` | `py -3 client.py gpu` |

Stop each server with Ctrl+C before starting the next. The CPU listeners use Indexed32 on logical CPU 2. The GPU listener uses a resident history, one packet transfer, a warp and one response transfer per event. Labels are supplied by the tester, so record the actual peer and link speed. The same network address must never be assigned to both the board and a connected workstation. The client rejects corrupt or missing responses. An address conflict can still produce misleading target labels. The server runs a maximum of 4,096 events per reset.

With only one PC the FPGA can still be tested over Ethernet. For a **software loopback check only**, use `quote.cmd serve cpu --loop` in one terminal and `py -3 path\net\client.py cpu --loop` in another. Replace cpu with gpu to test the CUDA server. Keep these out of physical Ethernet comparisons.

Save the tester CSV/JSON files separately along with build\path\ethernet\reports.zip. The latter includes the timing, I/O, power estimate and image hashes. They are separate from the local replay results.zip. If link lights are on but reset fails, check the active adapter address, ARP cache, correct Ethernet image and network configuration. Do not rely on ICMP.

## Measurement boundaries

| Experiment | Included | Excluded |
|---|---|---|
| Legacy 12-lane | Prepared features through classification | Feature generation, order checks and all I/O |
| Single-lane BRAM replay | Accepted application packet through registered reply, 9 cycles, initiation interval 1 | Serial transport, memory priming, Ethernet |
| CPU | Hot quoted data, ordered history, features, AVX2 scoring, checks, reply | Sockets and file I/O |
| CUDA resident burst | Sequence prepass, feature reconstruction from 32 preceding packets, forest, checks, replies in device memory | PCIe transfers |
| CUDA one | Valid prefix resident, one new event and one warp. Pinned round trip includes both PCIe transfers and synchronization | Socket path |
| Physical UDP | Sender's monotonic clock around send and receive, host OS, NIC, both directions, receiver and reply | Quote creation, file access and result comparison |

The first 32 events warm the history. They are included in full-window rates and excluded from single-packet latency summaries. Rates count input packets, including suppressed orders. CUDA's independent historical windows use earlier quotes in memory without lookahead. Its 4,096-event batch is a throughput experiment. Single-event device timings average 64 submissions per CUDA event interval. The pinned round trip measures one request each time. CPU reports the median of 31 whole-window rates and raw fenced single calls including timer cost. The three software kernels use the same trained integer model. GPU launches and sender overhead can dominate small requests.

At 100 Mb/s, an 86-byte request and 78-byte response, each including preamble and FCS, alone need 13.12 microseconds of serialization. The board runs the integrated pipeline at 50 MHz in the Ethernet image, or 180 ns for 9 cycles if timing closes. These calculations exclude the MAC, PHY and host processing. A private lab packet is already normalized. There is no Binance wire decoder, TLS, real exchange order format or exchange acknowledgement. The mock side checks are illustrative and do not constitute production risk management.

## Protocol and RTL

Little endian LBQ1 packets contain eight uint32 words. The fields are the four ASCII tag bytes, a local contiguous sequence starting at zero, relative milliseconds, bid and ask in cents, bid and ask sizes in thousandths and a halt bit. Four numeric market fields must be positive and below 2^30. The ask must exceed the bid. A sequence fault, backward time or invalid field blocks the stream until reset. Invalid transport frames are discarded. Reset uses LBR0 followed by 28 zeros and returns LBA0 followed by 20 zeros.

Each 24-byte LBO1 response contains the tag, sequence, limit price and quantity as four uint32 words, one status byte and seven bytes packing signed down, flat and up scores (18 bits each) with the two-bit label at the top. Status 0 means flat, 1 buy, 2 sell, 3 suppressed, 4 warmup and 5 invalid. A directional prediction requests one unit at the displayed opposite price only for a one-tick spread with enough displayed size and halt clear. Other replies have zero price and quantity. There is no matching or position accounting.

The replay buffer primes the BRAM and one extra output register before E0. This isolates the memory read from packet validation. All input history advances on accepted events. The interval from the first accepted quote to the last registered reply is 4,095 + 9 = 4,104 cycles for a continuous 4,096-packet stream. At 150, 125 and 100 MHz the single-packet latency would be 60, 72 and 90 ns respectively. Use only the clock that passes routed timing and the board test.

| Edge | Work |
|---|---|
| E0 | Accept packet, split the validity checks, register the quantity sum and update quote history. |
| E1 | Compute bid and ask contributions, feature differences and high and low partial products. Latch any stream fault until reset. |
| E2 | Update 4- and 16-event order flow in parallel with carry-save addition. Combine partial products. |
| E3 | Evaluate 223 unique threshold tests. Each tree registers its six address bits locally to reduce fanout into the leaf tables. |
| E4 | Read the 1,414 LUT6 leaf bit tables. |
| E5–E8 | Reduce scores, reconstruct the residual and select the class. |
| E9 | Register the checked order intent or suppression response. |

All learned thresholds are internal to the int16 range, so saturating the feature preserves each split. For size and flow, the threshold absorbs division by 100. For positive U+V, the split floor(4096(U−V)/(U+V)) > b is exactly 8192U ≥ (4097+b)(U+V). The left side is a shift. The 38 right sides use DSP-sized multiplications on the upper 15 and lower 16 bits of U+V. A 44-bit result covers the entire input range. The simulator checks the split bits on eligible rows and the complete reply on every row.

Ethernet uses untagged IPv4, unfragmented fixed-length UDP, no IP options. The design checks the incoming FCS, IP checksum and any nonzero UDP checksum. Outgoing UDP uses IPv4's zero-checksum convention with Ethernet FCS. The clock constraints use [Digilent pin assignments](https://github.com/Digilent/digilent-xdc/blob/master/Nexys-A7-100T-Master.xdc) and [LAN8720A REF_CLK IN timing, Table 5-10](https://ww1.microchip.com/downloads/en/devicedoc/00002165b.pdf#page=61). The 50 MHz receive clock has a +2 ns phase shift. A [positive-phase setup multicycle constraint](https://docs.amd.com/r/en-US/ug903-vivado-using-constraints/Multicycle-Paths) on the four PHY inputs pairs a launch at 0 ns with capture at 22 ns and hold at 2 ns. The receiver still samples every 20 ns. The input delay range is 3 to 15 ns including the assumed board allowance. The build checks all 14 pin assignments and the setup and hold relationships on each RX and TX data or control pin. Board-delay allowances are engineering assumptions. Check routed I/O timing and real traffic before claiming link reliability.

## Optional RTL verification

Run from the project root with Python, NumPy, pandas, Verilator and a C++20 compiler. The following Linux commands run the synthetic tests.

```sh
python3 path/run.py prepare --synthetic
python3 path/net/vectors.py
verilator --binary --timing -CFLAGS -std=c++20 -Wno-fatal -Ibuild/path --Mdir build/sim --top-module path_tb sim/lut6.v build/path/forest.v path/engine.v path/tb.sv
build/sim/Vpath_tb +SET=stress
build/sim/Vpath_tb +SET=fault
python3 path/regression.py
verilator --binary --timing -CFLAGS -std=c++20 -Wno-fatal -Ibuild/path --Mdir build/serial --top-module serial_tb sim/lut6.v build/path/forest.v path/engine.v path/replay.v rtl/uart.v path/serial_tb.sv
build/serial/Vserial_tb
verilator --binary --timing -CFLAGS -std=c++20 -Wno-fatal -Ibuild/path --Mdir build/net --top-module net_tb sim/lut6.v build/path/forest.v path/engine.v path/net/mac.v path/net/tb.sv
build/net/Vnet_tb
```

Simulation does not model the analog PHY, board delays, Xilinx MMCM or actual clock closure. See the [archived board checks](../evidence/README.md) for the measured configurations. Running preparation replaces the local selection of benchmark fixtures. Use a separate checkout for synthetic testing if you need your historical runs.
