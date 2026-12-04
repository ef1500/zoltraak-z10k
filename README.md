<div align="center">

<h1>Zoltraak Z10k</h1>

<p>
<b>Christopher J. Cole</b><br>
South Dakota School of Mines &amp; Technology
</p>

<p><i>A group-commit out-of-order RV32 core with 85% of SonicBOOM's per-clock performance on Embench-IoT</i></p>


<p><i>"It's ordinary reordering logic"</i></p>


<p>
<code>RV32I + Zmmul + Zbc</code> · <code>VHDL-2008</code> · <code>3-wide</code> · runs on a Nexys A7-100T
</p>

</div>

---

Zoltraak is a 3-wide, speculative, out-of-order RV32I core that **commits in groups**. Instead of retiring instructions one by one from a reorder buffer, it keeps in-flight instructions in order by group, holds results only for the group at the head (the *commit station*), and retires that whole group in one cycle. On Embench-IoT it does 85% of the work per clock of Berkeley's SonicBOOM in its 3-wide configuration.

I designed it from my own sketches (shown [below](#from-sketch-to-silicon)) and wrote it in VHDL. It runs on a Nexys A7-100T FPGA and passes CoreMark, Embench-IoT and my own 25-kernel suite, colemark2k.

> **Where it started.** Zoltraak began as a CENG 325 assignment at South Dakota School of Mines &amp; Technology: a single-cycle, in-order RV32I core, with the ALU from an earlier project. The out-of-order design is my own work on top of it. The top-level entity's ports and bus protocol are still the assignment's, and the few lines in `cpu32.vhdl` that came with it are marked `(PROFESSOR)`. The course's assignment text, testbench and provided components are not in this repository.

| per-clock performance, relative to SonicBOOM | Zoltraak | SonicBOOM (LargeBoomV3) |
|---|---|---|
| **Embench-IoT 1.0**, geomean of 19 benches | **0.85×** | 1.00× |
| CoreMark/MHz, the same 10-iteration run in simulation | **5.48** | 5.82 |
| colemark2k (my own suite), geomean of the 22 benches without carryless multiply, SonicBOOM warm | **1.03×** | 1.00× |

Per-clock performance here is SonicBOOM's cycles divided by Zoltraak's for the same work, and above 1× means Zoltraak needs fewer cycles. It is not IPC: the two cores run different ISAs, so they execute different numbers of instructions for the same program. Details are under [Results](#results).

### What the headline measures

- **The number.** For each of Embench-IoT 1.0's 19 benchmarks, SonicBOOM's cycles divided by Zoltraak's cycles. The geomean of the 19 ratios is 0.8524. Zoltraak needs fewer cycles on 6 of the 19.
- **The work.** Embench's C, unmodified, built with the same GCC 15.2 at the same `-O2` flags for both cores. Verified w/ Embench's own `verify_benchmark`. 
- **The opponent.** Chipyard's `LargeBoomV3Config`: SonicBOOM in its 3-wide configuration, the same width as Zoltraak, with 32 KB L1 caches, an L2 and DRAMSim2, in Verilator.
- **The ISA.** Zoltraak runs `rv32i` + Zmmul. SonicBOOM has no RV32 build, so it runs `rv64i` + Zmmul. RV32 makes Zoltraak slower on 64-bit arithmetic (it gets 0.40× on aha-mont64), so this difference works against Zoltraak.
- **The memory, which favours Zoltraak.** Zoltraak runs from single-cycle instruction and data memories with no caches, so a load never waits. SonicBOOM's caches are warm after the warm-up run, but its loads still go through its L1.
- **Per clock, not per second.** These are cycle counts. Zoltraak runs at 16 MHz on an FPGA, and nothing here compares clock speeds.
- **How Zoltraak was measured.** Embench needs more memory than the board has, so Zoltraak's RTL ran in Verilator, synthesized to Verilog by GHDL, with the board harness's bus rules. Before any Embench run, that simulation was checked against the board on three colemark2k runs and matched it cycle for cycle.

<div align="center">
<img src="docs/zoltraak_z10k.svg" alt="Zoltraak Z10k block diagram" width="100%">
</div>

## Contents

- [How group commit works](#how-group-commit-works)
- [From sketch to silicon](#from-sketch-to-silicon)
- [Results](#results)
- [Carryless multiplication (Zbc)](#carryless-multiplication-zbc)
- [FPGA implementation](#fpga-implementation)
- [Verification](#verification)
- [Running it](#running-it)
- [Repository layout](#repository-layout)
- [Citations](#citations)

## How group commit works

A conventional out-of-order core keeps every in-flight instruction in a reorder buffer (ROB) and retires them individually, in order. Zoltraak works in **groups** instead:

- **Rename** puts every instruction that has to land somewhere into the *open group*. That covers anything that writes a register, any store, and any branch that couldn't resolve at rename. A group has 6 slots.
- **Closing a group.** A group closes when it's full, when it takes a branch that has to go to a station (always its last slot), or when it's at the head with nothing new arriving. It then waits in the *Baby Queue*.
- **The commit station (CS)** is the group at the head of the Baby Queue. Results come into its slots off the CDB. Once every slot has executed, the whole group commits to the physical register file at once, and the retirement RAT points at it. A group can commit every cycle.
- **The rule everything else rests on:** an instruction only executes when its group is the CS, or the next group while the CS commits. So nothing younger than an unresolved branch ever runs, and three things follow:
  - **Stores write memory right away**, so there's no store buffer.
  - **Loads never need forwarding** from a store.
  - **The PRF only ever holds committed values.** Consumers read results that have executed but not committed straight out of the CS.
- **Flush is cheap.** When a mispredicted station branch commits, everything left in the stations, the memory queue and the Baby Queue is younger, so it's all cleared. The branch was the last thing in its group, so the retirement RAT is already the correct RAT. Every register it doesn't point at is free, and the flight list is simply dumped.

**How this differs from a ROB.** The Baby Queue still does a ROB's bookkeeping. For each in-flight instruction, in order, it keeps the architectural register and the new and old physical tags: up to 4 groups of 6 slots. What changes:
- **Results:** they are held only for the head group's 6 slots, not for every in-flight instruction.
- **Execution:** it never runs more than two groups deep.
- **Retirement:** it happens a whole group at a time.

IBM's POWER4 also completes instructions in groups (see [Citations](#citations)).

The rest of the machine:

| Part | What it does |
|---|---|
| Fetch | Fetches up to 3 instructions a cycle. A bundle ends at the first branch, `jal` or `jalr`, so there's only one prediction per cycle. |
| Branch predictor | A tournament of a bimodal table (256 × 2-bit), TAGE (4 tagged tables × 128 entries, history lengths 4/8/16/32) and a 256-entry chooser. It keeps a 32-bit speculative global history, snapshotted per branch and repaired on a miss. |
| Return address stack | 16 entries. Calls push `pc+4` and returns pop it. |
| R+RAT | Renames 3 instructions a cycle into 64 physical registers. A source written earlier in the same bundle gets that slot's new tag. It reads the CDB live, so a branch whose operands are ready resolves right in rename, and a miss there costs only one fetch slot. |
| Free list / flight list | Physical registers available to rename into, and in-flight registers with the station that will produce each one (the *dep tag*). |
| RSQ | Tracks which stations are busy or free. An instruction with no in-flight producer claims a free station. A consumer queues behind its producer in the same station, so the dep tag does the reordering. |
| Stations | 7 reservation stations plus a memory queue. Each RS is a `wide_fifo`, 3 FIFOs dealt round robin, so rename can drop 3 into one station at once. Only the head issues. |
| Execution | 4 ALUs (RV32I), 3 heavy ALUs (multiply and carryless multiply), and the memory queue, which does loads and stores in order, one a cycle. `sb`/`sh` are a one-cycle read-modify-write. |
| CDB | 8 results a cycle: every ALU, every heavy ALU and the memory queue. |

## From sketch to silicon

Zoltraak started on paper. These are the original design pages and the whiteboard where the commit station took shape.

<table>
<tr>
<td width="50%" align="center"><img src="ancillary/initialidea.png" alt="Initial design sketch"><br><sub><b>The initial idea.</b> A worked renaming example (instructions a to d), the RAT with its ARF, PRF and RS# columns, dep tags steering instructions to stations, the reservation stations expanded, the free list and flight list, and the RS queue.</sub></td>
<td width="50%" align="center"><img src="ancillary/sketch.png" alt="Design sketch with notes"><br><sub><b>The same page with its to-do list:</b> "Proper Retirement Logic", "ROB", and "Baby Queue needs to Be Commit Station". That last note is where group commit came from.</sub></td>
</tr>
</table>

<div align="center">
<img src="ancillary/whiteboard.jpeg" alt="Whiteboard design" width="90%"><br>
<sub><b>The whiteboard.</b> The CS (commit station) sits where a ROB's retirement would, with Full, Clear/Flush and Commit. R+RAT sits over the free and flight lists, and the RSQ hands out stations (claim / station available). There's a per-register status table (none, dispatch, done, stall) and the debug read path through the RAT into the PRF.</sub>
</div>

The finished core keeps the sketches' structure (R+RAT, dep-tag steering, RSQ, flight and free lists, CDB, CS, PRF) and scales it up:

- **Stations:** 3 grew to 7, plus a memory queue.
- **Width:** it went 3-wide at fetch, rename and commit.
- **Speculation:** branch prediction and a return address stack were added.
- **Heavy ALUs:** the carryless multiply units were added.

The design went through a five-stage pipeline, a 1-wide out-of-order core, a 3-wide core without speculation, and a speculative version with a store buffer, before reaching the group-commit design here.

## Results

All comparisons count cycles at equal clock (IPC and speedup), on the same benchmark inputs. "Speedup vs BOOM" is BOOM's cycles divided by that core's cycles. Above 1× means fewer cycles than BOOM.

### Embench-IoT 1.0

All 19 benchmarks, the C unmodified, each verified by Embench's own `verify_benchmark`. Geomeans. IPC counts each core's own instructions, so BOOM's (RV64) is not directly comparable to the others' (RV32). The speedup column is the comparison. Logs: [`logs/embench`](logs/embench).

| core | IPC (own ISA) | speedup vs BOOM |
|---|---|---|
| **Zoltraak** | **1.61** | **0.85×** |
| SonicBOOM (LargeBoomV3) | 1.68 | 1.00× |
| NaxRiscv | 1.30 | 0.69× |
| VexRiscv | 0.76 | 0.40× |
| PicoRV32 | 0.27 | 0.14× |

### colemark2k

My own suite of 25 kernels in [`colemark2k/`](colemark2k), each with 17 speed instances checked against a golden output. Geomeans of the per-bench means, cold runs (from reset). Zoltraak's numbers are from the board, all 725 runs passing. Results: [`logs/colemark2k`](logs/colemark2k).

These were mostly to test my own personal use cases, as well as to test the carryless multiply units which the heavy alus have.

> **These are not SPEC benchmarks.** Some kernels share their names with SPEC CPU programs: `astar`, `sjeng`, `gzip`, `libquantum`, `hmmer` and `espresso`. Each is a small kernel I wrote myself, modelled on what that program does (A\* search, alpha-beta game-tree search, LZ77 and Huffman, quantum gate simulation, profile-HMM Viterbi, two-level logic minimization). None of them contains SPEC code, and their results are not comparable to SPEC scores. Likewise, `libavif` is named after the AOMedia library but is my own small AVIF-style encode and decode, with none of the library's code.

`polyxor32` is an altered 32-bit port of Orson Peters' [PolyXOR128](https://github.com/orlp/polyxor), used under the zlib licence. Its licence notice is at the top of [`polyxor32.c`](colemark2k/polyxor32.c).

Each instance runs twice: *cold*, straight from reset, and *warm*, run again straight after with caches and predictors trained. Zoltraak has no caches, so its board run (cold) stands in for both columns. The cold columns favour Zoltraak, because the others start with empty caches. The warm columns favour the others, because their predictors are trained and Zoltraak's are not.

| core | IPC (own ISA, cold) | speedup vs BOOM, cold, all 25 | cold, without the 3 clmul benches | warm, all 25 | warm, without the 3 clmul benches |
|---|---|---|---|---|---|
| **Zoltraak** | **1.650** | **1.47×** | **1.09×** | **1.40×** | **1.03×** |
| SonicBOOM (LargeBoomV3) | 1.531 | 1.00× | 1.00× | 1.00× | 1.00× |
| NaxRiscv | 1.170 | 0.81× | 0.80× | 0.84× | 0.83× |
| VexRiscv | 0.826 | 0.57× | 0.55× | 0.54× | 0.53× |
| PicoRV32 | 0.275 | 0.19× | 0.18× | 0.18× | 0.17× |

All figures are computed from the CSVs in [`logs/colemark2k`](logs/colemark2k):
- **Speedup vs BOOM:** for each instance, BOOM's cycles divided by that core's cycles. These ratios are averaged within each bench, then the geomean is taken over the benches.
- **IPC:** the geomean over benches of each bench's median IPC, from the core's own retired-instruction count.

### CoreMark

**On the board:** 87.589418 iterations/s at 16 MHz, which is **5.47 CoreMark/MHz**. That's 1000 iterations over 11.42 s, "Correct operation validated", with the validation run also passing. The report line from [`logs/CoreMark/board_cm1000.log`](logs/CoreMark/board_cm1000.log):

```
CoreMark 1.0 : 87.589418 / GCC15.2.1 20251122 -march=rv32i_zmmul -mabi=ilp32 -std=gnu17 -O2 -ffunction-sections -fdata-sections -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -DITERATIONS=1000 -DPERFORMANCE_RUN=1 -DHAS_FLOAT=1 -DCM_BOARD=16000000 -Wl,--gc-sections / STACK
```

**Against the other cores:** the same CoreMark, 10 iterations, in simulation ([`logs/CoreMark/coremark_runs.log`](logs/CoreMark/coremark_runs.log)). Zoltraak's simulated cycle count matches the board exactly.

These runs time from a cold start, and with only 10 iterations, the caches warming up is a larger share of the run than it would be over 1000 iterations. That favours Zoltraak slightly. A 1000-iteration BOOM run is in progress. BOOM's published 6.2 CoreMark/MHz comes from Berkeley's own build and setup, not this one, so it isn't directly comparable.

| core | CoreMark/MHz | IPC (own ISA) | speedup vs BOOM |
|---|---|---|---|
| **Zoltraak** | **5.48** | **1.58** | **0.94×** |
| SonicBOOM (LargeBoomV3) | 5.82 (6.2 published) | 1.95 (RV64) | 1.00× |
| NaxRiscv | 4.64 | 1.34 | 0.80× |
| VexRiscv | 2.62 | 0.75 | 0.45× |
| PicoRV32 | 0.91 | 0.26 | 0.16× |

### How the comparison was set up

- **BOOM** is Chipyard's `LargeBoomV3Config` (3-wide decode, 96-entry ROB, 32 KB L1 caches, an L2 and DRAMSim2), simulated in Verilator. It can only run RV64, so it was built for `rv64i` + Zmmul, the closest match to Zoltraak's `rv32i` + Zmmul. Its IPC counts its own (RV64) instructions.
- **NaxRiscv, VexRiscv and PicoRV32** each ran in their own maximum-performance configuration, built for the same `rv32i` + Zmmul as Zoltraak, which runs the same compiled code.
- **No other core has Zbc**, so the three clmul kernels run a bit loop on them. The table without those three is the like-for-like number.
- **Memories:** every other core uses its own caches and testbench memory. Zoltraak runs from single-cycle memories with no caches, so its loads never wait. These benchmarks fit in BOOM's L1s, and Embench and the warm colemark2k runs time warm caches, but BOOM's loads still pay its L1 latency. This favours Zoltraak in every comparison here.
- **colemark2k is my own suite.** Embench and CoreMark are the independent benchmarks.

## Carryless multiplication (Zbc)

Modern hashes and checksums (CRC, GHASH, polynomial hashes like polyxor) are built on carryless multiplication: multiplying two polynomials over GF(2), where partial products are XORed instead of added. x86 has `PCLMULQDQ`, and ARM has `PMULL` on its crypto extensions. Zoltraak implements RISC-V **Zbc** in its heavy ALUs:

- [`kclmul.vhdl`](src/kclmul.vhdl) is my own carryless multiplier. It reduces the partial products with a tree of XOR compressors ("xorpressers", 4 inputs to 2) in a Dadda-style triangle. I looked at Karatsuba and decided against it, because at 64 bits it would hurt more than help. It produces `clmul`, `clmulh` and `clmulr` together.
- [`halu32.vhdl`](src/halu32.vhdl) is the heavy ALU. It pairs the carryless multiplier with the Zmmul multiplier (`mul`, `mulh`, `mulhsu`, `mulhu`). Decode sends every heavy op to RS5 to RS7, so heavy ops never share a station with ordinary ALU ops.
- Both are written generically, so they can be widened later (for SIMD, for example) without a rework.

On the three colemark2k kernels built on carryless multiply, Zoltraak runs a single instruction where the other cores, which have no Zbc, run a shift-and-XOR loop:

| colemark2k kernel | speedup vs BOOM (cold) |
|---|---|
| crc32 | **5.0×** |
| karatsuba | **14.5×** |
| polyxor32 | **32.8×** |

## FPGA implementation

There are two different Vivado builds of Zoltraak, and their numbers differ for that reason.

**1. The board build** (`prf_16_cm`). This is the core inside the board harness, on the Nexys A7-100T (XC7A100T-1CSG324C), with Vivado 2026.1. It is the build that ran every board result in this README.

| | |
|---|---|
| clock | 16 MHz, met with +1.563 ns slack. 17 MHz fails (−1.529 ns). |
| core LUTs | 39,062 (61.6% of the chip), 5,224 of them used as LUTRAM |
| core flip-flops | 9,682 (7.6%) |
| DSPs | 12 |
| block RAM | 0 |
| critical path | 60.09 ns, 61 logic levels |
| CoreMark, measured on the board | 87.59 iterations/s, 5.47 CoreMark/MHz (1000 iterations) |

The PRF and the predictor tables are stored in LUTRAM.

**2. Next to NaxRiscv and VexRiscv** (out of context). Each core is built alone on the same part, with the same flow and default settings, and no harness or pins. Each is shown at the fastest whole-MHz clock it met; the next target up failed.

| core | clock met | next target (fails) | LUTs (as RAM) | FFs | BRAM36 | DSPs | CoreMark/MHz | CoreMark/s at that clock |
|---|---|---|---|---|---|---|---|---|
| Zoltraak | 15 MHz | 16 MHz (−1.309 ns) | 36,685 (5,224) | 9,615 | 0 | 12 | 5.48 | 82 |
| NaxRiscv | 105 MHz | 110 MHz (−0.088 ns) | 12,847 (3,195) | 7,978 | 24 | 4 | 4.64 | 488 |
| VexRiscv | 145 MHz | 150 MHz (−0.024 ns) | 1,809 (0) | 1,314 | 7 | 4 | 2.62 | 379 |

How to read these two tables together:
- **Why Zoltraak's numbers differ between them.** They are separate Vivado runs with different surroundings: the board build places the core next to the harness, and the out-of-context build places it alone. So the clock and LUT counts differ by build. This core's met clock varies by about ±1 MHz between runs.
- **Where the CoreMark figures come from.** CoreMark/MHz in the second table is the 10-iteration simulation run, the same for every core. CoreMark/s there is CoreMark/MHz × clock, not a measurement. The only measured CoreMark/s is the board's 87.59.
- **Memory isn't counted the same way.** NaxRiscv's and VexRiscv's counts include their caches, which are most of their BRAM. Zoltraak has no caches, and its single-cycle memories sit outside the core, so they aren't counted. In the board build they take 10,801 LUTs.

## Verification

- **Spike:** 186 out of 186 test programs end in the same architectural state on Zoltraak as on Spike, the RISC-V reference simulator (RV32IM + Zbc).
- **Board against simulation:** the board runs cycle-exact with simulation (CoreMark gives the same cycle count on both), and all 725 colemark2k runs pass on the board.
- **Self-checking benchmarks:** every Embench benchmark passes its own `verify_benchmark`, and CoreMark validates its CRCs.
- **Course testbench:** the original CENG 325 grading testbench (not included here) scores 100 / 100.

## Running it

Build the core with [GHDL](https://github.com/ghdl/ghdl) (VHDL-2008). 

```sh
cd src
ghdl -a --std=08 project_types.vhdl zreg.vhdl generic_FIFO.vhdl alu32.vhdl kclmul.vhdl \
     lsmul.vhdl halu32.vhdl bpred.vhdl ras.vhdl ooo_pkg.vhdl wide_fifo.vhdl cpu32.vhdl
ghdl -e --std=08 cpu32
```

GHDL warns that `mpram` and `dpram` are not bound. Those are the FPGA build's RAM blocks, and the simulation build doesn't use them.

The course grading testbench isn't included, so to run programs, hook `cpu32` to your own memories. The bus is simple: instruction and data reads are combinational, and a data write happens on the rising edge while `d_we = '1'`. Set `i_wide = '1'` and drive `i_data1` and `i_data2` with the words at `i_addr + 4` and `i_addr + 8` to get 3-wide fetch. The core's sizes (width, stations, commit-station slots, physical registers) are constants in [`ooo_pkg.vhdl`](src/ooo_pkg.vhdl).

## Repository layout

```
src/          the core: cpu32.vhdl (top), ooo_pkg.vhdl (sizes), bpred, ras,
              alu32, halu32 + kclmul + lsmul (heavy ALU), wide_fifo, zreg, ...
colemark2k/   the colemark2k benchmark sources
logs/         coremark, embench and colemark2k results for every core
docs/         the block diagram (zoltraak_z10k.svg) and references.bib
ancillary/    the original sketches and whiteboard
```

## Citations

I designed Zoltraak independently and only found this prior work afterwards. These are the papers closest to it:

- **FIFO stations with dependence-based steering.** Each station is a FIFO, only its head issues, and a consumer is steered behind its producer or into an empty station. That is essentially the dependence-based scheduler of S. Palacharla, N. P. Jouppi and J. E. Smith, "Complexity-Effective Superscalar Processors," *ISCA* 1997.
- **Group commit.** IBM's POWER4 also tracks and completes instructions in groups, through its Group Completion Table: J. M. Tendler, J. S. Dodson, J. S. Fields Jr., H. Le and B. Sinharoy, "POWER4 System Microarchitecture," *IBM Journal of Research and Development* 46(1), 2002.
- **Banked LUTRAM register file.** The board build's PRF uses a live value table to pick the bank on reads: C. E. LaForest and J. G. Steffan, "Efficient Multi-Ported Memories for FPGAs," *FPGA* 2010.
- **SonicBOOM**, the main comparison: J. Zhao, B. Korpan, A. Gonzalez and K. Asanović, "SonicBOOM: The 3rd Generation Berkeley Out-of-Order Machine," *CARRV* 2020.
- **Embench-IoT:** D. Patterson, J. Bennett, P. Dabbelt, C. Garlati and G. S. Madhusudan, "Embench: Recruiting for the Long Overdue and Deserved Demise of Dhrystone as a Benchmark for Embedded Computing," [github.com/embench/embench-iot](https://github.com/embench/embench-iot).
- **CoreMark:** EEMBC, [github.com/eembc/coremark](https://github.com/eembc/coremark).

The full lineage BibTeX is located in [`docs/references.bib`](docs/references.bib).

**Code by others.** [`generic_FIFO.vhdl`](src/generic_FIFO.vhdl) is by Dr. Larry Pyeatt, who gave it out as free-use code a few semesters ago. `colemark2k/polyxor32.c` is ported from Orson Peters' PolyXOR128 (see [colemark2k](#colemark2k)).

### Citing Zoltraak

A paper is in preparation. Until it's out, please cite this repository:

```bibtex
@misc{cole_zoltraak,
  author       = {Christopher J. Cole},
  title        = {Zoltraak {Z10k}: A Group-Commit Out-of-Order {RISC-V} Core},
  year         = {TBD},
  howpublished = {\url{https://github.com/ef1500/zoltraak-z10k}},
  note         = {Paper in preparation}
}
```
