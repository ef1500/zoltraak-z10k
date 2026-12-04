-- Heavy ALU
-- Designed by Christopher J. Cole
-- Designed for heavy operations, namely multiplication and carryless
-- multiplication.
-- CLMUL is highly important for newer hashes, which rely on VPCLMULQDQ,
-- such as chainhash and polyxor. Hayahash also uses clmuls.
-- ARM has PMULL for this sorta stuff but it's on the cryptocores.
-- I'd like my own core to have the capability to do the heavy operations
-- through what I call the Heavy ALU.
-- Zbc uses 0000101, M uses funct7 0000001
-- Opcodes
-- funct7(2) funct(3)          op
-- 0         000/001/010/011   mul/mulh/mulhsu/mulhu
-- 1         001/011/010       clmul/clmulh/clmulr
-- and what's great here is that when I eventually scale the ALUs up
-- for SIMD, it's nothing but a walk in the park 'cause it's all generics.
-- If I ever wanted to do division (I already have a divunit but it's kinda
-- crappy and I ain't proud of it), I'll make SRT division or invent a fast
-- version. 
-- I had already considered using karatsuba clmuls but at 64 bits it'd bite
-- me. I'll have to work out a hybrid.
-- The whole HALU
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity halu32 is
  generic (
    -- use the FPGA's multipliers (DSP48s)?
    DSP_MUL : boolean := false
  );
  port (
    a      : in  std_logic_vector(31 downto 0);
    b      : in  std_logic_vector(31 downto 0);
    op     : in  std_logic_vector(3 downto 0);
    result : out std_logic_vector(31 downto 0);
    zero   : out std_logic);
end entity halu32;

architecture rtl of halu32 is
  constant ZERO32 : std_logic_vector(31 downto 0) := (others => '0');

  -- the multiply unit. one tree does all four, halu just tells it
  -- which of a and b are signed.
  signal mull, mulh : std_logic_vector(31 downto 0);
  signal a_sgn, b_sgn : std_logic;

  -- and the carryless multiply unit!
  signal clmull: std_logic_vector(31 downto 0);
  signal clmulh: std_logic_vector(31 downto 0);
  signal clmulr: std_logic_vector(31 downto 0);
  signal result_i : std_logic_vector(31 downto 0);

begin

    -- add the clmul unit
    -- maybe a karatsuba unit when I get around to it.
    clmulu : entity work.kclmul
        generic map (SIZE => 32)
        port map(a => a, b => b, clmull => clmull, clmulh => clmulh, clmulr => clmulr);
    
    -- the multiply unit!
    -- booth recoding, wallace tree reduction, dadda maybe later.
    -- lynch swartzlander adder on the end to keep it fast on the FPGA.
    -- mulh is signed x signed, mulhsu is signed x unsigned, mulhu is
    -- unsigned x unsigned. mul doesn't care.
    a_sgn <= '1' when op = "0001" or op = "0010" else '0';
    b_sgn <= '1' when op = "0001" else '0';
    mul_g : if not DSP_MUL generate
        mulu : entity work.lsmul
            generic map (SIZE => 32)
            port map(a => a, b => b, a_sgn => a_sgn, b_sgn => b_sgn, mull => mull, mulh => mulh);
    else generate
        -- the DSP way. same trick as lsmul: one extra bit on each side
        -- (sign or 0), then it's always a signed 33 x 33. vivado turns
        -- the "*" into a few DSP48s all by itself, ez.
        signal xa, xb : signed(32 downto 0);
        signal p : signed(65 downto 0);
        attribute use_dsp : string;
        attribute use_dsp of p : signal is "yes";
    begin
        xa <= signed(std_logic_vector'((a_sgn and a(31)) & a));
        xb <= signed(std_logic_vector'((b_sgn and b(31)) & b));
        p  <= xa * xb;
        mull <= std_logic_vector(p(31 downto 0));
        mulh <= std_logic_vector(p(63 downto 32));
    end generate mul_g;

    with op select result_i <=
        mull   when "0000",
        mulh   when "0001" | "0010" | "0011",
        clmull when "1001",
        clmulh when "1011",
        clmulr when "1010",
        ZERO32 when others;
    
    -- result
    result <= result_i;

    zero <= '1' when result_i = ZERO32 else '0';

end architecture rtl;
