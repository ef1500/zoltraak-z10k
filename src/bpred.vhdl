-- My Tournament Branch Predictor.
-- Three predictors in one box, and they all train off the same
-- update port. Here's who's who:

-- hysteresis: a bimodal table of 2 bit saturating counters, indexed by pc.
-- one wrong guess only knocks a strong counter down to weak,
-- it takes two wrong in a row to actually flip the prediction.

-- TAGE: the bimodal table is its base predictor. on top of that there's
-- NT tagged tables, indexed by pc xor'd with longer and longer slices of
-- global history (geometric lengths, 4 8 16 32).
-- longest tag hit wins.

-- chooser: a 2 bit state machine per pc that picks bimodal or TAGE.
-- it only moves when the two disagree, and it moves toward whoever
-- was right. simple enough.

-- predict side looks up p_pc every cycle (that's fetch).
-- update side trains on u_pc whenever the core says a branch is done.

-- the global history register is speculative now. fetch shifts its own
-- guess in the moment it predicts a branch (p_shift), 'cause the real
-- outcome might not show up for a while.
-- every branch carries a snapshot of the history from before it (p_ghr).
-- when one turns out wrong, the core repairs the history with
-- snapshot + the real outcome (r_valid/r_ghr).
-- training uses the snapshot too, so it always sees the exact history
-- the prediction was made with. no guessing what fetch saw.

-- Here we go!
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity bpred is
  generic (
    GH : positive := 32; -- global history bits
    BB : positive := 8;  -- bimodal index bits (256 counters)
    TB : positive := 7;  -- index bits per TAGE table (128 entries each)
    TW : positive := 8;  -- TAGE tag bits
    CB : positive := 8;  -- chooser index bits (256 state machines)
    MODE : natural  := 0;  -- 0 tournament, 1 bimodal only, 2 TAGE only
    -- Use LUTRAM instead of flipflops (what on earth are you smoking, vivado?)
    -- I turn this on when I put it on my artix7.
    LUTRAM : boolean := false
  );
  port (
    clk, rst : in  std_logic;
    -- predict (fetch)
    p_pc : in  std_logic_vector(31 downto 0);
    p_taken : out std_logic;
    p_ghr : out std_logic_vector(GH-1 downto 0); -- snapshot, rides along with the branch
    p_shift : in  std_logic; -- a predicted branch left fetch, shift p_taken in
    -- repair (mispredict): the history right after the branch, with its real outcome
    r_valid : in  std_logic;
    r_ghr : in  std_logic_vector(GH-1 downto 0);
    -- update (resolve). pulse u_valid exactly once per conditional branch,
    -- no more no less.
    u_valid : in  std_logic;
    u_pc : in  std_logic_vector(31 downto 0);
    u_ghr : in  std_logic_vector(GH-1 downto 0); -- that branch's snapshot
    u_taken : in  std_logic
  );
end entity bpred;

architecture rtl of bpred is
  constant NT : positive := 4; -- tagged tables
  type hl_t is array (0 to NT-1) of positive;
  constant HL : hl_t := (4, 8, 16, 32); -- history length per table, has to be <= GH
  constant TN : positive := 2**TB;

  type c2_arr is array (natural range <>) of std_logic_vector(1 downto 0);
  type ctr_tab is array (0 to NT-1, 0 to TN-1) of std_logic_vector(2 downto 0);
  type tag_tab is array (0 to NT-1, 0 to TN-1) of std_logic_vector(TW-1 downto 0);
  type u_tab is array (0 to NT-1, 0 to TN-1) of std_logic_vector(1 downto 0);
  type v_tab is array (0 to NT-1, 0 to TN-1) of std_logic;
  type idx_vec is array (0 to NT-1) of natural range 0 to TN-1;
  type tag_vec is array (0 to NT-1) of std_logic_vector(TW-1 downto 0);

  -- one TAGE entry.
  -- a lookup only ever cares about the one entry its index lands on in
  -- each table, so that entry gets read out first (from the
  -- generic_registers or the LUTRAM, whichever one's on), and look() and
  -- pick() only ever see these.
  -- they don't have to know where it came from. love that.
  type ent_t is record
    v   : std_logic;
    tag : std_logic_vector(TW-1 downto 0);
    ctr : std_logic_vector(2 downto 0);
    u   : std_logic_vector(1 downto 0);
  end record;
  type ent_vec is array (0 to NT-1) of ent_t;
  constant ENT_W : positive := TW + 3 + 2; -- what goes in the LUTRAM (v stays in flops)

  -- everything one lookup finds.
  -- predict and update use the same function, so the update side never
  -- has to be told what fetch saw. it just looks again.
  type look_t is record
    bidx, cidx : natural;
    idx : idx_vec;
    tg : tag_vec;
    hit : std_logic_vector(0 to NT-1);
    prov, alt : integer range -1 to NT-1; -- -1 means the bimodal base
    prov_pred, alt_pred : std_logic;
    bim_pred, tage_pred : std_logic;
    use_tage, final : std_logic;
  end record;

  -- to_integer, but it won't blow up on metavalues (reset transients)
  function toi(v : std_logic_vector) return natural is
  begin
    if is_x(v) then return 0; end if;
    return to_integer(unsigned(v));
  end function;

  -- 2 bit hysteresis counter.
  -- 00 strong NT, 01 weak NT, 10 weak T, 11 strong T.
  function sat2(c : std_logic_vector(1 downto 0); t : std_logic) return std_logic_vector is
  begin
    if t = '1' and c /= "11" then return std_logic_vector(unsigned(c) + 1); end if;
    if t = '0' and c /= "00" then return std_logic_vector(unsigned(c) - 1); end if;
    return c;
  end function;

  -- 3 bit TAGE counter, taken when the top bit's set.
  function sat3(c : std_logic_vector(2 downto 0); t : std_logic) return std_logic_vector is
  begin
    if t = '1' and c /= "111" then return std_logic_vector(unsigned(c) + 1); end if;
    if t = '0' and c /= "000" then return std_logic_vector(unsigned(c) - 1); end if;
    return c;
  end function;

  -- xor-fold a chunk of history down to n bits.
  -- bit k just lands on k mod n, and everything that lands on the
  -- same spot gets xor'd together.
  function fold(h : std_logic_vector; n : positive) return std_logic_vector is
    variable r : std_logic_vector(n-1 downto 0) := (others => '0');
  begin
    for k in 0 to h'length-1 loop
      r(k mod n) := r(k mod n) xor h(h'low + k);
    end loop;
    return r;
  end function;

  -- where a lookup lands.
  -- the bimodal / chooser index, plus the index and tag for each table.
  -- look() fills in the rest of look_t later.
  function where(pc : std_logic_vector(31 downto 0); ghr : std_logic_vector(GH-1 downto 0))
                 return look_t is
    variable r : look_t;
    variable h : std_logic_vector(GH-1 downto 0);
  begin
    r.bidx := toi(pc(BB+1 downto 2));
    r.cidx := toi(pc(CB+1 downto 2));
    for i in 0 to NT-1 loop
      h := ghr;
      r.idx(i) := toi(pc(TB+1 downto 2) xor fold(h(HL(i)-1 downto 0), TB));
      r.tg(i)  := pc(TW+1 downto 2) xor fold(h(HL(i)-1 downto 0), TW)
                  xor (fold(h(HL(i)-1 downto 0), TW-1) & '0');
    end loop;
    return r;
  end function;

  -- the actual lookup.
  -- the tables are stored xor "10", that way the all zero reset from
  -- generic_register lands on "weakly taken" / "weakly prefer TAGE"
  -- for free.
  function look(w : look_t; bim, ch : c2_arr; e : ent_vec) return look_t is
    variable r    : look_t := w;
    variable c    : std_logic_vector(2 downto 0);
  begin
    r.bim_pred := not bim(r.bidx)(1);
    r.use_tage := not ch(r.cidx)(1);

    -- check each table for a hit
    for i in 0 to NT-1 loop
      if e(i).v = '1' and e(i).tag = r.tg(i) then
        r.hit(i) := '1';
      else
        r.hit(i) := '0';
      end if;
    end loop;

    -- provider = the longest hit, alt = the next longest (or bimodal
    -- if there isn't one)
    r.prov := -1;
    r.alt  := -1;
    for i in 0 to NT-1 loop
      if r.hit(i) = '1' then
        r.alt  := r.prov;
        r.prov := i;
      end if;
    end loop;

    if r.alt >= 0 then
      r.alt_pred := e(r.alt).ctr(2);
    else
      r.alt_pred := r.bim_pred;
    end if;

    if r.prov >= 0 then
      c := e(r.prov).ctr;
      r.prov_pred := c(2);
      -- a freshly allocated entry (weak counter, not useful yet) hasn't
      -- earned anything yet, so trust alt instead.
      -- standard TAGE trick.
      if (c = "011" or c = "100") and e(r.prov).u = "00" then
        r.tage_pred := r.alt_pred;
      else
        r.tage_pred := r.prov_pred;
      end if;
    else
      r.prov_pred := r.bim_pred;
      r.tage_pred := r.bim_pred;
    end if;

    case MODE is
      when 1      => r.final := r.bim_pred;
      when 2      => r.final := r.tage_pred;
      when others =>
        if r.use_tage = '1' then r.final := r.tage_pred; else r.final := r.bim_pred; end if;
    end case;
    return r;
  end function;

  -- first longer table with a free slot (invalid or useless), or -1
  -- if they're all taken.
  function pick(lk : look_t; e : ent_vec) return integer is
  begin
    for j in 0 to NT-1 loop
      if j > lk.prov and (e(j).v = '0' or e(j).u = "00") then
        return j;
      end if;
    end loop;
    return -1;
  end function;

  signal ghr, ghr_next : std_logic_vector(GH-1 downto 0);
  signal bim  : c2_arr(0 to 2**BB-1);
  signal ch   : c2_arr(0 to 2**CB-1);
  signal tv   : v_tab;
  signal ttag : tag_tab;
  signal tctr : ctr_tab;
  signal tu   : u_tab;
  signal pw, uw : look_t;  -- where predict / update land
  signal pe, ue : ent_vec; -- the entries they land on
  signal pl, ul : look_t; -- predict lookup, update lookup

  -- the LUTRAM (fpga/dpram.vhdl).
  -- it's a component and not entity work.dpram on purpose: with
  -- LUTRAM = false nothing ever has to go find it. src stays on the
  -- class's no process rules, and the RAM's process lives over in fpga/.
  component dpram is
    generic (AW : positive; DW : positive);
    port (clk : in  std_logic;
          we  : in  std_logic;
          a   : in  std_logic_vector(AW-1 downto 0);  -- write + read here
          d   : in  std_logic_vector(DW-1 downto 0);
          qa  : out std_logic_vector(DW-1 downto 0);
          b   : in  std_logic_vector(AW-1 downto 0);  -- read only
          qb  : out std_logic_vector(DW-1 downto 0));
  end component;
  signal t_miss, ch_upd, decay : std_logic;
  signal alloc : integer range -1 to NT-1;
  -- let's do it.
begin
  assert HL(NT-1) <= GH report "bpred: longest history is longer than the GHR" severity failure;

  ------------------------------------------------------- global history
  -- repair wins over a shift.
  -- the shift is from the wrong path anyway, who cares.
  ghr_next <= r_ghr when r_valid = '1' else ghr(GH-2 downto 0) & pl.final;
  ghr_reg : entity work.zreg
    generic map (WIDTH => GH)
    port map (clk => clk, rst => rst, en => r_valid or p_shift, d => ghr_next, q => ghr);
  p_ghr <= ghr;

  ------------------------------------------------------- lookups
  pw <= where(p_pc, ghr);
  uw <= where(u_pc, u_ghr); -- with the history it was predicted with
  pl <= look(pw, bim, ch, pe);
  ul <= look(uw, bim, ch, ue);
  p_taken <= pl.final;

  ------------------------------------------------------- what the update does
  t_miss <= u_valid and (ul.tage_pred xor u_taken);
  ch_upd <= u_valid and (ul.tage_pred xor ul.bim_pred);
  -- TAGE missed, so grab a slot in a longer table.
  -- if none of them are free, age the longer tables' useful bits so
  -- one frees up eventually.
  alloc  <= pick(ul, ue) when t_miss = '1' else -1;
  decay  <= '1' when t_miss = '1' and pick(ul, ue) = -1 and ul.prov < NT-1 else '0';

  ------------------------------------------------------- hysteresis (bimodal)
  -- always trained, no matter what.
  -- it's one side of the tournament AND TAGE's base.
  bim_g : for e in 0 to 2**BB-1 generate
    signal en : std_logic;
  begin
    en <= '1' when u_valid = '1' and ul.bidx = e else '0';
    r : entity work.zreg
      generic map (WIDTH => 2)
      port map (clk => clk, rst => rst, en => en,
                d => sat2(bim(e) xor "10", u_taken) xor "10", q => bim(e));
  end generate;

  ------------------------------------------------------- chooser state machines
  -- counts up toward "use TAGE" when TAGE was the right one.
  ch_g : for e in 0 to 2**CB-1 generate
    signal en : std_logic;
  begin
    en <= '1' when ch_upd = '1' and ul.cidx = e else '0';
    r : entity work.zreg
      generic map (WIDTH => 2)
      port map (clk => clk, rst => rst, en => en,
                d => sat2(ch(e) xor "10", not (ul.tage_pred xor u_taken)) xor "10", q => ch(e));
  end generate;

  ------------------------------------------------------- TAGE tagged tables
  tab_g : for i in 0 to NT-1 generate
    -- the valid bits are generic_registers either way, 'cause reset has
    -- to clear them all at once.
    -- and with v = 0 nobody ever looks at the rest of the entry. no hit
    -- without v, and pick() takes v = 0 as free before it even looks
    -- at u. so whatever junk is left in a LUTRAM from before a reset
    -- can't leak out.
    -- that's what makes the LUTRAM version cycle exact.
    v_g : for e in 0 to TN-1 generate
      signal is_alloc : std_logic;
    begin
      is_alloc <= '1' when u_valid = '1' and ul.idx(i) = e and alloc = i else '0';
      v_r : entity work.zreg
        generic map (WIDTH => 1)
        port map (clk => clk, rst => rst, en => is_alloc, d(0) => '1', q(0) => tv(i, e));
    end generate;

    ---------------------------------------------- tag/ctr/u in generic_registers
    ff_g : if not LUTRAM generate
      pe(i) <= (v => tv(i, pw.idx(i)), tag => ttag(i, pw.idx(i)),
                ctr => tctr(i, pw.idx(i)), u => tu(i, pw.idx(i)));
      ue(i) <= (v => tv(i, uw.idx(i)), tag => ttag(i, uw.idx(i)),
                ctr => tctr(i, uw.idx(i)), u => tu(i, uw.idx(i)));

      ent_g : for e in 0 to TN-1 generate
        signal here, is_prov, is_alloc, is_decay, u_move : std_logic;
        signal c_d : std_logic_vector(2 downto 0);
        signal u_d : std_logic_vector(1 downto 0);
      begin
        here     <= '1' when u_valid = '1' and ul.idx(i) = e else '0';
        is_prov  <= '1' when here = '1' and ul.prov = i else '0';
        is_alloc <= '1' when here = '1' and alloc = i else '0';
        is_decay <= '1' when here = '1' and decay = '1' and i > ul.prov else '0';
        -- useful bits only care when provider and alt disagreed
        u_move   <= is_prov and (ul.prov_pred xor ul.alt_pred);

        t_r : entity work.zreg
          generic map (WIDTH => TW)
          port map (clk => clk, rst => rst, en => is_alloc, d => ul.tg(i), q => ttag(i, e));

        -- new entries start out weak, in whatever direction actually
        -- happened
        c_d <= "100" when is_alloc = '1' and u_taken = '1' else
               "011" when is_alloc = '1' else
               sat3(tctr(i, e), u_taken);
        c_r : entity work.zreg
          generic map (WIDTH => 3)
          port map (clk => clk, rst => rst, en => is_alloc or is_prov, d => c_d, q => tctr(i, e));

        u_d <= "00" when is_alloc = '1' else
               std_logic_vector(unsigned(tu(i, e)) - 1) when is_decay = '1' and tu(i, e) /= "00" else
               tu(i, e) when is_decay = '1' else
               std_logic_vector(unsigned(tu(i, e)) + 1) when (ul.prov_pred xnor u_taken) = '1' and tu(i, e) /= "11" else
               std_logic_vector(unsigned(tu(i, e)) - 1) when (ul.prov_pred xor u_taken) = '1' and tu(i, e) /= "00" else
               tu(i, e);
        u_r : entity work.zreg
          generic map (WIDTH => 2)
          port map (clk => clk, rst => rst, en => is_alloc or is_decay or u_move, d => u_d, q => tu(i, e));
      end generate;
    end generate;

    ---------------------------------------------- tag/ctr/u in a LUTRAM
    -- every write to table i lands on ul.idx(i), the same entry the
    -- update lookup reads. so the whole table can be one dual port LUTRAM.
    -- port a reads and writes at the update index, port b only reads,
    -- at the predict index.
    -- async reads, write on the edge, exactly like the generic_registers.
    -- the update math is the same as ent_g's, it's just done once for
    -- the one entry instead of once per entry.
    -- that's the whole trick. 128 copies of it was a LOT of LUTs, lol.
    ram_g : if LUTRAM generate
      signal is_prov, is_alloc, is_decay, u_move, c_we, u_we : std_logic;
      signal c_d : std_logic_vector(2 downto 0);
      signal u_d : std_logic_vector(1 downto 0);
      signal ua, pa : std_logic_vector(TB-1 downto 0);
      signal wd, qa, qb : std_logic_vector(ENT_W-1 downto 0);
      signal w_tag : std_logic_vector(TW-1 downto 0);
      signal w_ctr : std_logic_vector(2 downto 0);
      signal w_u   : std_logic_vector(1 downto 0);
    begin
      ua <= std_logic_vector(to_unsigned(uw.idx(i), TB));
      pa <= std_logic_vector(to_unsigned(pw.idx(i), TB));
      tab : dpram
        generic map (AW => TB, DW => ENT_W)
        port map (clk => clk, we => is_alloc or c_we or u_we, a => ua, d => wd, qa => qa, b => pa, qb => qb);
      ue(i) <= (v => tv(i, uw.idx(i)), tag => qa(ENT_W-1 downto 5), ctr => qa(4 downto 2), u => qa(1 downto 0));
      pe(i) <= (v => tv(i, pw.idx(i)), tag => qb(ENT_W-1 downto 5), ctr => qb(4 downto 2), u => qb(1 downto 0));

      is_prov  <= '1' when u_valid = '1' and ul.prov = i else '0';
      is_alloc <= '1' when u_valid = '1' and alloc = i else '0';
      is_decay <= '1' when u_valid = '1' and decay = '1' and i > ul.prov else '0';
      u_move   <= is_prov and (ul.prov_pred xor ul.alt_pred);
      c_we     <= is_alloc or is_prov;
      u_we     <= is_alloc or is_decay or u_move;

      c_d <= "100" when is_alloc = '1' and u_taken = '1' else
             "011" when is_alloc = '1' else
             sat3(ue(i).ctr, u_taken);
      u_d <= "00" when is_alloc = '1' else
             std_logic_vector(unsigned(ue(i).u) - 1) when is_decay = '1' and ue(i).u /= "00" else
             ue(i).u when is_decay = '1' else
             std_logic_vector(unsigned(ue(i).u) + 1) when (ul.prov_pred xnor u_taken) = '1' and ue(i).u /= "11" else
             std_logic_vector(unsigned(ue(i).u) - 1) when (ul.prov_pred xor u_taken) = '1' and ue(i).u /= "00" else
             ue(i).u;
      -- it's one write for the whole entry, so any field that isn't
      -- moving this time just goes back in the way it came out of port a.
      w_tag <= ul.tg(i) when is_alloc = '1' else ue(i).tag;
      w_ctr <= c_d when c_we = '1' else ue(i).ctr;
      w_u   <= u_d when u_we = '1' else ue(i).u;
      wd    <= w_tag & w_ctr & w_u;
    end generate;
  end generate;
-- and hopefully that does it!
end architecture rtl;
