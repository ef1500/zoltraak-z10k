-- Types for the out of order core.
-- generic_FIFO only stores flat vectors, so every queue entry gets a
-- record plus a pack/unpack pair. Way easier to read than slicing
-- magic bit ranges all over cpu32.vhdl.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.project_types.clog2;

package ooo_pkg is
  constant W     : positive := 3;  -- front end width: fetch, rename, commit
  constant NPR   : positive := 64; -- physical registers (32 committed + 32 to rename into)
  constant TAGW  : positive := 6;  -- bits to name one
  constant NALU  : positive := 4;  -- RS1..RS4, one ALU each
  constant NHALU : positive := 3;  -- RS5..RS7, one heavy ALU each (mul, clmul)
  constant NRS   : positive := NALU + NHALU; -- every station, ALUs first then heavies
  constant MQ_ID : natural  := NRS; -- station number for the memory queue
  constant NCDB  : positive := NRS + 1; -- every ALU + the memory queue can finish each cycle
  constant GHW   : positive := 32; -- global history bits (matches bpred's GH)
  -- return address stack (ras). off = rets wait in rename like before.
  constant USE_RAS   : boolean  := true;
  constant RAS_DB    : positive := 4;  -- 16 entries
  -- heavy ALU multiply on the DSP48s instead of lsmul (see halu32).
  -- off = lsmul. fpga/build.tcl's dsp flag turns it on for a board build.
  constant HALU_DSP  : boolean  := false;
  -- FPGA switch for bpred: TAGE tables in LUTRAM (fpga/dpram.vhdl) instead of
  -- a generic_register per entry. same predictor, way fewer LUTs.
  constant BP_LUTRAM : boolean  := false;
  -- same deal for the PRF (fpga/mpram.vhdl). one LUTRAM bank per CS slot,
  -- plus a little table that remembers which bank has the newest value.
  -- same PRF, cycle for cycle. fpga/build.tcl's prfram flag turns it on.
  constant PRF_LUTRAM : boolean := false;
  constant NSB   : positive := 8;  -- store buffer entries (only the commented out version uses it)
  constant GIDW  : positive := 3;  -- group id bits (way more ids than groups in flight)
  -- Commit station width: slots per group. Wider than W, so a group can
  -- soak up a few fetch bundles before it closes.
  constant CSW   : positive := 6;
  constant SLW   : positive := clog2(CSW); -- bits to name a CS slot
  constant NW    : positive := clog2(CSW + 1); -- bits to count 0 .. CSW
  subtype gid_t  is std_logic_vector(GIDW-1 downto 0);
  subtype slot_t is std_logic_vector(SLW-1 downto 0); -- which CS slot an instruction lands in

  subtype word_t is std_logic_vector(31 downto 0);
  subtype tag_t  is std_logic_vector(TAGW-1 downto 0);
  -- which station (dep tag). 3 bits is exactly full now: 0-3 ALUs,
  -- 4-6 heavies, 7 the MQ. One more station and this has to grow.
  subtype stn_t  is std_logic_vector(2 downto 0);
  type word_arr is array (natural range <>) of word_t;
  type tag_arr  is array (natural range <>) of tag_t;
  type stn_arr  is array (natural range <>) of stn_t;

  -- Everything decode knows about one instruction.
  type dec_t is record
    rd, rs1, rs2 : std_logic_vector(4 downto 0);
    funct3       : std_logic_vector(2 downto 0);
    imm          : word_t; -- immux
    imm_i, imm_b : word_t; -- jalr / branch targets
    alu_op       : std_logic_vector(3 downto 0);
    immsrc       : std_logic;
    ex_sel       : std_logic_vector(1 downto 0);
    uses1, uses2 : std_logic;
    is_load, is_store, is_br, is_jalr : std_logic;
    has_dest     : std_logic; -- writes a real register (not x0)
    to_alu, to_hv, to_mq, to_cs : std_logic; -- where rename sends it (hv = heavy ALU)
  end record;
  function decode(inst : word_t; valid : std_logic) return dec_t;

  -- ALU reservation station entry. Holds tags, not values: the head
  -- reads the PRF the cycle it issues.
  type rs_entry_t is record
    alu_op : std_logic_vector(3 downto 0);
    immsrc : std_logic;
    ex_sel : std_logic_vector(1 downto 0); -- alu, imm (lui), pc+imm (auipc), pc+4 (link)
    pc     : word_t;
    imm    : word_t;
    t1, t2 : tag_t;
    use1   : std_logic; -- actually waits on t1
    use2   : std_logic; -- actually waits on t2
    dst    : tag_t;
    -- a branch that wasn't ready in rename gets executed here instead
    is_br  : std_logic;
    funct3 : std_logic_vector(2 downto 0);
    pred   : std_logic; -- what fetch guessed
    -- a ret that went to a station 'cause ra wasn't ready yet. imm holds
    -- where fetch went after it (the ras guess), the station checks it.
    is_ret : std_logic;
    -- which group / CS slot the result lands in
    gid    : gid_t;
    slot   : slot_t;
    ghr    : std_logic_vector(GHW-1 downto 0); -- branch only: history snapshot for repair/training
  end record;
  constant RS_W : positive := 4 + 1 + 2 + 32 + 32 + TAGW + TAGW + 1 + 1 + TAGW + 1 + 3 + 1 + 1
                              + GIDW + SLW + GHW;

  -- Memory queue entry. lw and sw only, kept in program order.
  type mq_entry_t is record
    is_store : std_logic;
    t1       : tag_t;  -- base
    t2       : tag_t;  -- store data
    imm      : word_t;
    dst      : tag_t;  -- load destination
    gid      : gid_t;
    slot     : slot_t;
  end record;
  constant MQ_W : positive := 1 + TAGW + TAGW + 32 + TAGW + GIDW + SLW;

  -- Commit station entry: ARF | PRF | RT (the old PRF to free).
  -- A speculative branch rides along too (is_br): its PRF is a token the
  -- station writes with  correct next pc | taken | mispredicted.
  type cs_entry_t is record
    is_store : std_logic;
    is_br    : std_logic;
    arch     : std_logic_vector(4 downto 0);
    new_t    : tag_t;
    old_t    : tag_t;
    pc       : word_t;                          -- branch only: to train with
    ghr      : std_logic_vector(GHW-1 downto 0); -- branch only: its history snapshot
  end record;
  constant CS_W : positive := 1 + 1 + 5 + TAGW + TAGW + 32 + GHW;

  -- One group in the baby queue / commit station: up to CSW instructions
  -- (over however many rename cycles it took to fill) that have to land
  -- somewhere. Per slot:
  --   dest  = writes a register (ARF arch, PRF new_t, RT old_t)
  --   store = a sw (nothing to write back, it already hit memory)
  --   br    = a branch that went to a station (nothing to write back)
  type grp_t is record
    gid   : gid_t;
    n     : natural range 0 to CSW;
    dest, store, br : std_logic_vector(0 to CSW-1);
    arch  : std_logic_vector(5*CSW-1 downto 0);
    new_t, old_t : tag_arr(0 to CSW-1);
  end record;
  constant GRP_W : positive := GIDW + NW + CSW * (3 + 5 + TAGW + TAGW);
  function pack(g : grp_t) return std_logic_vector;
  function unpack_grp(v : std_logic_vector) return grp_t;

  function pack(e : rs_entry_t) return std_logic_vector;
  function pack(e : mq_entry_t) return std_logic_vector;
  function pack(e : cs_entry_t) return std_logic_vector;
  function unpack_rs(v : std_logic_vector) return rs_entry_t;
  function unpack_mq(v : std_logic_vector) return mq_entry_t;
  function unpack_cs(v : std_logic_vector) return cs_entry_t;

  -- metavalue-safe to_integer, reset transients would crash otherwise
  function toi(v : std_logic_vector) return natural;
  -- boolean -> std_logic, so compares can sit inside and/or chains
  function to_std(b : boolean) return std_logic;
end package ooo_pkg;

package body ooo_pkg is
  function to_std(b : boolean) return std_logic is
  begin
    if b then return '1'; end if;
    return '0';
  end function;

  function toi(v : std_logic_vector) return natural is
  begin
    if is_x(v) then return 0; end if;
    return to_integer(unsigned(v));
  end function;

  -- The same control unit as always, just as a function now so all
  -- three rename slots can use it.
  function decode(inst : word_t; valid : std_logic) return dec_t is
    variable d : dec_t;
    variable opcode : std_logic_vector(6 downto 0);
    variable funct3 : std_logic_vector(2 downto 0);
    variable imm_u, imm_i, imm_s, imm_b, imm_j : word_t;
    variable imm_sel : std_logic_vector(2 downto 0);
    variable reg_we, c_memtoreg, c_dwe, heavy : std_logic;
  begin
    opcode   := inst(6 downto 0);
    funct3   := inst(14 downto 12);
    d.rd     := inst(11 downto 7);
    d.rs1    := inst(19 downto 15);
    d.rs2    := inst(24 downto 20);
    d.funct3 := funct3;

    imm_u := inst(31 downto 12) & x"000";
    imm_i := std_logic_vector(resize(signed(inst(31 downto 20)), 32));
    -- Fieldpacking.
    imm_s := std_logic_vector(resize(signed(std_logic_vector'(inst(31 downto 25) & inst(11 downto 7))), 32));
    imm_b := std_logic_vector(resize(signed(std_logic_vector'(inst(31) & inst(7) & inst(30 downto 25) & inst(11 downto 8) & '0')), 32));
    imm_j := std_logic_vector(resize(signed(std_logic_vector'(inst(31) & inst(19 downto 12) & inst(20) & inst(30 downto 21) & '0')), 32));
    -- Make the selection.
    imm_sel := ((not opcode(5) and not opcode(2)) or (not opcode(4) and not opcode(3) and opcode(2))) & (opcode(3) or (opcode(6) and not opcode(2))) & ((not opcode(6) and not opcode(2)) or (not opcode(4) and opcode(2)));
    case imm_sel is
      when "000"  => d.imm := imm_u;
      when "001"  => d.imm := imm_s;
      when "010"  => d.imm := imm_b;
      when "011"  => d.imm := imm_j;
      when others => d.imm := imm_i;
    end case;
    d.imm_i := imm_i;
    d.imm_b := imm_b;

    -- Actual control unit. Anded with valid so an empty slot does nothing.
    reg_we     := valid and ((not opcode(5)) or opcode(4) or opcode(2));
    c_dwe      := valid and ((not opcode(6)) and opcode(5) and (not opcode(4)));
    c_memtoreg := (not opcode(5)) and (not opcode(4));
    d.immsrc   := ((not opcode(5)) or opcode(2) or ((not opcode(6)) and (not opcode(4))));
    d.is_br    := valid and (opcode(6) and (not opcode(2)));
    d.is_jalr  := valid and ((not opcode(4)) and (not opcode(3)) and opcode(2));
    d.ex_sel   := (opcode(6) or ((not opcode(5)) and opcode(2))) & (opcode(6) or (opcode(5) and opcode(4) and opcode(2)));
    -- lui, auipc and jal are the only ones without rs1. rs2 is just R-type,
    -- stores and branches.
    d.uses1    := (not opcode(2)) or ((not opcode(4)) and (not opcode(3)));
    d.uses2    := opcode(5) and (not opcode(2));
    -- Heavy ALU: R-type with funct7(0) set. RV32I only ever has 0000000 or
    -- 0100000 there, M is 0000001 and Zbc is 0000101, so that one bit is
    -- the whole check. Its op is funct7(2) & funct3, same idea as the ALU.
    heavy      := (not opcode(6)) and opcode(5) and opcode(4) and (not opcode(2)) and inst(25);
    if heavy = '1' then
      d.alu_op := inst(27) & funct3;
    elsif (opcode(4) and not opcode(2)) = '1' then
      d.alu_op := (inst(30) and (opcode(5) or (funct3(0) and not funct3(1)))) & funct3;
    elsif (opcode(6) and not opcode(2)) = '1' then
      d.alu_op := (not funct3(2)) & '0' & funct3(2) & funct3(1);
    else
      d.alu_op := "0000";
    end if;

    -- Where it goes. rd = x0 means no destination at all (nop, j, etc).
    -- Branches never leave rename.
    if d.rd /= "00000" then d.has_dest := reg_we; else d.has_dest := '0'; end if;
    d.is_load  := d.has_dest and c_memtoreg;
    d.is_store := c_dwe;
    d.to_alu   := d.has_dest and not c_memtoreg and not heavy;
    d.to_hv    := d.has_dest and heavy;
    d.to_mq    := d.is_load or c_dwe;
    d.to_cs    := d.has_dest or c_dwe;
    return d;
  end function;

  function pack(e : rs_entry_t) return std_logic_vector is
  begin
    return e.alu_op & e.immsrc & e.ex_sel & e.pc & e.imm & e.t1 & e.t2 & e.use1 & e.use2 & e.dst
           & e.is_br & e.funct3 & e.pred & e.is_ret & e.gid & e.slot & e.ghr;
  end function;

  function unpack_rs(v : std_logic_vector) return rs_entry_t is
    variable x : std_logic_vector(RS_W-1 downto 0) := v; -- normalize the range
    variable e : rs_entry_t;
    variable p : integer := RS_W; -- walk down from the top
  begin
    e.alu_op := x(p-1 downto p-4);      p := p - 4;
    e.immsrc := x(p-1);                 p := p - 1;
    e.ex_sel := x(p-1 downto p-2);      p := p - 2;
    e.pc     := x(p-1 downto p-32);     p := p - 32;
    e.imm    := x(p-1 downto p-32);     p := p - 32;
    e.t1     := x(p-1 downto p-TAGW);   p := p - TAGW;
    e.t2     := x(p-1 downto p-TAGW);   p := p - TAGW;
    e.use1   := x(p-1);                 p := p - 1;
    e.use2   := x(p-1);                 p := p - 1;
    e.dst    := x(p-1 downto p-TAGW);   p := p - TAGW;
    e.is_br  := x(p-1);                 p := p - 1;
    e.funct3 := x(p-1 downto p-3);      p := p - 3;
    e.pred   := x(p-1);                 p := p - 1;
    e.is_ret := x(p-1);                 p := p - 1;
    e.gid    := x(p-1 downto p-GIDW);   p := p - GIDW;
    e.slot   := x(p-1 downto p-SLW);    p := p - SLW;
    e.ghr    := x(p-1 downto p-GHW);
    return e;
  end function;

  function pack(e : mq_entry_t) return std_logic_vector is
  begin
    return e.is_store & e.t1 & e.t2 & e.imm & e.dst & e.gid & e.slot;
  end function;

  function unpack_mq(v : std_logic_vector) return mq_entry_t is
    variable x : std_logic_vector(MQ_W-1 downto 0) := v;
    variable e : mq_entry_t;
    variable p : integer := MQ_W;
  begin
    e.is_store := x(p-1);               p := p - 1;
    e.t1       := x(p-1 downto p-TAGW); p := p - TAGW;
    e.t2       := x(p-1 downto p-TAGW); p := p - TAGW;
    e.imm      := x(p-1 downto p-32);   p := p - 32;
    e.dst      := x(p-1 downto p-TAGW); p := p - TAGW;
    e.gid      := x(p-1 downto p-GIDW); p := p - GIDW;
    e.slot     := x(p-1 downto p-SLW);
    return e;
  end function;

  function pack(g : grp_t) return std_logic_vector is
    variable v : std_logic_vector(GRP_W-1 downto 0);
    variable p : integer := GRP_W;
  begin
    v(p-1 downto p-GIDW) := g.gid;                                   p := p - GIDW;
    v(p-1 downto p-NW) := std_logic_vector(to_unsigned(g.n, NW));    p := p - NW;
    for j in 0 to CSW-1 loop
      v(p-1) := g.dest(j);                                           p := p - 1;
      v(p-1) := g.store(j);                                          p := p - 1;
      v(p-1) := g.br(j);                                             p := p - 1;
      v(p-1 downto p-5) := g.arch(5*j+4 downto 5*j);                 p := p - 5;
      v(p-1 downto p-TAGW) := g.new_t(j);                            p := p - TAGW;
      v(p-1 downto p-TAGW) := g.old_t(j);                            p := p - TAGW;
    end loop;
    return v;
  end function;

  function unpack_grp(v : std_logic_vector) return grp_t is
    variable x : std_logic_vector(GRP_W-1 downto 0) := v;
    variable g : grp_t;
    variable p : integer := GRP_W;
  begin
    g.gid := x(p-1 downto p-GIDW);                                   p := p - GIDW;
    g.n   := minimum(toi(x(p-1 downto p-NW)), CSW);                  p := p - NW;
    for j in 0 to CSW-1 loop
      g.dest(j)  := x(p-1);                                          p := p - 1;
      g.store(j) := x(p-1);                                          p := p - 1;
      g.br(j)    := x(p-1);                                          p := p - 1;
      g.arch(5*j+4 downto 5*j) := x(p-1 downto p-5);                 p := p - 5;
      g.new_t(j) := x(p-1 downto p-TAGW);                            p := p - TAGW;
      g.old_t(j) := x(p-1 downto p-TAGW);                            p := p - TAGW;
    end loop;
    return g;
  end function;

  function pack(e : cs_entry_t) return std_logic_vector is
  begin
    return e.is_store & e.is_br & e.arch & e.new_t & e.old_t & e.pc & e.ghr;
  end function;

  function unpack_cs(v : std_logic_vector) return cs_entry_t is
    variable x : std_logic_vector(CS_W-1 downto 0) := v;
    variable e : cs_entry_t;
    variable p : integer := CS_W;
  begin
    e.is_store := x(p-1);               p := p - 1;
    e.is_br    := x(p-1);               p := p - 1;
    e.arch     := x(p-1 downto p-5);    p := p - 5;
    e.new_t    := x(p-1 downto p-TAGW); p := p - TAGW;
    e.old_t    := x(p-1 downto p-TAGW); p := p - TAGW;
    e.pc       := x(p-1 downto p-32);   p := p - 32;
    e.ghr      := x(p-1 downto p-GHW);
    return e;
  end function;
end package body ooo_pkg;
