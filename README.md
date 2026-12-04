<div align="center">

<h1>Zoltraak Z10k</h1>

<p>
<b>Christopher J. Cole</b><br>
South Dakota School of Mines &amp; Technology
</p>

<p><i>An out-of-order RISC-V core that never executes past an unresolved branch</i></p>

<p><sub>5.47 CoreMark/MHz on a Nexys A7-100T. Fewer cycles than NaxRiscv on 17 of 19 Embench-IoT benchmarks and on CoreMark, running from single-cycle memory.</sub></p>


<p><i>"It's ordinary reordering logic"</i></p>


<p>
<code>RV32I + Zmmul + Zbc</code> · <code>VHDL-2008</code> · <code>3-wide</code> · runs on a Nexys A7-100T
</p>

</div>

---

<div align="center">
<img src="docs/zoltraak_z10k.svg" alt="Zoltraak Z10k block diagram" width="100%">
</div>

Zoltraak is a 3-wide, out-of-order RV32I core that **commits in groups**. Instead of retiring instructions one by one from a reorder buffer, it keeps in-flight instructions in order by group, holds results only for the group at the head (the *commit station*), and retires that whole group in one cycle. 

I designed it from my own sketches (shown [below](#from-sketch-to-silicon)) and wrote it in VHDL. It runs on a Nexys A7-100T FPGA, where it passes CoreMark and my own 25-kernel suite, colemark2k (see [colemark2k](#colemark2k)). It also passes Embench-IoT in simulation of its RTL, because Embench needs more memory than the board has.

> **Where it started.** Zoltraak began as a CENG 325 assignment at South Dakota School of Mines &amp; Technology: a single-cycle, in-order RV32I core, with the ALU from an earlier project. The out-of-order design is my own work on top of it. The top-level entity's ports and bus protocol are still the assignment's, and the few lines in `cpu32.vhdl` that came with it are marked `(PROFESSOR)`. The course's assignment text, testbench and provided components are not in this repository.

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
- **Note:** an instruction only executes when its group is the CS, or the next group while the CS commits. So nothing younger than an unresolved branch ever runs, and three things follow:
  - **Stores write memory right away**, so there's no store buffer.
  - **Loads never need forwarding** from a store.
  - **The PRF only ever holds committed values.** Consumers read results that have executed but not committed straight out of the CS.
- **Flush is cheap.** When a mispredicted station branch commits, everything left in the stations, the memory queue and the Baby Queue is younger, so it's all cleared. The branch was the last thing in its group, so the retirement RAT is already the correct RAT. Every register it doesn't point at is free, and the flight list is simply dumped.

**How this differs from a ROB.** The Baby Queue keeps the same per-instruction bookkeeping a ROB does in a core with a renamed physical register file. For each in-flight instruction, in order, it keeps the architectural register and the new and old physical tags, in up to 4 groups of 6 slots. What changes:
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

Every number here is a raw measurement from the logs in [`logs/`](logs): the cycles each core took, the instructions it retired, and its IPC (its own instructions divided by its own cycles). No core's numbers are scaled to another's. Read the setup first, because the cores differ in ISA and memory.

### How the runs were set up

| core | configuration | ISA built for | memory | counters |
|---|---|---|---|---|
| **Zoltraak** | this core | `rv32i` + Zmmul, plus Zbc for colemark2k | single-cycle instruction and data memories, no caches | cycles counted by the harness; instructions from Spike running the same binary (the core has no instret counter) |
| SonicBOOM | Chipyard 1.15 `LargeBoomV3Config`: 3-wide decode, 96-entry ROB, in Verilator | `rv64i` + Zicsr + Zmmul (BOOM has no RV32 build) | 32 KB L1 I and D caches, an L2, DRAMSim2 DRAM | its own `mcycle` / `minstret` |
| NaxRiscv | default `naxriscv.Gen` RV32: 2-wide decode and dispatch, 64-entry ROB, its own Verilator testbench | `rv32i` + Zicsr + Zmmul | 16 KB 4-way I and D caches, default memory latency | its own `mcycle` / `minstret` |
| VexRiscv | `GenFullNoMmuMaxPerf`, with `mcycle` / `minstret` made readable: 5-stage in order, its own regression testbench | `rv32i` + Zicsr + Zmmul | 8 KB direct-mapped I and D caches, no random stalls | its own `mcycle` / `minstret` |
| PicoRV32 | `picorv32_axi` with barrel shifter, fast multiplier and dual-port register file: multi-cycle, no pipeline | `rv32i` + Zicsr + Zmmul | its own testbench memory, no random delays, no caches | its own `rdcycle` / `rdinstret` |

- **Compiler:** every core's code is built with GCC 15.2 at `-O2`.
- **Embench:** NaxRiscv, VexRiscv and PicoRV32 run the same object code. Zoltraak's build is the same code without the counter reads, which is why its Spike count is 3 instructions lower.
- **colemark2k:** Zoltraak's build includes Zbc, which only the three carryless-multiply kernels use. Every other core runs those three as a shift-and-XOR loop.
- **Where Zoltraak ran:**
  - **On the board:** colemark2k and the 1000-iteration CoreMark.
  - **In Verilator:** Embench needs more memory than the board has, so it ran on the RTL synthesized by GHDL, with the board harness's bus rules. Before any Embench run, that simulation matched the board cycle for cycle on three colemark2k runs.
  - **In GHDL:** the 10-iteration CoreMark ran in GHDL simulation, which gives the same cycle count as the board.
- **Memory:** Zoltraak's loads never wait, while every other core's loads go through its caches or testbench memory. Keep this in mind when reading the tables side by side.

### Embench-IoT 1.0

All 19 benchmarks, with the C unmodified. Every run passes Embench's own `verify_benchmark`. Cycles and instructions cover Embench's timed region, which starts after one untimed warm-up run. Logs: [`logs/embench`](logs/embench).

**Cycles**

| benchmark | Zoltraak | BOOM | NaxRiscv | VexRiscv | PicoRV32 |
|---|---|---|---|---|---|
| aha-mont64 | 2,306,477 | 923,513 | 2,836,790 | 5,008,904 | 14,258,895 |
| crc32 | 2,611,907 | 2,592,426 | 2,267,594 | 4,527,703 | 13,931,462 |
| cubic | 17,291,693 | 13,276,125 | 24,077,174 | 38,490,640 | 87,303,837 |
| edn | 1,634,716 | 1,212,331 | 2,039,135 | 4,124,724 | 14,811,688 |
| huffbench | 1,337,936 | 1,752,767 | 1,862,412 | 2,721,083 | 8,272,644 |
| matmult-int | 1,956,637 | 1,566,711 | 1,982,220 | 3,973,939 | 13,788,569 |
| minver | 6,968,986 | 4,865,376 | 10,166,203 | 15,978,191 | 40,236,177 |
| nbody | 9,665,303 | 7,255,197 | 14,900,498 | 18,076,202 | 44,970,766 |
| nettle-aes | 2,276,778 | 1,776,439 | 2,344,508 | 4,928,742 | 15,185,776 |
| nettle-sha256 | 1,876,330 | 1,376,062 | 2,035,999 | 4,186,748 | 12,531,254 |
| nsichneu | 2,097,841 | 2,143,474 | 3,558,171 | 8,011,577 | 9,541,614 |
| picojpeg | 2,155,134 | 1,683,868 | 2,170,027 | 3,886,675 | 13,123,481 |
| qrduino | 1,804,582 | 2,411,582 | 2,418,418 | 3,451,133 | 10,169,040 |
| sglib-combined | 1,740,566 | 1,969,284 | 2,327,131 | 3,406,678 | 9,264,767 |
| slre | 1,704,627 | 1,192,261 | 1,675,459 | 2,923,213 | 9,518,466 |
| st | 10,808,751 | 9,968,611 | 16,361,253 | 20,065,897 | 52,614,026 |
| statemate | 1,021,310 | 807,233 | 1,049,619 | 1,818,721 | 6,677,737 |
| ud | 1,906,814 | 1,931,357 | 2,494,247 | 4,744,485 | 14,050,086 |
| wikisort | 1,612,385 | 1,747,030 | 2,375,291 | 3,608,248 | 10,217,115 |

**Instructions retired** (BOOM's are RV64 instructions, everyone else's are RV32)

| benchmark | Zoltraak | BOOM | NaxRiscv | VexRiscv | PicoRV32 |
|---|---|---|---|---|---|
| aha-mont64 | 4,475,855 | 1,910,735 | 4,475,858 | 4,475,858 | 4,475,858 |
| crc32 | 4,005,402 | 4,354,081 | 4,005,405 | 4,005,405 | 3,831,152 |
| cubic | 24,978,199 | 13,704,673 | 24,978,202 | 24,978,202 | 24,978,202 |
| edn | 3,466,757 | 3,400,201 | 3,466,760 | 3,466,760 | 3,466,760 |
| huffbench | 2,164,094 | 2,236,887 | 2,164,097 | 2,164,097 | 2,164,097 |
| matmult-int | 3,179,385 | 3,180,665 | 3,179,388 | 3,179,388 | 3,179,388 |
| minver | 11,419,201 | 8,447,727 | 11,419,204 | 11,419,204 | 11,419,204 |
| nbody | 12,972,394 | 7,406,478 | 12,972,397 | 12,972,397 | 12,972,397 |
| nettle-aes | 4,410,260 | 5,031,270 | 4,410,263 | 4,410,263 | 4,410,263 |
| nettle-sha256 | 3,867,986 | 3,866,547 | 3,867,989 | 3,867,989 | 3,867,989 |
| nsichneu | 2,236,760 | 2,574,052 | 2,236,763 | 2,236,763 | 2,236,763 |
| picojpeg | 3,435,305 | 3,520,422 | 3,435,308 | 3,435,308 | 3,435,308 |
| qrduino | 2,780,637 | 3,005,693 | 2,780,640 | 2,780,640 | 2,780,640 |
| sglib-combined | 2,316,404 | 2,384,387 | 2,316,407 | 2,316,407 | 2,316,407 |
| slre | 2,496,927 | 2,545,216 | 2,496,930 | 2,496,930 | 2,496,930 |
| st | 15,125,080 | 9,551,094 | 15,125,083 | 15,125,083 | 15,125,083 |
| statemate | 1,594,799 | 1,638,009 | 1,594,802 | 1,594,802 | 1,594,802 |
| ud | 3,842,847 | 4,339,458 | 3,842,850 | 3,842,850 | 3,842,850 |
| wikisort | 2,777,260 | 2,510,730 | 2,777,263 | 2,777,263 | 2,777,262 |

**IPC**

| benchmark | Zoltraak | BOOM | NaxRiscv | VexRiscv | PicoRV32 |
|---|---|---|---|---|---|
| aha-mont64 | 1.941 | 2.069 | 1.578 | 0.894 | 0.314 |
| crc32 | 1.534 | 1.680 | 1.766 | 0.885 | 0.275 |
| cubic | 1.445 | 1.032 | 1.037 | 0.649 | 0.286 |
| edn | 2.121 | 2.805 | 1.700 | 0.840 | 0.234 |
| huffbench | 1.617 | 1.276 | 1.162 | 0.795 | 0.262 |
| matmult-int | 1.625 | 2.030 | 1.604 | 0.800 | 0.231 |
| minver | 1.639 | 1.736 | 1.123 | 0.715 | 0.284 |
| nbody | 1.342 | 1.021 | 0.871 | 0.718 | 0.288 |
| nettle-aes | 1.937 | 2.832 | 1.881 | 0.895 | 0.290 |
| nettle-sha256 | 2.061 | 2.810 | 1.900 | 0.924 | 0.309 |
| nsichneu | 1.066 | 1.201 | 0.629 | 0.279 | 0.234 |
| picojpeg | 1.594 | 2.091 | 1.583 | 0.884 | 0.262 |
| qrduino | 1.541 | 1.246 | 1.150 | 0.806 | 0.273 |
| sglib-combined | 1.331 | 1.211 | 0.995 | 0.680 | 0.250 |
| slre | 1.465 | 2.135 | 1.490 | 0.854 | 0.262 |
| st | 1.399 | 0.958 | 0.924 | 0.754 | 0.287 |
| statemate | 1.562 | 2.029 | 1.519 | 0.877 | 0.239 |
| ud | 2.015 | 2.247 | 1.541 | 0.810 | 0.274 |
| wikisort | 1.722 | 1.437 | 1.169 | 0.770 | 0.272 |
| **geomean** | **1.606** | **1.678** | **1.296** | **0.761** | **0.269** |

### colemark2k

My own suite of 25 kernels, in [`colemark2k/`](colemark2k), written mostly for **my own use cases and to exercise the carryless multiplier**s in the heavy ALUs. Each kernel has 17 speed instances with different seeds, and every result is checked against a golden output. Zoltraak's runs are from the board, and all of them pass. Each of the other cores runs every instance twice:
- **cold:** straight from reset.
- **warm:** again straight after, with caches and predictors trained.

Zoltraak has no caches, and its runs are from reset. Results, including the 12 throughput instances per kernel that the tables below don't use: [`logs/colemark2k`](logs/colemark2k). See [Further Work](#further-work).

> [!NOTE]
> **These are not SPEC benchmarks.** Some kernels share their names with SPEC CPU programs: `astar`, `sjeng`, `gzip`, `libquantum`, `hmmer` and `espresso`. Each is a small kernel I wrote myself, modelled on what that program does (A\* search, alpha-beta game-tree search, LZ77 and Huffman, quantum gate simulation, profile-HMM Viterbi, two-level logic minimization). None of them contains SPEC code, and their results are not comparable to SPEC scores. Likewise, `libavif` is named after the AOMedia library but is my own small AVIF-style encode and decode, with none of the library's code.

`polyxor32` is an altered 32-bit port of Orson Peters' [PolyXOR128](https://github.com/orlp/polyxor), used under the zlib licence. Its licence notice is at the top of [`polyxor32.c`](colemark2k/polyxor32.c).

**Cycles**, the mean of the 17 speed instances

| kernel | Zoltraak | BOOM cold | BOOM warm | NaxRiscv cold | NaxRiscv warm | VexRiscv cold | VexRiscv warm | PicoRV32 cold | PicoRV32 warm |
|---|---|---|---|---|---|---|---|---|---|
| astar | 41,827 | 56,236 | 52,308 | 67,282 | 57,449 | 78,875 | 78,003 | 233,137 | 233,193 |
| cfd | 87,039 | 85,882 | 82,939 | 92,834 | 86,932 | 161,138 | 159,305 | 576,382 | 576,438 |
| crc32 | 69,789 | 348,128 | 345,466 | 462,832 | 458,190 | 774,925 | 773,834 | 2,303,075 | 2,303,128 |
| div | 28,779 | 45,662 | 43,428 | 52,497 | 46,311 | 54,455 | 53,877 | 156,896 | 156,949 |
| espresso | 37,109 | 36,009 | 33,929 | 47,506 | 41,828 | 63,483 | 62,545 | 201,619 | 201,672 |
| factorial | 28,907 | 41,894 | 31,617 | 51,037 | 45,360 | 66,391 | 65,165 | 190,770 | 190,826 |
| fft | 42,818 | 38,174 | 31,920 | 54,728 | 45,819 | 89,721 | 88,811 | 285,751 | 285,807 |
| fnv1a | 33,234 | 31,729 | 31,098 | 32,121 | 30,800 | 53,014 | 52,314 | 185,487 | 185,540 |
| gzip | 61,488 | 54,517 | 51,306 | 79,932 | 71,863 | 114,560 | 113,238 | 350,234 | 350,290 |
| hmmer | 98,478 | 85,825 | 81,239 | 113,325 | 103,167 | 186,314 | 185,298 | 553,817 | 553,873 |
| huffman | 92,961 | 138,052 | 134,886 | 159,865 | 146,313 | 178,320 | 176,628 | 529,228 | 529,284 |
| karatsuba | 52,578 | 762,082 | 760,204 | 811,608 | 768,241 | 923,841 | 922,990 | 2,441,320 | 2,441,373 |
| libavif | 62,811 | 60,718 | 52,417 | 88,236 | 76,752 | 131,053 | 129,388 | 420,187 | 420,243 |
| libquantum | 53,534 | 65,753 | 62,990 | 85,129 | 75,455 | 100,136 | 99,418 | 276,736 | 276,789 |
| matmul | 28,177 | 25,326 | 24,605 | 36,722 | 35,494 | 76,649 | 75,788 | 246,214 | 246,267 |
| perlin2d | 60,158 | 100,445 | 96,857 | 110,632 | 101,784 | 129,458 | 128,581 | 387,457 | 387,510 |
| perlin3d | 77,611 | 109,569 | 103,865 | 121,162 | 111,098 | 162,061 | 160,956 | 463,691 | 463,747 |
| polyxor32 | 26,506 | 870,002 | 854,516 | 904,674 | 831,524 | 1,061,781 | 1,060,240 | 2,603,304 | 2,603,360 |
| qfptrig | 51,838 | 81,521 | 76,949 | 100,353 | 83,632 | 98,939 | 97,669 | 286,612 | 286,668 |
| radon | 67,970 | 54,766 | 50,846 | 81,637 | 77,122 | 145,089 | 143,648 | 435,914 | 435,967 |
| rem | 58,799 | 113,588 | 109,662 | 118,331 | 110,736 | 119,252 | 118,462 | 336,419 | 336,475 |
| rgx | 207,619 | 179,052 | 175,314 | 231,466 | 221,643 | 405,387 | 403,861 | 1,303,777 | 1,303,833 |
| sieve | 113,764 | 81,523 | 80,201 | 109,060 | 100,682 | 173,855 | 172,957 | 528,047 | 528,100 |
| sjeng | 100,318 | 78,009 | 74,203 | 101,957 | 94,568 | 173,788 | 172,980 | 532,561 | 532,617 |
| tenmul | 13,472 | 13,707 | 12,134 | 19,922 | 16,686 | 33,513 | 31,945 | 99,675 | 99,731 |

**Instructions retired**, the mean of the 17 speed instances (BOOM's are RV64 instructions). Warm runs retire the same instructions as cold ones.

| kernel | Zoltraak | BOOM | NaxRiscv | VexRiscv | PicoRV32 |
|---|---|---|---|---|---|
| astar | 64,340 | 70,686 | 64,340 | 64,340 | 64,340 |
| cfd | 147,988 | 217,225 | 147,988 | 147,988 | 147,988 |
| crc32 | 112,467 | 677,752 | 666,254 | 666,254 | 666,252 |
| div | 45,996 | 48,878 | 45,996 | 45,996 | 45,994 |
| espresso | 53,759 | 56,341 | 53,759 | 53,759 | 53,753 |
| factorial | 51,541 | 56,810 | 51,541 | 51,541 | 51,541 |
| fft | 74,809 | 77,996 | 74,809 | 74,809 | 74,809 |
| fnv1a | 51,375 | 55,786 | 51,375 | 51,375 | 51,373 |
| gzip | 104,255 | 110,144 | 104,255 | 104,255 | 104,255 |
| hmmer | 132,185 | 138,941 | 132,185 | 132,185 | 132,185 |
| huffman | 150,097 | 154,120 | 150,097 | 150,097 | 150,097 |
| karatsuba | 92,726 | 696,737 | 697,900 | 697,900 | 697,898 |
| libavif | 117,366 | 124,994 | 117,366 | 117,366 | 117,366 |
| libquantum | 71,504 | 63,281 | 71,504 | 71,504 | 71,500 |
| matmul | 59,923 | 68,579 | 59,923 | 59,923 | 59,919 |
| perlin2d | 109,868 | 112,720 | 109,868 | 109,868 | 109,474 |
| perlin3d | 129,392 | 131,707 | 129,392 | 129,392 | 129,392 |
| polyxor32 | 49,003 | 760,492 | 753,957 | 753,957 | 753,957 |
| qfptrig | 83,329 | 83,312 | 83,329 | 83,329 | 83,329 |
| radon | 120,963 | 135,208 | 120,963 | 120,963 | 120,961 |
| rem | 96,124 | 100,041 | 96,124 | 96,124 | 96,124 |
| rgx | 346,954 | 383,475 | 346,954 | 346,954 | 346,954 |
| sieve | 148,856 | 148,989 | 148,856 | 148,856 | 148,853 |
| sjeng | 152,788 | 157,907 | 152,788 | 152,788 | 152,788 |
| tenmul | 25,857 | 27,111 | 25,857 | 25,857 | 25,857 |

**IPC**, the median of the 17 speed instances, with a geomean over the 25 kernels

| kernel | Zoltraak | BOOM cold | BOOM warm | NaxRiscv cold | NaxRiscv warm | VexRiscv cold | VexRiscv warm | PicoRV32 cold | PicoRV32 warm |
|---|---|---|---|---|---|---|---|---|---|
| astar | 1.538 | 1.251 | 1.348 | 0.947 | 1.116 | 0.818 | 0.828 | 0.275 | 0.275 |
| cfd | 1.700 | 2.529 | 2.620 | 1.593 | 1.702 | 0.918 | 0.929 | 0.257 | 0.257 |
| crc32 | 1.611 | 1.947 | 1.961 | 1.436 | 1.450 | 0.860 | 0.861 | 0.289 | 0.289 |
| div | 1.598 | 1.073 | 1.129 | 0.876 | 0.996 | 0.845 | 0.854 | 0.293 | 0.293 |
| espresso | 1.449 | 1.564 | 1.669 | 1.131 | 1.288 | 0.847 | 0.860 | 0.267 | 0.267 |
| factorial | 1.785 | 1.357 | 1.795 | 1.010 | 1.134 | 0.777 | 0.791 | 0.270 | 0.270 |
| fft | 1.747 | 2.040 | 2.441 | 1.363 | 1.633 | 0.834 | 0.842 | 0.262 | 0.262 |
| fnv1a | 1.546 | 1.757 | 1.793 | 1.600 | 1.669 | 0.969 | 0.982 | 0.277 | 0.277 |
| gzip | 1.697 | 2.020 | 2.148 | 1.304 | 1.452 | 0.910 | 0.921 | 0.298 | 0.298 |
| hmmer | 1.344 | 1.625 | 1.722 | 1.175 | 1.283 | 0.711 | 0.715 | 0.239 | 0.239 |
| huffman | 1.615 | 1.116 | 1.143 | 0.935 | 1.023 | 0.842 | 0.850 | 0.284 | 0.284 |
| karatsuba | 1.763 | 0.916 | 0.916 | 0.861 | 0.909 | 0.756 | 0.756 | 0.286 | 0.286 |
| libavif | 1.869 | 2.061 | 2.386 | 1.333 | 1.529 | 0.895 | 0.907 | 0.279 | 0.279 |
| libquantum | 1.339 | 0.960 | 0.998 | 0.840 | 0.946 | 0.714 | 0.720 | 0.258 | 0.258 |
| matmul | 2.127 | 2.708 | 2.788 | 1.632 | 1.689 | 0.782 | 0.791 | 0.243 | 0.243 |
| perlin2d | 1.827 | 1.122 | 1.163 | 0.993 | 1.081 | 0.849 | 0.855 | 0.282 | 0.282 |
| perlin3d | 1.668 | 1.201 | 1.266 | 1.071 | 1.165 | 0.805 | 0.811 | 0.279 | 0.279 |
| polyxor32 | 1.848 | 0.871 | 0.888 | 0.830 | 0.905 | 0.710 | 0.711 | 0.290 | 0.290 |
| qfptrig | 1.607 | 1.022 | 1.085 | 0.830 | 0.997 | 0.842 | 0.853 | 0.291 | 0.291 |
| radon | 1.780 | 2.481 | 2.671 | 1.482 | 1.568 | 0.834 | 0.843 | 0.278 | 0.278 |
| rem | 1.635 | 0.881 | 0.913 | 0.813 | 0.868 | 0.806 | 0.811 | 0.286 | 0.286 |
| rgx | 1.671 | 2.139 | 2.183 | 1.495 | 1.564 | 0.855 | 0.859 | 0.266 | 0.266 |
| sieve | 1.311 | 1.827 | 1.859 | 1.363 | 1.476 | 0.856 | 0.861 | 0.282 | 0.282 |
| sjeng | 1.524 | 2.025 | 2.134 | 1.489 | 1.617 | 0.879 | 0.884 | 0.287 | 0.287 |
| tenmul | 1.919 | 1.978 | 2.236 | 1.298 | 1.550 | 0.772 | 0.810 | 0.259 | 0.259 |
| **geomean** | **1.650** | **1.523** | **1.621** | **1.155** | **1.272** | **0.825** | **0.834** | **0.275** | **0.275** |

### CoreMark

**On the board:** 87.589418 iterations/s at 16 MHz, which is **5.47 CoreMark/MHz**. That's 1000 iterations over 11.42 s, reported as "Correct operation validated", and the validation run also passes. The report line from [`logs/CoreMark/board_cm1000.log`](logs/CoreMark/board_cm1000.log):

```
CoreMark 1.0 : 87.589418 / GCC15.2.1 20251122 -march=rv32i_zmmul -mabi=ilp32 -std=gnu17 -O2 -ffunction-sections -fdata-sections -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -DITERATIONS=1000 -DPERFORMANCE_RUN=1 -DHAS_FLOAT=1 -DCM_BOARD=16000000 -Wl,--gc-sections / STACK
```

**Simulation Results (10 iterations each)** ([`logs/CoreMark/coremark_runs.log`](logs/CoreMark/coremark_runs.log)). The timed region starts from a cold start. CoreMark/MHz is 10 iterations × 10⁶ ÷ cycles. A 1000-iteration BOOM run is in progress.

| core | cycles (10 iterations) | instructions | IPC | CoreMark/MHz |
|---|---|---|---|---|
| Zoltraak | 1,825,819 | 2,880,520 | 1.578 | 5.48 |
| SonicBOOM (LargeBoomV3) | 1,719,502 | 3,349,151 | 1.948 | 5.82 |
| NaxRiscv | 2,153,501 | 2,880,523 | 1.338 | 4.64 |
| VexRiscv | 3,822,962 | 2,880,523 | 0.753 | 2.62 |
| PicoRV32 | 10,952,755 | 2,880,523 | 0.263 | 0.91 |

## Carryless multiplication (Zbc)

Modern hashes and checksums (polyxor, chainhash, hayahash) are built on carryless multiplication: multiplying two polynomials over GF(2), where partial products are XORed instead of added. x86 has `PCLMULQDQ` (though such hashes actually rely on the VPCLMULQDQ extension), and ARM has `PMULL` on its crypto extensions. Zoltraak implements RISC-V **Zbc** in its heavy ALUs, alongside regular multiplication:

- [`kclmul.vhdl`](src/kclmul.vhdl) is my own carryless multiplier. I looked at Karatsuba and decided against it, because at 64 bits it would hurt more than help. It produces `clmul`, `clmulh` and `clmulr` together.
- [`halu32.vhdl`](src/halu32.vhdl) is the heavy ALU. It pairs the carryless multiplier with the Zmmul multiplier (`mul`, `mulh`, `mulhsu`, `mulhu`). Decode sends every heavy op to RS5 to RS7, so heavy ops never share a station with ordinary ALU ops.

- Both are written generically, so they can be widened later (for SIMD, for example) without a rework.

On the three colemark2k kernels built for carryless multiply, Zoltraak runs one instruction for each carryless multiply. The other cores, which have no Zbc, run a shift-and-XOR loop in its place. These are the cycles from the colemark2k table above:

| kernel | Zoltraak | BOOM cold | BOOM warm | NaxRiscv cold | NaxRiscv warm | VexRiscv cold | VexRiscv warm | PicoRV32 cold | PicoRV32 warm |
|---|---|---|---|---|---|---|---|---|---|
| crc32 | 69,789 | 348,128 | 345,466 | 462,832 | 458,190 | 774,925 | 773,834 | 2,303,075 | 2,303,128 |
| karatsuba | 52,578 | 762,082 | 760,204 | 811,608 | 768,241 | 923,841 | 922,990 | 2,441,320 | 2,441,373 |
| polyxor32 | 26,506 | 870,002 | 854,516 | 904,674 | 831,524 | 1,061,781 | 1,060,240 | 2,603,304 | 2,603,360 |

## FPGA implementation

There are two different Vivado builds of Zoltraak, and their numbers differ for that reason.

`src/ooo_pkg.vhdl` has three FPGA switches, and all three default to `false`:

| switch | `false` (the default, and the simulation build) | `true` |
|---|---|---|
| `PRF_LUTRAM` | one register per physical register, so Vivado builds the PRF from flip-flops | the PRF is six LUTRAM banks, one per commit slot, with a live value table that records which bank holds each register's newest value |
| `BP_LUTRAM` | one register per TAGE entry, so the predictor tables are flip-flops | each TAGE table's tag, counter and useful bits are one dual-port LUTRAM. The valid bits stay in flip-flops |
| `HALU_DSP` | the heavy ALUs multiply with `lsmul`, in LUTs | the heavy ALUs multiply on DSP48s |

Every FPGA number below comes from builds with all three switches set to `true`. That covers both board bitstreams and the out-of-context build. The switches don't change behavior: the LUTRAM versions are cycle-for-cycle the same as the flip-flop versions.

**1. The board build** (`prf_16_cm`). This is the core inside the board harness, on the Nexys A7-100T (XC7A100T-1CSG324C), with Vivado 2026.1. This build ran the 1000-iteration CoreMark. The colemark2k board runs used `prf_16`, which has the same core sources and switch settings. The only difference is that `prf_16_cm`'s harness adds a CoreMark timer.

> [!IMPORTANT] 
> Yes, I'm aware that these numbers suck. With the switches off, the PRF and the branch predictor's tables are built from registers, so Vivado puts them in flip-flops. Moving them to LUTRAM with the switches above helped. I also tried pipelining branch resolution into its own stage and renaming in parallel in the fetch stage. That version cost IPC (4.5% more cycles on colemark2k), so I kept the design as it is. Clock is pretty low due to these issues, I presume. Have not investigated further (yet).

| | |
|---|---|
| clock | 16 MHz, met with +1.563 ns slack. 17 MHz fails (−1.529 ns). |
| core LUTs | 39,062 (61.6% of the chip), 5,224 of them used as LUTRAM |
| core flip-flops | 9,682 (7.6%) |
| DSPs | 12 |
| block RAM | 0 |
| critical path | 60.09 ns, 61 logic levels |
| CoreMark, measured on the board | 87.59 iterations/s, 5.47 CoreMark/MHz (1000 iterations) |

Here is what the 5,224 LUTRAM LUTs hold, from Vivado's hierarchical utilization report:

| what | LUTRAM LUTs |
|---|---|
| PRF, 6 banks × 836 | 5,016 |
| TAGE tables (tag, counter and useful bits), 4 × 52 | 208 |
| total | 5,224 |

Nothing else in the core is in LUTRAM. All of the core's other storage is flip-flops, including the PRF's live value table, the predictor's valid bits and global history (1,568 flip-flops in the predictor), the reservation stations, the Baby Queue and the return address stack. The harness's instruction and data memories are also LUTRAM (9,856 LUTs), but they sit outside the core and aren't counted here.

**2. Next to NaxRiscv and VexRiscv** (out of context). Each core is built alone on the same part, with the same flow and Vivado's default settings, and no harness or pins. Zoltraak's build uses the same sources and switch settings as `prf_16_cm`, and its 5,224 LUTRAM LUTs break down the same way. Each is shown at the fastest whole-MHz clock it met; the next target up failed.

| core | clock met (slack) | next target (slack) | LUTs (as RAM) | FFs | BRAM36 | DSPs |
|---|---|---|---|---|---|---|
| Zoltraak | 15 MHz (+0.013 ns) | 16 MHz (−1.309 ns) | 36,685 (5,224) | 9,615 | 0 | 12 |
| NaxRiscv | 105 MHz (+0.167 ns) | 110 MHz (−0.088 ns) | 12,847 (3,195) | 7,978 | 24 | 4 |
| VexRiscv | 145 MHz (+0.064 ns) | 150 MHz (−0.024 ns) | 1,809 (0) | 1,314 | 7 | 4 |

How to read these two tables together:
- **Why Zoltraak's numbers differ between them.** These are separate Vivado runs with different surroundings. The board build places the core next to the harness, and the out-of-context build places it alone. The board build met 16 MHz; the out-of-context build failed it by 1.309 ns.
- **Memory isn't counted the same way.** NaxRiscv's and VexRiscv's counts include their caches, which are most of their BRAM. Zoltraak has no caches, and its single-cycle memories sit outside the core, so they aren't counted. In the board build the harness takes 10,801 LUTs, 9,856 of them the memories' LUTRAM. See [Further Work](#further-work).

## Verification

- **Spike:** 186 out of 186 test programs end in the same architectural state on Zoltraak as on Spike, the RISC-V reference simulator, run with `--isa=rv32im_zbc`.
- **Board against simulation:** the board runs cycle-exact with simulation (CoreMark gives the same cycle count on both), and all 725 colemark2k runs pass on the board.
- **Self-checking benchmarks:** every Embench benchmark passes its own `verify_benchmark`, and CoreMark validates its CRCs.
- **Course testbench:** the original CENG 325 grading testbench (not included here) scores 100 / 100.

## Running it

> [!IMPORTANT] 
> The reason that Zoltraak Z10k is written in VHDL is because that was expected of me for the CENG 325 assignment. 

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

### Further Work
- Caches and stuff (DCache, ICache)
- Making the timing not suck (mostly the PRF's fault)
  - the HALUs also cause a lotta lag. Cutting down to one really helped but ipc tanked.
- Tightening my bench suite
- SIMD extensions / Vector Unit

### Citing Zoltraak

A paper is in preparation. Until it's out, please cite this repository:

```bibtex
@misc{cole_zoltraak,
  author       = {Christopher J. Cole},
  title        = {Zoltraak {Z10k}: A Group-Commit Out-of-Order {RISC-V} Core},
  year         = {2026},
  howpublished = {\url{https://github.com/ef1500/zoltraak-z10k}},
  note         = {Paper in preparation}
}
```
