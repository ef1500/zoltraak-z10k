-- Zoltraak Z10k, the top level.
-- This started as CENG 325 Project 3: a single-cycle, in-order RV32I
-- datapath (the textbook chapter 4 one). Everything past that is mine.
-- The entity (ports and bus protocol) is still the assignment's, so the
-- course grading bench hooks up unchanged, and the bits marked
-- (PROFESSOR) below came with it. The assignment text and the course kit
-- live in course/ceng325, which is kept out of the public repo.

-- OUT OF ORDER IMPLEMENTATION (ZOLTRAAK Z10k CORE)
-- (ALMOST AS FAST AS SonicBOOM!!!)
-- CHRISTOPHER J. COLE (ME)
-- Note: This is probably the HARDEST thing I've ever done.
-- Using my own custom OoO design I made specifically for this project.
-- An In-order core is too easy:tm:, so I'm making it out of order.
--
-- An OoO Design, 3 wide, speculative, one-group commit station that's
-- CSW slots wide
--
--  IF x3 --> R+RAT x3 --+--> RS1 -> ALU1  --+
--                       +--> RS2 -> ALU2  --+
--                       +--> RS3 -> ALU3  --+
--                       +--> RS4 -> ALU4  --+--> CDB --> CS --commit--> PRF
--                       +--> RS5 -> HALU1 --+
--                       +--> RS6 -> HALU2 --+
--                       +--> RS7 -> HALU3 --+
--                       +--> MQ  -> mem   --+
--                       +--> baby queue (groups waiting for the CS)
--
-- Fetch: up to 3 instructions a cycle (i_data, i_data1, i_data2). A bundle
--   stops at the first branch/jal/jalr, so there's only ever one thing to
--   predict per cycle, and a branch is always the LAST thing in its group.
--   The grading bench only has i_data, so i_wide defaults to '0' and then
--   it's one at a time.
-- R+RAT: renames up to 3 a cycle into the open group (the baby queue's
--   tail). A source written by an earlier slot in the same bundle gets
--   that slot's new tag. Every instruction that has to land somewhere
--   (writes a register, sw, or a branch that wasn't ready) gets a slot in
--   the open group. It closes and goes into the baby queue when:
--     * it's full (CSW slots, a few bundles' worth)
--     * it got a station branch (that has to be the last thing in it)
--     * it's the CS (baby queue empty) and rename had nothing for it this
--       cycle, so it doesn't sit there forever
-- CS (commit station): the group at the head of the baby queue, or the
--   open group itself if the baby queue is empty (it can execute and land
--   while it's still filling, it just can't commit until it closes). Results
--   land in its slots off the CDB. Once every slot has landed the whole
--   group commits to the PRF at once, the retirement RAT points at it,
--   and the RTs go back on the free list. That same cycle the next group
--   is allowed to start landing, so a group can commit every cycle.
-- The rule that makes everything else free: an instruction only executes
--   when its group is the CS group, or the next one while the CS group
--   commits. So nothing younger than an unresolved branch ever runs:
--     * stores can write memory right away (no store buffer)
--     * loads never need forwarding from a store
--     * the PRF only ever has committed values in it
-- Forwarding: a consumer reads a landed (not yet committed) result straight
--   out of the CS. R+RAT also reads the CDB live, so a branch can resolve
--   on a value that is being computed this same cycle.
-- Branches: if both operands are ready in R+RAT, it resolves right there
--   (a miss costs one fetch slot). If not, it goes to a station and gets
--   checked when it executes. A miss there redirects fetch immediately.
-- Clear/Flush: when that branch's group commits, everything left (stations,
--   MQ, baby queue) is younger and garbage, so it all gets cleared. The
--   branch was the last thing in its group, so the retirement RAT IS the
--   right RAT, and every register the retirement RAT doesn't point at is
--   free (the flight list just gets dumped).
-- Stations: each RS is a wide_fifo (3 generic_FIFOs dealt round robin) so
--   rename can drop up to 3 into it at once. Only its head goes, when its
--   operands are ready and its group is allowed to land. The dep tag
--   (flight list) does the reordering for us: a consumer queues behind its
--   producer, anything independent claims an empty station (RSQ busy/free).
-- Heavies: RS5..RS7 are the exact same stations, they just end in a heavy
--   ALU (mul, clmul) instead. Decode routes on funct7(0) of an R-type, and
--   a heavy op only ever goes to a heavy station (same for ALU ops), so
--   the dep tag trick only follows a producer of the same kind.
-- MQ: lw, sw, lh, lhu, sh, lb, lbu and sb in order, one a cycle (one data
--   port). sh/sb are a read modify write on the same port, same cycle.
-- Reg Read (ARF): debug port goes ARF -> retirement RAT -> PRF.
-- 
--   [COLEMARK2K - My own bench suite] (ZOLTRAAK Z10K RESULTS)
--   bench         n    cycles: median [min, max]    mean ± SEM        sd       95% CI of the mean   CV       IPC mean ± SEM    
--  ------------- ---- ---------------------------- ----------------- -------- -------------------- -------- ------------------ 
--   div           17   28,917 [27,870, 29,721]      28,779 ± 142      584      [28,479, 29,079]     2.03%    1.598 ± 0.002     
--   rem           17   58,505 [57,152, 60,960]      58,799 ± 256      1,056    [58,256, 59,342]     1.80%    1.635 ± 0.001     
--   astar         17   39,387 [21,088, 66,158]      41,827 ± 3,445    14,206   [34,522, 49,131]     33.96%   1.539 ± 0.003     
--   sjeng         17   95,329 [76,528, 126,437]     100,318 ± 3,646   15,032   [92,589, 108,047]    14.98%   1.524 ± 0.002     
--   espresso      17   36,991 [27,897, 44,053]      37,109 ± 1,190    4,907    [34,586, 39,632]     13.22%   1.448 ± 0.002     
--   fnv1a         17   33,265 [32,969, 33,472]      33,234 ± 34       140      [33,161, 33,306]     0.42%    1.546 ± 0.00012   
--   perlin3d      17   77,582 [77,289, 78,074]      77,611 ± 59       245      [77,485, 77,737]     0.32%    1.667 ± 0.002     
--   perlin2d      17   60,134 [59,089, 61,227]      60,158 ± 139      573      [59,864, 60,453]     0.95%    1.826 ± 0.001     
--   libquantum    17   53,794 [50,526, 55,096]      53,534 ± 309      1,273    [52,880, 54,188]     2.38%    1.336 ± 0.005     
--   gzip          17   60,943 [59,543, 65,538]      61,488 ± 426      1,757    [60,584, 62,391]     2.86%    1.696 ± 0.001     
--   qfptrig       17   51,847 [51,687, 51,982]      51,838 ± 19       79       [51,797, 51,878]     0.15%    1.607 ± 0.00044   
--   karatsuba †   17   52,604 [52,489, 52,633]      52,578 ± 10       41       [52,557, 52,600]     0.079%   1.764 ± 0.000089  
--   radon         17   67,811 [65,307, 71,495]      67,970 ± 390      1,607    [67,144, 68,797]     2.36%    1.780 ± 0.001     
--   fft           17   42,829 [42,679, 42,950]      42,818 ± 14       59       [42,788, 42,848]     0.14%    1.747 ± 0.001     
--   crc32 †       17   70,059 [62,287, 81,630]      69,789 ± 1,325    5,462    [66,981, 72,598]     7.83%    1.612 ± 0.002     
--   polyxor32 †   17   26,368 [25,754, 28,486]      26,506 ± 164      678      [26,157, 26,854]     2.56%    1.849 ± 0.002     
--   sieve         17   115,255 [105,721, 118,514]   113,764 ± 977     4,030    [111,692, 115,836]   3.54%    1.308 ± 0.002     
--   hmmer         17   98,407 [97,549, 99,400]      98,478 ± 121      500      [98,220, 98,735]     0.51%    1.342 ± 0.001     
--   matmul        17   28,177 [28,177, 28,177]      28,177 ± 0        0        [28,177, 28,177]     0%       2.127 ± 0.000     
--   tenmul        17   13,472 [13,472, 13,472]      13,472 ± 0        0        [13,472, 13,472]     0%       1.919 ± 0.000     
--   factorial     17   29,690 [25,504, 31,059]      28,907 ± 373      1,536    [28,117, 29,696]     5.31%    1.783 ± 0.001     
--   huffman       17   92,680 [88,192, 103,390]     92,961 ± 941      3,880    [90,966, 94,956]     4.17%    1.615 ± 0.001     
--   libavif       17   62,812 [62,333, 63,396]      62,811 ± 74       305      [62,654, 62,968]     0.49%    1.869 ± 0.002     
--   cfd           17   87,041 [87,019, 87,055]      87,039 ± 3        14       [87,032, 87,046]     0.016%   1.700 ± 0.000046  
--   rgx           17   207,561 [203,132, 211,937]   207,619 ± 583     2,405    [206,383, 208,856]   1.16%    1.671 ± 0.00042   
-- † = this uses carryless multiplies, other cores don't have it.
--
-- [EMBENCH] (ZOLTRAAK Z10k RESULTS)
--   benchmark        cycles   IPC   
--  ---------------- -------- ------ 
--   statemate        1.02     1.56  
--   picojpeg         2.16     1.59  
--   edn              1.63     2.12  
--   qrduino          1.80     1.54  
--   huffbench        1.34     1.62  
--   sglib-combined   1.74     1.33  
--   nettle-aes       2.28     1.94  
--   slre             1.70     1.46  
--   nettle-sha256    1.88     2.06  
--   ud               1.91     2.02  
--   wikisort         1.61     1.72  
--   cubic            17.29    1.44  
--   st               10.81    1.40  
--   nbody            9.67     1.34  
--   minver           6.97     1.64  
--   aha-mont64       2.31     1.94  
--   crc32            2.61     1.53  
--   matmult-int      1.96     1.62  
--   nsichneu         2.10     1.07  
--
-- [COREMARK] (ZOLTRAAK Z10K RESULTS)
-- CoreMark 1.0 : 87.589418 / GCC15.2.1 20251122 -march=rv32i_zmmul -mabi=ilp32 -std=gnu17 -O2 -ffunction-sections -fdata-sections -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector -DITERATIONS=1000 -DPERFORMANCE_RUN=1 -DHAS_FLOAT=1 -DCM_BOARD=16000000 -Wl,--gc-sections / STACK
-- (5.47 CoreMark/MHz)
--
-- [FPGA] (ZOLTRAAK Z10K RESULTS)
--   metric            value                                                        
--  ----------------- ------------------------------------------------------------- 
--   board             Nexys A7-100T (XC7A100T-1CSG324C), Vivado 2026.1             
--   bitstream         fpga/bits/prf_16_cm.bit                                      
--   clock             16 MHz, met with WNS +1.563 ns                               
--   fmax              ~16.4 MHz (1 / (62.5 - 1.563 ns)). 17 MHz fails at -1.529 ns 
--   critical path     60.09 ns, 61 logic levels, 85% of it routing                 
--   core LUTs         39,062 (61.6% of the chip), 5,224 of them LUTRAM             
--   core FFs          9,682 (7.6%)                                                 
--   core DSPs         12 (5%), the heavy ALUs' multipliers                         
--   BRAM              0                                                            
--   whole design      49,953 LUTs (78.8%), harness memories are 10,801             
--   IPC, colemark2k   1.650 (board, 725/725 pass)                                  
--   IPC, Embench      1.61 geomean (19/19 pass)                                    
--   IPC, CoreMark     1.58 (the 10 iteration build)                                
-- critical path: RS2 head -> rename slot 0 -> 1 -> 2 -> PRF LUTRAM read
-- address (fanout 258) -> branch compare in rename (br_zero) -> bpred
-- TAGE table 2 write data.
--
-- Against SonicBOOM, I ran all the same tests on university machines.
-- 
--   [COLEMARK2K - My own bench suite] (SONICBOOM RESULTS)
--   bench         n    cycles: median [min, max]    mean ± SEM        sd       95% CI of the mean   CV       IPC mean ± SEM    
--  ------------- ---- ---------------------------- ----------------- -------- -------------------- -------- ------------------ 
--   div           17   46,031 [43,931, 47,558]      45,662 ± 276      1,139    [45,076, 46,247]     2.49%    1.071 ± 0.002     
--   rem           17   113,693 [108,902, 118,652]   113,588 ± 547     2,254    [112,429, 114,747]   1.98%    0.881 ± 0.001     
--   astar         17   52,586 [27,032, 87,119]      56,236 ± 4,715    19,440   [46,240, 66,231]     34.57%   1.259 ± 0.010     
--   sjeng         17   74,384 [60,441, 99,633]      78,009 ± 2,742    11,308   [72,194, 83,823]     14.50%   2.024 ± 0.008     
--   espresso      17   35,859 [28,248, 41,691]      36,009 ± 992      4,091    [33,905, 38,113]     11.36%   1.561 ± 0.009     
--   fnv1a         17   31,722 [31,539, 31,941]      31,729 ± 32       133      [31,661, 31,798]     0.42%    1.758 ± 0.001     
--   perlin3d      17   109,211 [107,288, 111,730]   109,569 ± 295     1,218    [108,943, 110,195]   1.11%    1.202 ± 0.004     
--   perlin2d      17   100,373 [98,417, 102,200]    100,445 ± 225     927      [99,969, 100,922]    0.92%    1.122 ± 0.003     
--   libquantum    17   66,158 [59,264, 69,617]      65,753 ± 691      2,851    [64,287, 67,219]     4.34%    0.963 ± 0.005     
--   gzip          17   53,957 [52,571, 59,329]      54,517 ± 405      1,672    [53,658, 55,377]     3.07%    2.021 ± 0.006     
--   qfptrig       17   81,605 [80,521, 82,333]      81,521 ± 125      516      [81,256, 81,786]     0.63%    1.022 ± 0.001     
--   karatsuba †   17   760,935 [758,304, 768,390]   762,082 ± 775     3,195    [760,439, 763,725]   0.42%    0.914 ± 0.001     
--   radon         17   54,701 [52,485, 56,807]      54,766 ± 310      1,279    [54,108, 55,424]     2.34%    2.470 ± 0.015     
--   fft           17   38,257 [37,107, 38,769]      38,174 ± 97       401      [37,967, 38,380]     1.05%    2.043 ± 0.005     
--   crc32 †       17   348,305 [337,703, 360,389]   348,128 ± 1,531   6,314    [344,882, 351,375]   1.81%    1.947 ± 0.001     
--   polyxor32 †   17   865,910 [836,249, 951,969]   870,002 ± 6,902   28,457   [855,370, 884,634]   3.27%    0.874 ± 0.002     
--   sieve         17   82,549 [74,800, 86,447]      81,523 ± 897      3,699    [79,621, 83,425]     4.54%    1.828 ± 0.003     
--   hmmer         17   85,280 [76,181, 93,334]      85,825 ± 1,027    4,236    [83,647, 88,003]     4.94%    1.623 ± 0.019     
--   matmul        17   25,326 [25,326, 25,326]      25,326 ± 0        0        [25,326, 25,326]     0%       2.708 ± 0.000     
--   tenmul        17   13,707 [13,707, 13,707]      13,707 ± 0        0        [13,707, 13,707]     0%       1.978 ± 0.000     
--   factorial     17   42,546 [36,734, 45,113]      41,894 ± 535      2,205    [40,760, 43,028]     5.26%    1.356 ± 0.003     
--   huffman       17   138,172 [131,444, 144,197]   138,052 ± 774     3,192    [136,410, 139,693]   2.31%    1.116 ± 0.007     
--   libavif       17   60,688 [59,376, 62,265]      60,718 ± 236      975      [60,217, 61,220]     1.61%    2.059 ± 0.007     
--   cfd           17   85,879 [85,758, 85,989]      85,882 ± 19       80       [85,841, 85,923]     0.093%   2.529 ± 0.001     
--   rgx           17   178,777 [173,935, 184,231]   179,052 ± 553     2,282    [177,878, 180,225]   1.27%    2.142 ± 0.005     
-- †  = no Zbc on BOOM, so these do the carryless multiply as a bit loop.
-- (LargeBoomV3Config in Verilator, built rv64i + Zmmul. cold run, IPC over its own instructions)
--
-- [EMBENCH] (SONICBOOM RESULTS)
--   benchmark        cycles   IPC   
--  ---------------- -------- ------ 
--   statemate        0.81     2.03  
--   picojpeg         1.68     2.09  
--   edn              1.21     2.80  
--   qrduino          2.41     1.25  
--   huffbench        1.75     1.28  
--   sglib-combined   1.97     1.21  
--   nettle-aes       1.78     2.83  
--   slre             1.19     2.13  
--   nettle-sha256    1.38     2.81  
--   ud               1.93     2.25  
--   wikisort         1.75     1.44  
--   cubic            13.28    1.03  
--   st               9.97     0.96  
--   nbody            7.26     1.02  
--   minver           4.87     1.74  
--   aha-mont64       0.92     2.07  
--   crc32            2.59     1.68  
--   matmult-int      1.57     2.03  
--   nsichneu         2.14     1.20  
--
-- [COREMARK] (SONICBOOM RESULTS)
-- same coremark (ITERATIONS=10, rv64i_zmmul -O2) in Verilator: 1,719,502 cycles
-- (5.82 CoreMark/MHz)
-- (6.2 CoreMark/MHz, published at https://github.com/riscv-boom/riscv-boom)
--
-- I'd also like to note that life is not fair. If I wanted fair, I'd compare to 
-- VexRisc, which I already have beat by a longshot (Almost double in some cases, slower on crc tho). 
-- SonicBoom is the only thing in front of me, IPC wise right now. Hence the odd benches.
--
-- This core is basically if the SAP-1 (i4004) got iterated all the way up to SAP-6 (I wanna say)
-- Which contained a whole out of order core. I loved the SAP-1 as a kid.
--
-- It's ordinary reordering logic.
--

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ooo_pkg.all;

entity cpu32 is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    -- (PROFESSOR) instruction bus: combinational fetch
    i_addr  : out std_logic_vector(31 downto 0);
    i_data  : in  std_logic_vector(31 downto 0);
    -- 3 wide fetch: the words at i_addr+4 and i_addr+8. These have
    -- defaults so the grading bench (only i_data) still hooks up. With
    -- i_wide left at '0' the core just ignores them.
    i_data1 : in  std_logic_vector(31 downto 0) := (others => '0');
    i_data2 : in  std_logic_vector(31 downto 0) := (others => '0');
    i_wide  : in  std_logic := '0';
    -- (PROFESSOR) data bus: combinational read, write commits on rising edge
    d_addr  : out std_logic_vector(31 downto 0);
    d_rdata : in  std_logic_vector(31 downto 0);
    d_wdata : out std_logic_vector(31 downto 0);
    d_we    : out std_logic;
    -- (PROFESSOR) debug read port into the register file (for the test bench)
    dbg_reg : in  std_logic_vector(4 downto 0);
    dbg_out : out std_logic_vector(31 downto 0));
end entity cpu32;

-- TODO
-- I definitely need to get the synthesis together. Vivado throws a temper-tantrum whenever I try to make it faster, and it just seems to be getting worse and worse
-- so I'll have to optimize it. i was losing my mind the other night cause of it.
-- Additionally, I'll have to hook up a proper memory. I'll read some papers and textbooks for the best way to do that, and I'll try to reduce latency.
-- That'll change the numbers so I'll have to rerun a lotta stuff. HUGE FROWN :(
-- I'm gonna implement my experimental ideas and see if it works or not
-- If it doesn't, I'll just revert back. Some stuff might work, others might not
-- I want to preserve the simplistic nature of this OoO core while also squeezing a crapton of throughput from it. (I'm a huge fan of throughput)
-- If I have time this weekend I'll write alu32 so it's generic as well. 

-- If I'm rerunning like everything, I'll change the names of some of the benches in colemark2k so they aren't like spec cause I know
-- someone's gonna get on my case if I don't do it. Again, the bench is how it does with use cases most similar to what I'd use the core for
-- it's not a bajillion dollar liscenced bencher, it's my own little thing and I don't expect others to use it.

-- Basically, my plan for the weekend (if time allows) is to make the core more functional, potentially get vivado to stop smoking crack, 
-- and to hopefully get it pretty quick on an FPGA. might require some additional pipelining and some cleverness.

architecture rtl of cpu32 is
  -- (PROFESSOR) RV32I opcodes
  constant OPC_OP     : std_logic_vector(6 downto 0) := "0110011";
  constant OPC_OPIMM  : std_logic_vector(6 downto 0) := "0010011";
  constant OPC_LOAD   : std_logic_vector(6 downto 0) := "0000011";
  constant OPC_STORE  : std_logic_vector(6 downto 0) := "0100011";
  constant OPC_BRANCH : std_logic_vector(6 downto 0) := "1100011";
  constant OPC_JAL    : std_logic_vector(6 downto 0) := "1101111";
  constant OPC_JALR   : std_logic_vector(6 downto 0) := "1100111";
  constant OPC_LUI    : std_logic_vector(6 downto 0) := "0110111";
  constant OPC_AUIPC  : std_logic_vector(6 downto 0) := "0010111";

  constant ZERO32 : std_logic_vector(31 downto 0) := (others => '0');

  -- queue sizes (wide_fifo depth is per bank, so total = W * depth)
  constant RS_DEPTH  : positive := 2; -- 6 per station
  constant MQ_DEPTH  : positive := 4; -- 12
  constant GRP_DEPTH : positive := 4; -- groups in flight (CS + 3 waiting)

  type dec_arr   is array (0 to W-1) of dec_t;
  type slot_list is array (0 to W-1) of natural range 0 to W-1;
  type cslot_list is array (0 to W-1) of natural range 0 to CSW-1;
  -- one per station, ALUs and heavies both (still called _alu, whatever)
  type slot_tab  is array (0 to NRS-1) of slot_list;
  type cnt_alu   is array (0 to NRS-1) of natural range 0 to W;
  type flags_alu is array (0 to NRS-1) of std_logic_vector(0 to W-1);
  type rs_wide   is array (0 to NRS-1) of std_logic_vector(W*RS_W-1 downto 0);
  type gid_arr   is array (natural range <>) of gid_t;
  type slot_arr  is array (natural range <>) of slot_t;
  subtype ghr_t  is std_logic_vector(GHW-1 downto 0);

  -- I may additionally do a trace cache
  -- https://www.eecs.harvard.edu/cs146-246/micro.trace-cache.pdf
  -- As well as icache, dcache.
  -- I will create a vector R+RAT, VRAT, VRRAT
  -- with laned Light ALUs, heavy laned ALUs
  -- and a vector physical register.
  -- RVV extensions were initially my target, but the ISA
  -- isn't really that intuitive, so I can just make my own.
  -- Same as I did for the whole OoO design.

  -- Everything rename decides in one cycle.
  type rn_t is record
    fire            : std_logic_vector(0 to W-1); -- this slot goes this cycle
    late            : std_logic_vector(0 to W-1); -- this slot is a branch headed for a station
    t1, t2          : tag_arr(0 to W-1);          -- renamed sources
    told, tnew      : tag_arr(0 to W-1);          -- RT and the fresh tag for rd
    alloc           : std_logic_vector(0 to NPR-1); -- tags handed out this cycle
    sel             : stn_arr(0 to W-1);          -- which station (dep tag)
    cslot           : cslot_list;                 -- CS slot each one lands in
    rs_cnt          : cnt_alu;                    -- pushes into each station
    rs_slot         : slot_tab;                   -- j-th push into station k is slot rs_slot(k)(j)
    mq_cnt, cs_cnt  : natural range 0 to W;
    mq_slot, cs_slot : slot_list;
    ctl             : integer range -1 to W-1;    -- branch/jalr that resolves in rename this cycle
    -- nonchain        : std_logic; -- is this instruction NOT part of a chain?
  end record;

  -- Is physical register t landing on the CDB right now? (and with what value)
  function cdb_hit(t : tag_t; v : std_logic_vector; tg : tag_arr) return std_logic is
  begin
    for k in v'range loop
      if v(k) = '1' and tg(k) = t then return '1'; end if;
    end loop;
    return '0';
  end function;

  function cdb_val(t : tag_t; v : std_logic_vector; tg : tag_arr; d : word_arr) return word_t is
  begin
    for k in v'range loop
      if v(k) = '1' and tg(k) = t then return d(k); end if;
    end loop;
    return ZERO32;
  end function;

  -- A plain ret: jalr x0, 0(ra) (or t0, the other link register). These
  -- are the only jalrs the ras guesses, so they're the only ones that
  -- can go to a station without their target. imm = 0 is what frees
  -- up the station entry's imm to carry the guess.
  function is_ret(d : dec_t) return boolean is
  begin
    return USE_RAS and d.is_jalr = '1' and d.rd = "00000" and
           (d.rs1 = "00001" or d.rs1 = "00101") and d.imm_i = ZERO32;
  end function;

  -- Which CDB lane is landing slot j of group g right now (-1 = none).
  -- Used to be a hand written when chain, but 8 lanes is too many for that.
  function lane_for(j : natural; g : gid_t; v : std_logic_vector;
                    sl : slot_arr; gd : gid_arr) return integer is
  begin
    for k in v'range loop
      if v(k) = '1' and toi(sl(k)) = j and gd(k) = g then return k; end if;
    end loop;
    return -1;
  end function;

  -- R+RAT. Walks the slots oldest first, and the first one that can't go
  -- stops everything behind it (rename has to stay in order).
  --   hold:       a flush is pending, nothing renames until it's done
  --   train_busy: a station branch is using the predictor's training port
  --               this cycle, so a branch that's ready here waits one cycle
  --   og_n:       slots the open group already has (new ones go after it)
  --   og_br:      it's holding a station branch, so nothing else goes in

  -- Note: When I start chainratting, I'll need to add a few extra bits to the R+RAT
  -- What I mean by this is that Sometimes certain chains depend on each other.
  -- I may introduct chaintwining, which is reordering chains in addition to just
  -- raw registers.
  -- Another thing, a flag bit in the meantime would allow for the R+RAT to know
  -- which instructions are standalones, instead of chains. If there's only standalones
  -- in the baby queue, we can commit early, and get on with other instructions quicker.
  -- Another potential optimization would be chaincaching, though I've really gotta think
  -- on that one.
  -- Other ideas include:
  -- CAT (Chain Allocation Table) to allocate blocks of registers at once instead of
  -- one at a time. Would go hand-in-hand with the ChainCache:tm:, likely.
  -- Chaintagging is essentially what I'm doing, assigning deptags to entire chains.
  -- like so
  -- say we encounter a chain, c1, which consists of
  -- a p1, p2, p4
  -- b p5, p1, p3
  -- c p6, p5, p7
  -- [other instructions]
  -- then we have another chain later on, c2,
  -- e p8, p1, p5
  -- f p9, p6, p6
  -- so deptags go as such:
  -- RS     | RS#
  -- c1, c2 | 1
  -- And asuming we've got a good mixture (i = standalone instruction)
  -- RS     | RS#
  -- c1.1, c1.2 | 1
  -- c2.1, i1 | 2 
  -- i2, c3 | 3
  ---- BUT WAIT!!!!!!! chains take longer. Single instructions don't.
  -- They don't have to go in order. 
  -- it should moreso look like
  -- c1.1, c1.2 executed on ALU1
  -- c2.1, c3 executed on ALU2
  -- i1 on ALU3
  -- i2 on ALU4
  -- oh, idea, chainstation. I'll think about it.
  -- cs could also just commit all standalones in the CS, but force Chains to take the longer path.
  -- hmm.. also need to account for chains which include halu instructions in them. Riht now
  -- they're a big blocker in my IPC. I think what I'll do is extend the CDB to yell at the RS
  -- basically saying "I FINISHED MULTIPLYING HERES THE REGISTER/VALUE" and the ones that need that dep
  -- take it. Unsure how effective that would be but it may work.
  -- If I implemented a seperate Chainstation:tm: then the CDB can let other instructions through the standard
  -- reservation station system without having to wait for the whole chain to finish.
  -- There would then be a mux going into each ALU so the Chainstation or reservation station can be selected.
  -- it's a preliminary idea.
  -- I may get to it this weekend or something. Just wanted to compose my thoughts before I forget.
  function rename(hold, train_busy : std_logic;
                  lv : std_logic_vector(0 to W-1); d : dec_arr; rat : tag_arr;
                  rdy : std_logic_vector; prod : stn_arr; cv : std_logic_vector; ct : tag_arr;
                  used : std_logic_vector;
                  rs_has, rs_room : flags_alu;
                  mq_room : std_logic_vector(0 to W-1); og_n : natural; og_br : std_logic) return rn_t is
    variable r : rn_t;
    variable nmq, ncs : natural range 0 to W;
    variable push : cnt_alu;
    variable stop, ok, rdy1, rdy2, late, go_alu, go_hv, go_cs, found : boolean;
    variable g1, g2 : integer range -1 to W-1;
    variable st, cand, lo, hi : integer;
    variable tag : tag_t;
  begin
    r.fire := (others => '0');
    r.late := (others => '0');
    r.t1 := (others => (others => '0'));
    r.t2 := (others => (others => '0'));
    r.told := (others => (others => '0'));
    r.tnew := (others => (others => '0'));
    r.alloc := (others => '0');
    r.sel := (others => (others => '0'));
    r.cslot := (others => 0);
    r.rs_cnt := (others => 0);
    r.rs_slot := (others => (others => 0));
    r.mq_cnt := 0;
    r.cs_cnt := 0;
    r.mq_slot := (others => 0);
    r.cs_slot := (others => 0);
    r.ctl := -1;
    if hold = '1' then
      return r;
    end if;
    nmq := 0;
    ncs := 0;
    push := (others => 0);
    stop := false;

    for s in 0 to W-1 loop
      if lv(s) = '1' and not stop then
        -- Rename the sources. An earlier slot in this group that writes
        -- the same register beats the RAT (youngest one wins).
        r.t1(s) := rat(toi(d(s).rs1));
        r.t2(s) := rat(toi(d(s).rs2));
        r.told(s) := rat(toi(d(s).rd));
        g1 := -1;
        g2 := -1;
        for j in 0 to s-1 loop
          if lv(j) = '1' and d(j).has_dest = '1' then
            if d(j).rd = d(s).rs1 then r.t1(s) := r.tnew(j); g1 := j; end if;
            if d(j).rd = d(s).rs2 then r.t2(s) := r.tnew(j); g2 := j; end if;
            if d(j).rd = d(s).rd  then r.told(s) := r.tnew(j); end if;
          end if;
        end loop;
        ok := true;

        -- Operand ready right now (landed, committed, or on the CDB)?
        -- One from this same group can't be, it hasn't even issued yet.
        rdy1 := g1 < 0 and (rdy(toi(r.t1(s))) = '1' or cdb_hit(r.t1(s), cv, ct) = '1');
        rdy2 := g2 < 0 and (rdy(toi(r.t2(s))) = '1' or cdb_hit(r.t2(s), cv, ct) = '1');

        -- jalr waits for its operand (no BTB to guess a target with).
        -- A ready branch resolves here (waiting a cycle if a station branch
        -- has the training port), otherwise it goes to a station.
        -- A ret that isn't ready doesn't wait anymore: the ras already sent
        -- fetch somewhere, so it goes to a station like a late branch and
        -- gets checked there.
        late := false;
        if d(s).is_jalr = '1' and not rdy1 then
          if is_ret(d(s)) then late := true; else ok := false; end if;
        end if;
        if d(s).is_br = '1' then
          if not (rdy1 and rdy2) then
            late := true;
          elsif train_busy = '1' then
            ok := false;
          end if;
        end if;
        go_alu := d(s).to_alu = '1' or late;
        go_hv  := d(s).to_hv = '1';
        go_cs  := d(s).to_cs = '1' or late;

        -- A physical register for rd: lowest one that isn't in use and
        -- wasn't already handed out this cycle.
        tag := (others => '0');
        if d(s).has_dest = '1' then
          found := false;
          for i in 1 to NPR-1 loop
            if not found and used(i) = '0' and r.alloc(i) = '0' then
              tag := std_logic_vector(to_unsigned(i, TAGW));
              found := true;
            end if;
          end loop;
          if not found then ok := false; end if;
        end if;

        if go_cs and (og_br = '1' or og_n + ncs >= CSW) then ok := false; end if;
        if d(s).to_mq = '1' and mq_room(nmq) = '0' then ok := false; end if;

        -- Pick a station. ALU ops only get ALU stations (lo..hi), heavy ops
        -- only get heavy ones, so a producer of the other kind doesn't count
        -- (and neither does the MQ, it's outside both).
        st := -1;
        if go_alu or go_hv then
          if go_hv then lo := NALU; hi := NRS-1; else lo := 0; hi := NALU-1; end if;
          -- 1. get behind rs1's producer
          if d(s).uses1 = '1' then
            cand := -1;
            if g1 >= 0 then
              cand := toi(r.sel(g1));
            elsif rdy(toi(r.t1(s))) = '0' then
              cand := toi(prod(toi(r.t1(s))));
            end if;
            if cand >= lo and cand <= hi then
              if rs_room(cand)(push(cand)) = '1' then st := cand; end if;
            end if;
          end if;
          -- 2. or rs2's producer
          if st < 0 and d(s).uses2 = '1' then
            cand := -1;
            if g2 >= 0 then
              cand := toi(r.sel(g2));
            elsif rdy(toi(r.t2(s))) = '0' then
              cand := toi(prod(toi(r.t2(s))));
            end if;
            if cand >= lo and cand <= hi then
              if rs_room(cand)(push(cand)) = '1' then st := cand; end if;
            end if;
          end if;
          -- 3. claim a free one (RSQ: free = empty, and nobody earlier in
          -- this group grabbed it). Static bounds so Vivado's happy.
          if st < 0 then
            for k in 0 to NRS-1 loop
              if st < 0 and k >= lo and k <= hi and rs_has(k)(0) = '0' and push(k) = 0 then st := k; end if;
            end loop;
          end if;
          -- /* 4. (not in the drawing) no free ones, join whoever is least
          --    loaded and has room
          -- if st < 0 then
          --   bocc := 1000;
          --   for k in 0 to NALU-1 loop
          --     if rs_room(k)(push(k)) = '1' then
          --       occ := push(k);
          --       for j in 0 to W-1 loop
          --         if rs_has(k)(j) = '1' then occ := occ + 1; end if;
          --       end loop;
          --       if occ < bocc then
          --         bocc := occ;
          --         st := k;
          --       end if;
          --     end if;
          --   end loop;
          -- end if;
          -- */
          if st < 0 then ok := false; end if;
        end if;

        if ok then
          r.fire(s) := '1';
          if d(s).has_dest = '1' then
            r.tnew(s) := tag;
            r.alloc(toi(tag)) := '1';
          end if;
          if late then r.late(s) := '1'; end if;
          if go_alu or go_hv then
            r.sel(s) := std_logic_vector(to_unsigned(st, 3));
            r.rs_slot(st)(push(st)) := s;
            push(st) := push(st) + 1;
          elsif d(s).to_mq = '1' then
            r.sel(s) := std_logic_vector(to_unsigned(MQ_ID, 3));
            r.mq_slot(nmq) := s;
            nmq := nmq + 1;
          end if;
          if go_cs then
            r.cslot(s) := og_n + ncs;
            r.cs_slot(ncs) := s;
            ncs := ncs + 1;
          end if;
          if (d(s).is_br = '1' or d(s).is_jalr = '1') and not late then r.ctl := s; end if;
        else
          stop := true;
        end if;
      end if;
    end loop;
    r.rs_cnt := push;
    r.mq_cnt := nmq;
    r.cs_cnt := ncs;
    return r;
  end function;

  -- Value of physical register t: out of the CS if it landed there and
  -- hasn't committed yet, otherwise out of the PRF.
  -- pv is what the PRF has at t, already read out by that read port
  -- (rp_q). opnd doesn't have to know if the PRF is flops or LUTRAM.
  function opnd(t : tag_t; g : grp_t; landed : std_logic_vector;
                vals : word_arr; pv : word_t) return word_t is
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.dest(j) = '1' and landed(j) = '1' and g.new_t(j) = t then
        return vals(j);
      end if;
    end loop;
    return pv;
  end function;

  -- The open group plus whatever rename put in it this cycle. Rename
  -- already made sure it fits.
  function append(og : grp_t; r : rn_t; d : dec_arr; id : gid_t) return grp_t is
    variable g : grp_t := og;
    variable k : natural range 0 to CSW-1;
    variable s : natural range 0 to W-1;
  begin
    g.gid := id;
    for j in 0 to W-1 loop
      if j < r.cs_cnt and og.n + j < CSW then
        k := og.n + j;
        s := r.cs_slot(j);
        g.dest(k)  := d(s).has_dest;
        g.store(k) := d(s).is_store;
        g.br(k)    := r.late(s);
        g.arch(5*k+4 downto 5*k) := d(s).rd;
        g.new_t(k) := r.tnew(s);
        g.old_t(k) := r.told(s);
      end if;
    end loop;
    g.n := minimum(og.n + r.cs_cnt, CSW);
    return g;
  end function;

  function with_gid(og : grp_t; id : gid_t) return grp_t is
    variable g : grp_t := og;
  begin
    g.gid := id;
    return g;
  end function;

  -- Does the group have a station branch in it (always its last slot)?
  function any_br(g : grp_t) return std_logic is
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.br(j) = '1' then return '1'; end if;
    end loop;
    return '0';
  end function;

  -- Every slot in? (inn = landed already, or landing right now)
  function all_in(g : grp_t; inn : std_logic_vector) return std_logic is
    variable x : std_logic_vector(0 to CSW-1) := inn; -- normalize the range
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and x(j) = '0' then return '0'; end if;
    end loop;
    return '1';
  end function;

  -- Is the group's station branch still out (hasn't landed)?
  function br_out(g : grp_t; landed : std_logic_vector) return std_logic is
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.br(j) = '1' and landed(j) = '0' then return '1'; end if;
    end loop;
    return '0';
  end function;

  -- Last slot in the group that writes arch register a (-1 = none).
  function last_writer(g : grp_t; a : std_logic_vector(4 downto 0)) return integer is
    variable w : integer range -1 to CSW-1 := -1;
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.dest(j) = '1' and g.arch(5*j+4 downto 5*j) = a then w := j; end if;
    end loop;
    return w;
  end function;

  -- Slot whose PRF (new tag) is t (-1 = none).
  function slot_of(g : grp_t; t : tag_t) return integer is
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.dest(j) = '1' and g.new_t(j) = t then return j; end if;
    end loop;
    return -1;
  end function;

  -- Is t one of the group's RTs (old tags it frees)?
  function frees(g : grp_t; t : tag_t) return std_logic is
  begin
    for j in 0 to CSW-1 loop
      if j < g.n and g.dest(j) = '1' and g.old_t(j) = t then return '1'; end if;
    end loop;
    return '0';
  end function;

  -- (PROFESSOR) program counter (provided)
  signal pc, pc_next : std_logic_vector(31 downto 0);

  -- Fetch side predecode, one per slot. Just enough to know where to go next.
  signal fw, f_imm_b, f_imm_j : word_arr(0 to W-1);
  signal f_br, f_jal, f_jalr, f_cf, bv : std_logic_vector(0 to W-1);
  signal last : natural range 0 to W-1; -- last valid slot of the bundle
  signal p_pc, if_target : word_t;
  signal bp_taken, if_taken, all_go, bp_shift : std_logic;
  signal bp_ghr : ghr_t;
  -- return address stack: calls push, rets pop
  signal f_call, f_ret : std_logic_vector(0 to W-1);
  signal ras_top : word_t;
  signal ras_valid, ras_go, ras_hit : std_logic;

  -- IF/RN registers (the bundle waiting in rename)
  signal lv, lpred : std_logic_vector(0 to W-1);
  signal linst, lpc : word_arr(0 to W-1);
  signal lghr : ghr_t; -- history snapshot from before this bundle's branch
  signal dec : dec_arr;

  signal rn : rn_t;
  signal hold : std_logic;

  -- RAT (speculative, written at rename) and the retirement RAT (written at commit)
  signal rat_q, rrat_q, rat, rrat, rrat_d : tag_arr(0 to 31);

  -- Flight list / free list, one row per physical register:
  --   used = handed out (in flight or committed), rdy = its value has
  --   landed, prod = the dep tag (which station makes it)
  signal used, rdy : std_logic_vector(0 to NPR-1);
  signal prod : stn_arr(0 to NPR-1);
  signal prf  : word_arr(0 to NPR-1);

  -- PRF read ports. every place that reads the PRF gets its own port:
  -- rename's two branch operands, two per station, the MQ's base and
  -- store data, and the debug port. rp_a = which register, rp_q = what's
  -- in it. that way the PRF can be flops or LUTRAM (PRF_LUTRAM) and
  -- nobody reading it can tell.
  constant RP_V1  : natural  := 0;
  constant RP_V2  : natural  := 1;
  constant RP_ST  : natural  := 2;            -- station k: RP_ST + 2k (a), RP_ST + 2k + 1 (b)
  constant RP_MQB : natural  := RP_ST + 2*NRS;
  constant RP_MQD : natural  := RP_MQB + 1;
  constant RP_DBG : natural  := RP_MQD + 1;
  constant NRP    : positive := RP_DBG + 1;   -- 19 of em
  signal rp_a : tag_arr(0 to NRP-1);
  signal rp_q : word_arr(0 to NRP-1);

  -- the LUTRAM version's stuff. lvt = "live value table", which bank has
  -- the newest value of each register. stored xor all ones so the all
  -- zero reset reads as "never written", and that reads 0, exactly like
  -- the flops come out of reset.
  subtype lvt_t is std_logic_vector(NW-1 downto 0);
  type lvt_arr is array (natural range <>) of lvt_t;
  constant LVT_NONE : lvt_t := (others => '1');
  signal lvt : lvt_arr(0 to NPR-1);
  type bank_q_arr is array (0 to CSW-1) of std_logic_vector(NRP*32-1 downto 0);
  signal bank_q : bank_q_arr;
  signal rp_flat : std_logic_vector(NRP*TAGW-1 downto 0);

  -- fpga/mpram.vhdl. a component for the same reason as bpred's dpram:
  -- with PRF_LUTRAM = false nothing ever goes looking for it.
  component mpram is
    generic (AW : positive; DW : positive; NR : positive);
    port (clk : in  std_logic;
          we  : in  std_logic;
          wa  : in  std_logic_vector(AW-1 downto 0);
          d   : in  std_logic_vector(DW-1 downto 0);
          ra  : in  std_logic_vector(NR*AW-1 downto 0);
          q   : out std_logic_vector(NR*DW-1 downto 0));
  end component;

  -- CDB: one lane per station + the MQ. dest = it writes a register
  -- (branches and stores land too, they just don't have one).
  signal ln_v, ln_dest, ln_vd : std_logic_vector(0 to NCDB-1);
  signal ln_t : tag_arr(0 to NCDB-1);
  signal ln_gid : gid_arr(0 to NCDB-1);
  signal ln_slot : slot_arr(0 to NCDB-1);
  signal ln_d : word_arr(0 to NCDB-1);

  -- Branch/jalr resolution in rename (only the one ctl slot a cycle)
  signal c : natural range 0 to W-1;
  signal c_fires : std_logic;
  signal c_dec : dec_t;
  signal c_pc : word_t;
  signal v1, v2, br_result, jalr_target, fix_pc : word_t;
  signal br_zero, br_taken, redirect : std_logic;

  -- Branch resolution in a station (at most one a cycle: only one group
  -- can be executing a branch, and a group has at most one)
  signal st_br, st_taken, st_misp, ex_redirect : std_logic_vector(0 to NALU-1);
  signal st_ret : std_logic_vector(0 to NALU-1); -- it's a ret, not a branch (don't train on it)
  signal x_trn  : std_logic;                     -- a station BRANCH wants the training port
  signal st_tgt, st_pc : word_arr(0 to NALU-1);
  type ghr_arr is array (0 to NALU-1) of ghr_t;
  signal st_ghr : ghr_arr;
  signal st_gid : gid_arr(0 to NALU-1);
  signal x_cur : std_logic; -- the bad branch belongs to the CS group (not the next one)
  signal xb : natural range 0 to NALU-1; -- which station has it
  signal x_br, x_redirect : std_logic;

  -- predictor port muxing (stations and rename both talk to it)
  signal u_valid, u_taken, r_valid : std_logic;
  signal u_pc : word_t;
  signal u_ghr, r_ghr : ghr_t;

  -- Stations
  signal rs_wdata, rs_rdata : rs_wide;
  signal rs_has, rs_room : flags_alu;

  -- Memory queue
  signal mq_wdata, mq_rdata : std_logic_vector(W*MQ_W-1 downto 0);
  signal mq_has, mq_room : std_logic_vector(0 to W-1);
  signal mq_go : std_logic;
  signal mq_pops : natural range 0 to W;
  signal mq_head : mq_entry_t;
  signal mq_base, mq_sdata, mq_addr : word_t;
  -- halfword + byte stuff. the real imm, the funct3 that rode along in it,
  -- the half/byte the address points at, and what actually goes out /
  -- comes back.
  signal mq_imm, mq_sub, mq_ld, mq_rep, mq_st : word_t;
  signal mq_f3 : std_logic_vector(2 downto 0);
  signal mq_h16 : std_logic_vector(15 downto 0);
  signal mq_b8 : std_logic_vector(7 downto 0);
  signal mq_ish, mq_isb : std_logic;
  signal mq_be : std_logic_vector(3 downto 0); -- which bytes of the word are new

  -- Baby queue (groups) + the CS (its head)
  signal gid_ctr, nxt_gid : gid_t;
  signal grp_wdata, grp_rdata : std_logic_vector(GRP_W-1 downto 0);
  signal grp_wen, grp_empty, grp_full : std_logic;
  -- the open group: og = what it had going into this cycle, ogm = plus
  -- whatever rename adds this cycle
  signal og_q, og_d : std_logic_vector(GRP_W-1 downto 0);
  signal og, ogm : grp_t;
  signal og_close : std_logic;
  signal cs, cs_head : grp_t;
  signal cs_ok, all_landed, commit, open_nxt, flush_now, pf : std_logic;
  signal land_gid : gid_t; -- whose results land in the slots this cycle
  -- the CS group's own results landing right now (it can commit the same
  -- cycle its last one lands; those go straight to the PRF)
  signal land_cur, cur_br_pending : std_logic;
  signal land_now : std_logic_vector(0 to CSW-1);
  signal cur_val : word_arr(0 to CSW-1);
  signal landed : std_logic_vector(0 to CSW-1);
  signal vals : word_arr(0 to CSW-1);
  -- 00 empty, 01 waiting on results, 10 committing, 11 committing + flushing.
  -- For the waveform.
  signal cs_status : std_logic_vector(1 downto 0);

  constant NONE_W : std_logic_vector(0 to W-1) := (others => '0');
begin
  ------------------------------------------------ fetch
  -- (PROFESSOR) The PC is a generic_register (zreg here): never write a bare clocked signal
  -- (PROFESSOR) assignment in this file.
  pc_reg : entity work.zreg
    generic map (WIDTH => 32)
    port map (clk => clk, rst => rst, en => all_go or x_redirect, d => pc_next, q => pc);

  i_addr <= pc;
  fw(0)  <= i_data;
  fw(1)  <= i_data1;
  fw(2)  <= i_data2;

  -- Predecode. Exact opcode compares here since i_data can be anything.
  pre_g : for s in 0 to W-1 generate
    f_br(s)    <= '1' when fw(s)(6 downto 0) = OPC_BRANCH else '0';
    f_jal(s)   <= '1' when fw(s)(6 downto 0) = OPC_JAL else '0';
    f_jalr(s)  <= '1' when fw(s)(6 downto 0) = OPC_JALR else '0';
    f_cf(s)    <= f_br(s) or f_jal(s) or f_jalr(s);
    -- call = jal/jalr that links into ra or t0. ret = jalr x0, 0(ra or t0).
    -- (same rule as is_ret in rename, they have to agree)
    f_call(s)  <= (f_jal(s) or f_jalr(s)) when fw(s)(11 downto 7) = "00001" or fw(s)(11 downto 7) = "00101" else '0';
    f_ret(s)   <= f_jalr(s) when fw(s)(11 downto 7) = "00000" and fw(s)(31 downto 20) = x"000" and
                                 (fw(s)(19 downto 15) = "00001" or fw(s)(19 downto 15) = "00101") else '0';
    f_imm_b(s) <= std_logic_vector(resize(signed(std_logic_vector'(fw(s)(31) & fw(s)(7) & fw(s)(30 downto 25) & fw(s)(11 downto 8) & '0')), 32));
    f_imm_j(s) <= std_logic_vector(resize(signed(std_logic_vector'(fw(s)(31) & fw(s)(19 downto 12) & fw(s)(20) & fw(s)(30 downto 21) & '0')), 32));
  end generate;

  -- The bundle stops after the first branch/jal/jalr.
  bv(0) <= '1';
  bv(1) <= i_wide and not f_cf(0);
  bv(2) <= i_wide and not f_cf(0) and not f_cf(1);
  last  <= 2 when bv(2) = '1' else 1 when bv(1) = '1' else 0;

  -- Only the last slot can be a branch, so that's the pc to predict.
  -- The guess goes into the history as soon as the bundle leaves fetch.
  p_pc     <= std_logic_vector(unsigned(pc) + to_unsigned(4 * last, 32));
  bp_shift <= all_go and f_br(last) and not redirect and not x_redirect;
  bp : entity work.bpred
    generic map (LUTRAM => BP_LUTRAM)
    port map (clk => clk, rst => rst,
              p_pc => p_pc, p_taken => bp_taken, p_ghr => bp_ghr, p_shift => bp_shift,
              r_valid => r_valid, r_ghr => r_ghr,
              u_valid => u_valid, u_pc => u_pc, u_ghr => u_ghr, u_taken => u_taken);

  -- the ras. it only moves when the bundle really leaves fetch, same as
  -- the branch history (a redirect this cycle means this bundle's junk).
  ras_go <= all_go and not redirect and not x_redirect;
  ras_g : if USE_RAS generate
    ras_u : entity work.ras
      generic map (DB => RAS_DB)
      port map (clk => clk, rst => rst,
                push => ras_go and f_call(last),
                push_addr => std_logic_vector(unsigned(p_pc) + 4),
                pop => ras_go and f_ret(last),
                top => ras_top, valid => ras_valid);
  else generate
    ras_top   <= ZERO32;
    ras_valid <= '0';
  end generate ras_g;
  ras_hit <= f_ret(last) and ras_valid;

  -- jal always goes, branches go when predicted, rets go wherever the ras
  -- says. any other jalr falls through and gets fixed in rename.
  if_taken  <= f_jal(last) or (f_br(last) and bp_taken) or ras_hit;
  if_target <= ras_top when ras_hit = '1' else
               std_logic_vector(unsigned(p_pc) + unsigned(f_imm_j(last))) when f_jal(last) = '1' else
               std_logic_vector(unsigned(p_pc) + unsigned(f_imm_b(last)));
  pc_next   <= st_tgt(xb) when x_redirect = '1' else
               fix_pc when redirect = '1' else
               if_target when if_taken = '1' else
               std_logic_vector(unsigned(p_pc) + 4);

  -- IF/RN. A new bundle only comes in once every slot of the old one is
  -- gone. Until then, slots that went just get their valid bit cleared.
  all_go <= '1' when (lv and not rn.fire) = NONE_W else '0';
  latch_g : for s in 0 to W-1 generate
    signal v_d, p_d : std_logic;
  begin
    v_d <= bv(s) when all_go = '1' else (lv(s) and not rn.fire(s));
    p_d <= (if_taken and to_std(last = s)) when all_go = '1' else lpred(s);
    inst_r : entity work.zreg
      generic map (WIDTH => 32)
      port map (clk => clk, rst => rst or redirect or x_redirect, en => all_go, d => fw(s), q => linst(s));
    pc_r : entity work.zreg
      generic map (WIDTH => 32)
      port map (clk => clk, rst => rst or redirect or x_redirect, en => all_go,
                d => std_logic_vector(unsigned(pc) + to_unsigned(4 * s, 32)), q => lpc(s));
    flags_r : entity work.zreg
      generic map (WIDTH => 2)
      port map (clk => clk, rst => rst or redirect or x_redirect, en => '1',
                d(1) => v_d, d(0) => p_d,
                q(1) => lv(s), q(0) => lpred(s));
    dec(s) <= decode(linst(s), lv(s));
  end generate;
  lghr_r : entity work.zreg
    generic map (WIDTH => GHW)
    port map (clk => clk, rst => rst, en => all_go, d => bp_ghr, q => lghr);

  ------------------------------------------------ R+RAT
  -- Nothing renames while a station branch is flushing (now, or waiting for
  -- its group to commit).
  hold <= pf or x_redirect;
  rn <= rename(hold, x_trn, lv, dec, rat, rdy, prod, ln_vd, ln_t, used,
               rs_has, rs_room, mq_room, og.n, any_br(og));

  -- RAT stored xor'd with the register number so reset (all zeros) comes
  -- out as the identity map, x1 -> P1 ... x31 -> P31. x0 is always P0,
  -- which nobody ever writes, so it reads zero forever.
  rat(0)    <= (others => '0');
  rrat(0)   <= (others => '0');
  rrat_d(0) <= (others => '0');
  rat_g : for i in 1 to 31 generate
    constant ME : tag_t := std_logic_vector(to_unsigned(i, TAGW));
    signal rw : integer range -1 to W-1;   -- last rename slot writing x_i
    signal cw : integer range -1 to CSW-1; -- last CS slot writing x_i
    signal rat_d : tag_t;
  begin
    -- several slots can write the same register in one group, last one wins
    rw <= 2 when rn.fire(2) = '1' and dec(2).has_dest = '1' and dec(2).rd = ME(4 downto 0) else
          1 when rn.fire(1) = '1' and dec(1).has_dest = '1' and dec(1).rd = ME(4 downto 0) else
          0 when rn.fire(0) = '1' and dec(0).has_dest = '1' and dec(0).rd = ME(4 downto 0) else -1;
    cw <= last_writer(cs, ME(4 downto 0)) when commit = '1' else -1;
    rrat_d(i) <= cs.new_t(maximum(cw, 0)) when cw >= 0 else rrat(i);
    -- On a flush the RAT just becomes the retirement RAT: the bad branch
    -- was the last thing in the group that's committing right now.
    rat_d <= rrat_d(i) when flush_now = '1' else rn.tnew(maximum(rw, 0));

    rat_r : entity work.zreg
      generic map (WIDTH => TAGW)
      port map (clk => clk, rst => rst, en => flush_now or to_std(rw >= 0),
                d => rat_d xor ME, q => rat_q(i));
    rat(i) <= rat_q(i) xor ME;

    rrat_r : entity work.zreg
      generic map (WIDTH => TAGW)
      port map (clk => clk, rst => rst, en => to_std(cw >= 0),
                d => rrat_d(i) xor ME, q => rrat_q(i));
    rrat(i) <= rrat_q(i) xor ME;
  end generate;

  ------------------------------------------------ flight list + free list + PRF
  -- used is stored xor'd too: after reset P0..P31 are the committed
  -- registers and P32..P63 are free.
  prf_g : for i in 0 to NPR-1 generate
    constant ME   : tag_t := std_logic_vector(to_unsigned(i, TAGW));
    constant INIT : std_logic := to_std(i < 32);
    signal a_hit, c_hit, freed, in_rrat, used_d, used_q, busy_q : std_logic;
    signal a_sel : stn_t;
    signal wj : integer range -1 to CSW-1; -- CS slot committing into this register
    signal w_d : word_t;
  begin
    w_d <= cur_val(maximum(wj, 0));
    a_hit <= rn.alloc(i);
    a_sel <= rn.sel(0) when rn.fire(0) = '1' and rn.tnew(0) = ME else
             rn.sel(1) when rn.fire(1) = '1' and rn.tnew(1) = ME else rn.sel(2);
    c_hit <= cdb_hit(ME, ln_vd, ln_t);

    -- Commit: the CS slot that owns this register writes it, and an RT
    -- that's this register frees it.
    wj <= slot_of(cs, ME) when commit = '1' else -1;
    freed <= commit and frees(cs, ME);

    -- Flush: everything the retirement RAT doesn't point at is free.
    in_rrat <= '1' when i = 0 else
               '1' when (rrat_d(1) = ME or rrat_d(2) = ME or rrat_d(3) = ME or rrat_d(4) = ME or
                         rrat_d(5) = ME or rrat_d(6) = ME or rrat_d(7) = ME or rrat_d(8) = ME or
                         rrat_d(9) = ME or rrat_d(10) = ME or rrat_d(11) = ME or rrat_d(12) = ME or
                         rrat_d(13) = ME or rrat_d(14) = ME or rrat_d(15) = ME or rrat_d(16) = ME or
                         rrat_d(17) = ME or rrat_d(18) = ME or rrat_d(19) = ME or rrat_d(20) = ME or
                         rrat_d(21) = ME or rrat_d(22) = ME or rrat_d(23) = ME or rrat_d(24) = ME or
                         rrat_d(25) = ME or rrat_d(26) = ME or rrat_d(27) = ME or rrat_d(28) = ME or
                         rrat_d(29) = ME or rrat_d(30) = ME or rrat_d(31) = ME) else '0';
    used_d <= in_rrat when flush_now = '1' else (used(i) or a_hit) and not freed;
    used_r : entity work.zreg
      generic map (WIDTH => 1)
      port map (clk => clk, rst => rst, en => '1', d(0) => used_d xor INIT, q(0) => used_q);
    used(i) <= used_q xor INIT;

    -- rdy: stored as busy so reset = everything ready (the committed regs are)
    rdy_r : entity work.zreg
      generic map (WIDTH => 1)
      port map (clk => clk, rst => rst, en => a_hit or c_hit, d(0) => a_hit, q(0) => busy_q);
    rdy(i) <= not busy_q;
    prod_r : entity work.zreg
      generic map (WIDTH => 3)
      port map (clk => clk, rst => rst, en => a_hit, d => a_sel, q => prod(i));
    -- only commit ever writes the PRF
    prf_ff_g : if not PRF_LUTRAM generate
      prf_r : entity work.zreg
        generic map (WIDTH => 32)
        port map (clk => clk, rst => rst, en => to_std(wj >= 0), d => w_d, q => prf(i));
    end generate;
    -- LUTRAM version: the value goes in bank wj (see prf_ram_g), and all
    -- this register has to remember is which bank that was.
    prf_lvt_g : if PRF_LUTRAM generate
      lvt_r : entity work.zreg
        generic map (WIDTH => NW)
        port map (clk => clk, rst => rst, en => to_std(wj >= 0),
                  d => std_logic_vector(to_unsigned(maximum(wj, 0), NW)) xor LVT_NONE, q => lvt(i));
    end generate;
  end generate;

  ------------------------------------------------ PRF read ports
  -- flops: just a 64 to 1 mux per port. that's 19 of them, 32 bits wide,
  -- and it's a LOT of LUTs on the FPGA (together with the 64 x 32 6 to 1
  -- muxes on the write side, the PRF was ~19k LUTs, lol).
  prf_rd_ff_g : if not PRF_LUTRAM generate
    rp_g : for p in 0 to NRP-1 generate
      rp_q(p) <= prf(toi(rp_a(p)));
    end generate;
  end generate;

  -- LUTRAM: one bank per CS slot, 'cause LUTRAM only gets one write port
  -- and a commit can write CSW registers at once.
  -- bank j only ever takes slot j's value, at slot j's new tag. so the
  -- write side is just CSW plain RAM writes, no mux per register at all.
  -- a register's newest value is in whichever bank wrote it last, and
  -- the lvt says which one that is. so a read port reads its address
  -- out of every bank, and the lvt picks.
  -- slot_of(cs, new_t(j)) = j is the exact same pick the flops make (the
  -- first slot that writes that tag), so even if two slots ever had the
  -- same tag it'd still match them cycle for cycle.
  prf_ram_g : if PRF_LUTRAM generate
    flat_g : for p in 0 to NRP-1 generate
      rp_flat((p+1)*TAGW-1 downto p*TAGW) <= rp_a(p);
    end generate;

    bank_g : for j in 0 to CSW-1 generate
      signal we : std_logic;
    begin
      we <= commit and to_std(slot_of(cs, cs.new_t(j)) = j);
      bank : mpram
        generic map (AW => TAGW, DW => 32, NR => NRP)
        port map (clk => clk, we => we, wa => cs.new_t(j), d => cur_val(j),
                  ra => rp_flat, q => bank_q(j));
    end generate;

    rp_g : for p in 0 to NRP-1 generate
      signal b : lvt_t;
    begin
      b <= lvt(toi(rp_a(p))) xor LVT_NONE;
      -- all ones = never written since reset, which is 0
      rp_q(p) <= bank_q(toi(b))((p+1)*32-1 downto p*32) when toi(b) < CSW else ZERO32;
    end generate;
  end generate;

  ------------------------------------------------ branch / jalr resolution in rename
  c       <= rn.ctl when rn.ctl >= 0 else 0;
  c_fires <= to_std(rn.ctl >= 0);
  c_dec   <= dec(c);
  c_pc    <= lpc(c);
  -- operands come off the CDB this very cycle, out of the CS, or the PRF
  rp_a(RP_V1) <= rn.t1(c);
  rp_a(RP_V2) <= rn.t2(c);
  v1 <= cdb_val(rn.t1(c), ln_vd, ln_t, ln_d) when cdb_hit(rn.t1(c), ln_vd, ln_t) = '1' else
        opnd(rn.t1(c), cs, landed, vals, rp_q(RP_V1));
  v2 <= cdb_val(rn.t2(c), ln_vd, ln_t, ln_d) when cdb_hit(rn.t2(c), ln_vd, ln_t) = '1' else
        opnd(rn.t2(c), cs, landed, vals, rp_q(RP_V2));

  -- Same trick as the single cycle: sub for beq/bne, slt for blt/bge,
  -- sltu for bltu/bgeu.
  bcmp : entity work.alu32
    port map (a => v1, b => v2, op => c_dec.alu_op, result => br_result, zero => br_zero);
  br_taken    <= (((not c_dec.funct3(2)) and br_zero) or (c_dec.funct3(2) and br_result(0))) xor c_dec.funct3(0);
  jalr_target <= std_logic_vector(unsigned(v1) + unsigned(c_dec.imm_i));
  fix_pc      <= jalr_target(31 downto 1) & '0' when c_dec.is_jalr = '1' else
                 std_logic_vector(unsigned(c_pc) + unsigned(c_dec.imm_b)) when br_taken = '1' else
                 std_logic_vector(unsigned(c_pc) + 4);
  -- A jalr only redirects if fetch went the wrong way. The bundle stops at
  -- the jalr and pc doesn't move until it leaves, so pc IS where fetch
  -- went next (the ras guess, or just the fall through).
  redirect    <= c_fires and ((c_dec.is_jalr and to_std((jalr_target(31 downto 1) & '0') /= pc)) or
                              (c_dec.is_br and (br_taken xor lpred(c))));

  ------------------------------------------------ predictor ports
  -- Training: a station branch, or one resolving in rename (rename waits
  -- a cycle if both want it).
  xb <= 0 when st_br(0) = '1' else 1 when st_br(1) = '1' else 2 when st_br(2) = '1' else 3;
  x_br <= st_br(0) or st_br(1) or st_br(2) or st_br(3);
  x_redirect <= x_br and st_misp(xb);
  x_cur      <= x_redirect and cs_ok and to_std(st_gid(xb) = cs.gid);
  -- a station ret redirects like a branch but never trains the predictor
  x_trn   <= x_br and not st_ret(xb);
  u_valid <= x_trn or (c_fires and c_dec.is_br);
  u_pc    <= st_pc(xb) when x_trn = '1' else c_pc;
  u_ghr   <= st_ghr(xb) when x_trn = '1' else lghr;
  u_taken <= st_taken(xb) when x_trn = '1' else br_taken;
  -- Repair: history up to the bad branch, plus what it really did. A ret
  -- never went into the history, so it's just the history up to it.
  r_valid <= x_redirect or (redirect and c_dec.is_br);
  r_ghr   <= st_ghr(xb) when x_redirect = '1' and st_ret(xb) = '1' else
             st_ghr(xb)(GHW-2 downto 0) & st_taken(xb) when x_redirect = '1' else
             lghr(GHW-2 downto 0) & br_taken;

  ------------------------------------------------ reservation stations
  -- RS1..RS4 end in an ALU, RS5..RS7 in a heavy ALU. Same entry, same
  -- issue rule, only the box at the end is different.
  -- Optimizationwise, I am considering potentially a method for in flight deps to pull from one another 
  -- on the fly. It would be a ***SLIGHT*** departure from my more simple architecture,
  -- but all it would really entail is treating the reservation stations as a baby register file
  -- again, experimental.
  rs_g : for k in 0 to NRS-1 generate
    signal head : rs_entry_t;
    signal a, b, result, ex_result, br_tgt, ret_tgt : word_t;
    signal zero, taken, go, may_land : std_logic;
    signal pops : natural range 0 to W;
  begin
    -- the j-th push into this station is slot rs_slot(k)(j)
    wd_g : for j in 0 to W-1 generate
      signal s : natural range 0 to W-1;
      signal imm_s : word_t;
    begin
      s <= rn.rs_slot(k)(j);
      -- a late ret carries where fetch went (pc right now) in imm instead
      imm_s <= pc when (dec(s).is_jalr and rn.late(s)) = '1' else dec(s).imm;
      rs_wdata(k)((j+1)*RS_W-1 downto j*RS_W) <= pack(rs_entry_t'(
        alu_op => dec(s).alu_op, immsrc => dec(s).immsrc, ex_sel => dec(s).ex_sel,
        pc => lpc(s), imm => imm_s,
        t1 => rn.t1(s), t2 => rn.t2(s),
        -- jalr's rs1 was already used up in rename, its link doesn't need it.
        -- a late ret still needs it though, that's the whole point.
        use1 => dec(s).uses1 and (not dec(s).is_jalr or rn.late(s)), use2 => dec(s).uses2,
        dst => rn.tnew(s), is_br => rn.late(s), funct3 => dec(s).funct3, pred => lpred(s),
        is_ret => dec(s).is_jalr and rn.late(s),
        gid => gid_ctr, slot => std_logic_vector(to_unsigned(rn.cslot(s), SLW)), ghr => lghr));
    end generate;

    -- cleared on a flush: everything still in here is younger than the bad branch
    rs_fifo : entity work.wide_fifo
      generic map (BITS => RS_W, N => W, DEPTH => RS_DEPTH)
      port map (clk => clk, rst => rst or flush_now, wdata => rs_wdata(k), wcount => rn.rs_cnt(k),
                rcount => pops, rdata => rs_rdata(k), rvalid => rs_has(k), wroom => rs_room(k));

    -- Head goes when its operands have landed and its group may land:
    -- the CS group, or the next one while the CS group commits.
    head <= unpack_rs(rs_rdata(k)(RS_W-1 downto 0));
    may_land <= to_std(head.gid = cs.gid) or (open_nxt and to_std(head.gid = nxt_gid));
    go <= rs_has(k)(0) and may_land and (not head.use1 or rdy(toi(head.t1)))
                                    and (not head.use2 or rdy(toi(head.t2)));
    pops <= 1 when go = '1' else 0;

    -- forwarding: landed values come straight out of the CS
    rp_a(RP_ST + 2*k)     <= head.t1;
    rp_a(RP_ST + 2*k + 1) <= head.t2;
    a <= opnd(head.t1, cs, landed, vals, rp_q(RP_ST + 2*k));
    b <= head.imm when head.immsrc = '1' else opnd(head.t2, cs, landed, vals, rp_q(RP_ST + 2*k + 1));

    unit_g : if k < NALU generate
      alu : entity work.alu32
        port map (a => a, b => b, op => head.alu_op, result => result, zero => zero);

      -- A station branch: same compare trick as rename.
      taken  <= (((not head.funct3(2)) and zero) or (head.funct3(2) and result(0))) xor head.funct3(0);
      br_tgt <= std_logic_vector(unsigned(head.pc) + unsigned(head.imm)) when taken = '1' else
                std_logic_vector(unsigned(head.pc) + 4);
      -- A station ret: the real target is just ra (imm is 0 for a plain
      -- ret), and it missed if that's not where fetch went (head.imm).
      ret_tgt <= a(31 downto 1) & '0';
      st_br(k)    <= go and head.is_br;
      st_ret(k)   <= head.is_ret;
      st_taken(k) <= '1' when head.is_ret = '1' else taken;
      st_misp(k)  <= to_std(ret_tgt /= head.imm) when head.is_ret = '1' else taken xor head.pred;
      st_tgt(k)   <= ret_tgt when head.is_ret = '1' else br_tgt;
      st_pc(k)    <= head.pc;
      st_ghr(k)   <= head.ghr;
      st_gid(k)   <= head.gid;
    else generate
      -- Branches only ever go to ALU stations, so a heavy never resolves
      -- one and is_br is always 0 in here.
      halu : entity work.halu32
        generic map (DSP_MUL => HALU_DSP)
        port map (a => a, b => b, op => head.alu_op, result => result, zero => zero);
    end generate unit_g;

    -- lui hands on the immediate, auipc pc+imm, jal/jalr the link.
    with head.ex_sel select ex_result <=
      result when "00",
      head.imm when "01",
      std_logic_vector(unsigned(head.pc) + unsigned(head.imm)) when "10",
      std_logic_vector(unsigned(head.pc) + 4) when others;

    ln_v(k)    <= go;
    ln_dest(k) <= not head.is_br;
    ln_t(k)    <= head.dst;
    ln_gid(k)  <= head.gid;
    ln_slot(k) <= head.slot;
    ln_d(k)    <= ex_result;
  end generate;
  ln_vd <= ln_v and ln_dest;

  ------------------------------------------------ memory queue
  -- Halfwords and bytes! lh, lhu, sh, lb, lbu, sb. decode already sends
  -- them here ('cause it only looks at the opcode), they just used to run
  -- as plain lw/sw lol.
  -- the MQ needs funct3 to tell them apart, but the entry doesn't have it.
  -- same trick as the ret in the stations: a load/store imm is 12 bits
  -- sign extended to 32, so bits 31..12 are all just copies of bit 11.
  -- free real estate. funct3 rides in 14..12 and the head puts the sign
  -- extension back. ooo_pkg doesn't even know, love that.
  mq_wd_g : for j in 0 to W-1 generate
    signal s : natural range 0 to W-1;
  begin
    s <= rn.mq_slot(j);
    mq_wdata((j+1)*MQ_W-1 downto j*MQ_W) <= pack(mq_entry_t'(
      is_store => dec(s).is_store, t1 => rn.t1(s), t2 => rn.t2(s),
      imm => dec(s).imm(31 downto 15) & dec(s).funct3 & dec(s).imm(11 downto 0),
      dst => rn.tnew(s), gid => gid_ctr, slot => std_logic_vector(to_unsigned(rn.cslot(s), SLW))));
  end generate;
  mq_pops <= 1 when mq_go = '1' else 0;
  mq_fifo : entity work.wide_fifo
    generic map (BITS => MQ_W, N => W, DEPTH => MQ_DEPTH)
    port map (clk => clk, rst => rst or flush_now, wdata => mq_wdata, wcount => rn.mq_cnt,
              rcount => mq_pops, rdata => mq_rdata, rvalid => mq_has, wroom => mq_room);

  -- Loads need the base, stores need the base and the data. It only goes
  -- when its group may land, so nothing older can still flush it: a store
  -- just writes memory, and a load never needs forwarding from one.
  mq_head  <= unpack_mq(mq_rdata(MQ_W-1 downto 0));
  rp_a(RP_MQB) <= mq_head.t1;
  rp_a(RP_MQD) <= mq_head.t2;
  mq_base  <= opnd(mq_head.t1, cs, landed, vals, rp_q(RP_MQB));
  mq_sdata <= opnd(mq_head.t2, cs, landed, vals, rp_q(RP_MQD));
  -- unstuff it. the 12 real bits get sign extended again, funct3 comes out.
  mq_imm   <= std_logic_vector(resize(signed(mq_head.imm(11 downto 0)), 32));
  mq_f3    <= mq_head.imm(14 downto 12);
  mq_addr  <= std_logic_vector(unsigned(mq_base) + unsigned(mq_imm));
  mq_go    <= mq_has(0)
              and (to_std(mq_head.gid = cs.gid) or (open_nxt and to_std(mq_head.gid = nxt_gid)))
              and rdy(toi(mq_head.t1)) and (not mq_head.is_store or rdy(toi(mq_head.t2)));

  ------------------------------------------------- halfwords + bytes
  -- funct3 low bits say how big:
  --   00 = byte     (lb 000, lbu 100, sb 000)
  --   01 = halfword (lh 001, lhu 101, sh 001)
  --   10 = word     (lw 010, sw 010) goes right through untouched
  -- funct3(2) = 1 is the u. the bus is words only, no byte enables, but the
  -- read is combinational, so d_rdata is already the word at d_addr this
  -- same cycle. that's all we need.
  -- halfwords gotta be 2 aligned so one never straddles two words, bytes
  -- can't straddle anything. gcc does the aligning by default, so it's not
  -- my problem, lol.
  mq_ish <= to_std(mq_f3(1 downto 0) = "01");
  mq_isb <= to_std(mq_f3(1 downto 0) = "00");

  -- loads: addr(1) picks the half, then addr(0) picks the byte out of that
  -- half. a lil mux tree. then sign or zero extend whichever one it is.
  mq_h16 <= d_rdata(31 downto 16) when mq_addr(1) = '1' else d_rdata(15 downto 0);
  mq_b8  <= mq_h16(15 downto 8) when mq_addr(0) = '1' else mq_h16(7 downto 0);
  mq_sub <= std_logic_vector(resize(unsigned(mq_b8), 32))  when mq_isb = '1' and mq_f3(2) = '1' else
            std_logic_vector(resize(signed(mq_b8), 32))    when mq_isb = '1' else
            std_logic_vector(resize(unsigned(mq_h16), 32)) when mq_f3(2) = '1' else
            std_logic_vector(resize(signed(mq_h16), 32));
  mq_ld <= mq_sub when (mq_ish or mq_isb) = '1' else d_rdata;

  -- stores: read modify write in one cycle, but done like a real bus with
  -- byte enables would. copy the data into every lane it could go
  -- (byte x4, half x2, word x1), be says which lanes are actually new, and
  -- every other lane just goes back out the way it came. sw is be = 1111,
  -- so it's the same thing. one structure, three sizes, ez.
  mq_rep <= mq_sdata(7 downto 0) & mq_sdata(7 downto 0) & mq_sdata(7 downto 0) & mq_sdata(7 downto 0)
              when mq_isb = '1' else
            mq_sdata(15 downto 0) & mq_sdata(15 downto 0) when mq_ish = '1' else
            mq_sdata;
  mq_be  <= "0001" when mq_isb = '1' and mq_addr(1 downto 0) = "00" else
            "0010" when mq_isb = '1' and mq_addr(1 downto 0) = "01" else
            "0100" when mq_isb = '1' and mq_addr(1 downto 0) = "10" else
            "1000" when mq_isb = '1' else
            "1100" when mq_ish = '1' and mq_addr(1) = '1' else
            "0011" when mq_ish = '1' else
            "1111";
  lane_g : for i in 0 to 3 generate
    mq_st(8*i+7 downto 8*i) <= mq_rep(8*i+7 downto 8*i) when mq_be(i) = '1' else
                               d_rdata(8*i+7 downto 8*i);
  end generate;

  ------------------------------------------------------ data bus
  d_addr  <= mq_addr;
  d_wdata <= mq_st;
  d_we    <= mq_go and mq_head.is_store;

  ln_v(MQ_ID)    <= mq_go;
  ln_dest(MQ_ID) <= not mq_head.is_store;
  ln_t(MQ_ID)    <= mq_head.dst;
  ln_gid(MQ_ID)  <= mq_head.gid;
  ln_slot(MQ_ID) <= mq_head.slot;
  ln_d(MQ_ID)    <= mq_ld;

  ------------------------------------------------ baby queue + commit station
  -- The open group (baby queue tail). Rename keeps adding to it until it
  -- closes, then the whole thing goes into the baby queue in one push.
  -- No room left once it's full or it's holding a station branch (that
  -- only happens while the baby queue is too full to take it).
  -- Note: In the future, once I add the nonchain bit to the R+RAT
  -- then we'll be able to perform early commit iff everybody in the CS is a nonchain.
  og       <= unpack_grp(og_q);
  ogm      <= append(og, rn, dec, gid_ctr);
  og_close <= to_std(ogm.n > 0) and not grp_full and not flush_now and
              (to_std(ogm.n = CSW) or any_br(ogm) or (grp_empty and to_std(rn.cs_cnt = 0)));
  og_d     <= (others => '0') when (og_close or flush_now) = '1' else pack(ogm);
  og_r : entity work.zreg
    generic map (WIDTH => GRP_W)
    port map (clk => clk, rst => rst, en => '1', d => og_d, q => og_q);

  grp_wen   <= og_close;
  grp_wdata <= pack(ogm);

  gid_r : entity work.zreg
    generic map (WIDTH => GIDW)
    port map (clk => clk, rst => rst, en => grp_wen,
              d => std_logic_vector(unsigned(gid_ctr) + 1), q => gid_ctr);

  grp_fifo : entity work.generic_FIFO
    generic map (bits => GRP_W, depth => GRP_DEPTH)
    port map (clk => clk, rst => rst or flush_now, wdata => grp_wdata, wen => grp_wen,
              ren => commit, rdata => grp_rdata, empty => grp_empty, full => grp_full,
              below_threshold => open);

  -- The CS is the group at the head. Nothing in the baby queue = the open
  -- group is the CS (executes and lands, but cs_ok = 0 so no commit).
  cs_head <= unpack_grp(grp_rdata);
  cs      <= cs_head when grp_empty = '0' else with_gid(og, gid_ctr);
  cs_ok   <= not grp_empty;
  nxt_gid <= std_logic_vector(unsigned(cs.gid) + 1);
  all_landed <= all_in(cs, landed or land_now);
  -- The group's branch hasn't landed yet (so if it commits this cycle,
  -- the branch is landing right now).
  cur_br_pending <= br_out(cs, landed);
  -- Commit the cycle every result is in. If a station branch in this group
  -- was wrong (pf, or it's finding out right now), everything after it
  -- gets cleared on this same edge.
  commit    <= cs_ok and all_landed;
  -- (only this group's branch counts: the next group's branch can be
  -- executing this same cycle, and its flush waits for ITS commit, so the
  -- stuff in front of it in that group doesn't get thrown out)
  flush_now <= commit and (pf or x_cur);
  -- The next group starts landing the same cycle this one commits. Not if
  -- this group's branch is still landing though: it might be wrong, and two
  -- station branches in one cycle would fight over the predictor anyway.
  open_nxt  <= commit and not pf and not cur_br_pending;

  -- Results land in their slot. On a commit the slots belong to the next
  -- group, so only its results (landing this same cycle) count.
  land_gid <= nxt_gid when commit = '1' else cs.gid;
  land_g : for j in 0 to CSW-1 generate
    signal ch : integer range -1 to NCDB-1; -- lane landing the CS group's slot j right now
  begin
    ch <= lane_for(j, cs.gid, ln_v, ln_slot, ln_gid);
    land_now(j) <= cs_ok and to_std(ch >= 0);
    -- what slot j commits with: already landed, or straight off the CDB
    cur_val(j)  <= vals(j) when landed(j) = '1' else ln_d(maximum(ch, 0));
  end generate;

  slot_g : for j in 0 to CSW-1 generate
    signal hit : integer range -1 to NCDB-1;
    signal l_d : std_logic;
    signal h_d : word_t;
  begin
    h_d <= ln_d(maximum(hit, 0));
    hit <= lane_for(j, land_gid, ln_v, ln_slot, ln_gid);
    l_d <= '0' when flush_now = '1' else
           to_std(hit >= 0) when commit = '1' else
           landed(j) or to_std(hit >= 0);
    landed_r : entity work.zreg
      generic map (WIDTH => 1)
      port map (clk => clk, rst => rst, en => '1', d(0) => l_d, q(0) => landed(j));
    val_r : entity work.zreg
      generic map (WIDTH => 32)
      port map (clk => clk, rst => rst, en => to_std(hit >= 0), d => h_d, q => vals(j));
  end generate;

  -- pf: a station branch missed, waiting for its group to commit so the
  -- leftovers can be cleared.
  pf_r : entity work.zreg
    generic map (WIDTH => 1)
    port map (clk => clk, rst => rst, en => '1', d(0) => (x_redirect or pf) and not flush_now, q(0) => pf);

  cs_status <= "00" when cs_ok = '0' else "01" when commit = '0' else
               "11" when flush_now = '1' else "10";

  ------------------------------------------------ Reg Read (ARF)
  -- ARF -> retirement RAT -> PRF. Committed state only.
  -- (it's a PRF read port like any other now)
  rp_a(RP_DBG) <= rrat(toi(dbg_reg));
  dbg_out <= rp_q(RP_DBG);
end architecture rtl;