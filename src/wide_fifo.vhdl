-- N-wide FIFO: push up to N entries and pop up to N entries every cycle.
--
-- It's just N generic_FIFOs (banks) dealt out round robin, like dealing
-- cards. tail = the bank the next push lands in, head = the bank holding
-- the oldest entry. Pushes and pops both go round robin, so the banks
-- never differ by more than one entry. That means:
--   * the j-th oldest entry is the head of bank (head + j) mod N
--   * it exists exactly when that bank isn't empty
--   * the j-th push this cycle fits exactly when bank (tail + j) isn't full
--
-- Entry j of wdata/rdata lives in bits (j+1)*BITS-1 downto j*BITS.
-- Callers must only push into room and only pop what's valid (same rules
-- as generic_FIFO, which overwrites when full).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity wide_fifo is
  generic (
    BITS  : positive;
    N     : positive := 3;
    DEPTH : positive := 4  -- per bank, power of two
  );
  port (
    clk, rst : in  std_logic;
    wdata    : in  std_logic_vector(N*BITS-1 downto 0);
    wcount   : in  natural range 0 to N;  -- push the first wcount entries of wdata
    rcount   : in  natural range 0 to N;  -- pop the oldest rcount entries
    rdata    : out std_logic_vector(N*BITS-1 downto 0); -- oldest first
    rvalid   : out std_logic_vector(0 to N-1);  -- j-th oldest exists
    wroom    : out std_logic_vector(0 to N-1)); -- j-th push would fit
end entity wide_fifo;

architecture rtl of wide_fifo is
  constant PW : positive := 4; -- pointer bits, plenty for N <= 16
  type bits_arr is array (0 to N-1) of std_logic_vector(BITS-1 downto 0);
  signal b_wdata, b_rdata : bits_arr;
  signal b_wen, b_ren, b_empty, b_full : std_logic_vector(0 to N-1);
  signal head_q, tail_q : std_logic_vector(PW-1 downto 0);
  signal head, tail : natural range 0 to N-1;

  function ptr(v : std_logic_vector) return natural is
  begin
    if is_x(v) then return 0; end if;
    return to_integer(unsigned(v)) mod N;
  end function;
begin
  head <= ptr(head_q);
  tail <= ptr(tail_q);

  -- both pointers just walk around the banks
  head_r : entity work.zreg
    generic map (WIDTH => PW)
    port map (clk => clk, rst => rst, en => '1',
              d => std_logic_vector(to_unsigned((head + rcount) mod N, PW)), q => head_q);
  tail_r : entity work.zreg
    generic map (WIDTH => PW)
    port map (clk => clk, rst => rst, en => '1',
              d => std_logic_vector(to_unsigned((tail + wcount) mod N, PW)), q => tail_q);

  bank_g : for b in 0 to N-1 generate
    signal jw, jr : natural range 0 to N-1; -- which push / pop this bank is
  begin
    jw <= (b - tail + N) mod N;
    jr <= (b - head + N) mod N;
    b_wen(b)   <= '1' when jw < wcount else '0';
    b_ren(b)   <= '1' when jr < rcount else '0';
    b_wdata(b) <= wdata((jw+1)*BITS-1 downto jw*BITS);

    fifo : entity work.generic_FIFO
      generic map (bits => BITS, depth => DEPTH)
      port map (clk => clk, rst => rst, wdata => b_wdata(b), wen => b_wen(b), ren => b_ren(b),
                rdata => b_rdata(b), empty => b_empty(b), full => b_full(b),
                below_threshold => open);
  end generate;

  out_g : for j in 0 to N-1 generate
    rdata((j+1)*BITS-1 downto j*BITS) <= b_rdata((head + j) mod N);
    rvalid(j) <= not b_empty((head + j) mod N);
    wroom(j)  <= not b_full((tail + j) mod N);
  end generate;
end architecture rtl;
