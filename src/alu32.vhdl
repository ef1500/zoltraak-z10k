-- My RV32I ALU.
-- This started as CENG 325 Project 1, and the entity is still the
-- assignment's. The assignment text lives in course/ceng325.
--
-- op = funct7(5) & funct3, so it decodes straight off an R-type:
--   0000 add   1000 sub   0001 sll   0010 slt   0011 sltu
--   0100 xor   0101 srl   1101 sra   0110 or    0111 and
-- zero is 1 whenever the result is all zeros. Shifts only look at
-- b(4 downto 0).
library ieee;
use ieee.std_logic_1164.all;

entity generic_mux2 is
  generic (
    WIDTH : positive := 8 -- Make it generic. No nonsense.
  );
  port (
    sel    : in  std_logic;
    d0, d1 : in  std_logic_vector(WIDTH - 1 downto 0);
    y      : out std_logic_vector(WIDTH - 1 downto 0)
  );
end entity generic_mux2;

architecture behavioral of generic_mux2 is
begin
  y <= d1 when sel = '1' else d0; -- ez!
end architecture behavioral;

-- bs32f (Shifter)
library ieee;

use ieee.std_logic_1164.all;

entity bs32f is
  port (
    aval       : in  std_logic_vector(31 downto 0);
    shiftval   : in  std_logic_vector(4 downto 0);

    left_zero : out std_logic_vector(31 downto 0);
    left_sign : out std_logic_vector(31 downto 0);
    right_zero : out std_logic_vector(31 downto 0);
    right_sign : out std_logic_vector(31 downto 0)
  );
end entity bs32f;


architecture structural of bs32f is

  type stage_array is array (0 to 5) of
    std_logic_vector(31 downto 0);

  signal lz_stage : stage_array;
  signal ls_stage : stage_array;
  signal rz_stage : stage_array;
  signal rs_stage : stage_array;

  signal lz_shift : stage_array;
  signal ls_shift : stage_array;
  signal rz_shift : stage_array;
  signal rs_shift : stage_array;

begin

  lz_stage(0) <= aval;
  ls_stage(0) <= aval;
  rz_stage(0) <= aval;
  rs_stage(0) <= aval;

  gen_stages : for stage in 0 to 4 generate

    constant SHIFT : positive := 2 ** stage;

  begin

    lz_shift(stage)(31 downto SHIFT)
      <= lz_stage(stage)(31 - SHIFT downto 0);

    lz_shift(stage)(SHIFT - 1 downto 0)
      <= (others => '0');

    ls_shift(stage)(31 downto SHIFT)
      <= ls_stage(stage)(31 - SHIFT downto 0);

    ls_shift(stage)(SHIFT - 1 downto 0)
      <= (others => aval(31));

    rz_shift(stage)(31 downto 32 - SHIFT)
      <= (others => '0');

    rz_shift(stage)(31 - SHIFT downto 0)
      <= rz_stage(stage)(31 downto SHIFT);

    rs_shift(stage)(31 downto 32 - SHIFT)
      <= (others => aval(31));

    rs_shift(stage)(31 - SHIFT downto 0)
      <= rs_stage(stage)(31 downto SHIFT);


    lz_mux : entity work.generic_mux2
      generic map (
        WIDTH => 32
      )
      port map (
        sel => shiftval(stage),
        d0  => lz_stage(stage),
        d1  => lz_shift(stage),
        y   => lz_stage(stage + 1)
      );


    ls_mux : entity work.generic_mux2
      generic map (
        WIDTH => 32
      )
      port map (
        sel => shiftval(stage),
        d0  => ls_stage(stage),
        d1  => ls_shift(stage),
        y   => ls_stage(stage + 1)
      );


    rz_mux : entity work.generic_mux2
      generic map (
        WIDTH => 32
      )
      port map (
        sel => shiftval(stage),
        d0  => rz_stage(stage),
        d1  => rz_shift(stage),
        y   => rz_stage(stage + 1)
      );


    rs_mux : entity work.generic_mux2
      generic map (
        WIDTH => 32
      )
      port map (
        sel => shiftval(stage),
        d0  => rs_stage(stage),
        d1  => rs_shift(stage),
        y   => rs_stage(stage + 1)
      );

  end generate gen_stages;

  left_zero  <= lz_stage(5);
  left_sign  <= ls_stage(5);
  right_zero <= rz_stage(5);
  right_sign <= rs_stage(5);

end architecture structural;

-- Generic CLA Adder
-- I love ALUs!

library ieee;
use ieee.std_logic_1164.all;

entity cla_adder is
    generic (
        WIDTH : positive := 32 -- Size
    );
    port (
        A : in  std_logic_vector(WIDTH - 1 downto 0);
        B : in  std_logic_vector(WIDTH - 1 downto 0);
        Cin : in  std_logic; -- Carry In
        Sum : out std_logic_vector(WIDTH - 1 downto 0)
    );
end entity cla_adder;

-- This is just the adder. In the ALU impl, the subtraction is properly implemented.
architecture structural of cla_adder is

    -- Use an array to carry the Propagate and generates.
    type slv_array_t is array (natural range <>) of std_logic_vector(WIDTH - 1 downto 0);

    signal P : slv_array_t(0 to WIDTH);
    signal G : slv_array_t(0 to WIDTH);

    -- Carry into each bit.
    signal C : std_logic_vector(WIDTH downto 0);

    -- HAVE to use function here. I couldn't do it any other way.
    function num_stages(w : positive) return positive is
        variable n : positive := 1;
    begin
        while 2 ** n < w loop
            n := n + 1;
        end loop;
        return n;
    end function num_stages;

    constant STAGES : positive := num_stages(WIDTH);

begin

    -- Carry propagate/generate
    gen_bit_pg : for i in 0 to WIDTH - 1 generate
    begin
        P(0)(i) <= A(i) xor B(i);
        G(0)(i) <= A(i) and B(i);
    end generate gen_bit_pg;

    -- Generate the staging iterations for CLA addition.
    -- Ezpz
    gen_stages : for s in 1 to STAGES generate
    begin

        gen_bits : for i in 0 to WIDTH - 1 generate

            -- This bit has a previous group far enough away to combine.
            gen_combine : if i >= 2 ** (s - 1) generate
            begin

                P(s)(i) <= P(s - 1)(i) and
                           P(s - 1)(i - 2 ** (s - 1));

                G(s)(i) <= G(s - 1)(i) or
                           (P(s - 1)(i) and
                            G(s - 1)(i - 2 ** (s - 1)));

            end generate gen_combine;


            -- Not enough bits exist to form a larger group, so just
            -- propagate the previous stage.
            gen_copy : if i < 2 ** (s - 1) generate
            begin

                P(s)(i) <= P(s - 1)(i);
                G(s)(i) <= G(s - 1)(i);

            end generate gen_copy;

        end generate gen_bits;

    end generate gen_stages;

    -- Generate a carry.
    C(0) <= Cin;

    gen_carry : for i in 0 to WIDTH - 1 generate
    begin
        C(i + 1) <= G(STAGES)(i) or (P(STAGES)(i) and Cin);
    end generate gen_carry;

    -- Summation.

    gen_sum : for i in 0 to WIDTH - 1 generate
    begin
        Sum(i) <= P(0)(i) xor C(i);
    end generate gen_sum;

end architecture structural;

-- cmp32f comparator
library ieee;

use ieee.std_logic_1164.all;

entity cmp32f is
    port (
        a : in  std_logic_vector(31 downto 0);
        b : in  std_logic_vector(31 downto 0);

        signed_lt : out std_logic;
        unsigned_lt : out std_logic
    );
end entity cmp32f;


architecture structural of cmp32f is

    type bit_array is array (0 to 31) of std_logic;
    type stage_array is array (0 to 5) of bit_array;

    signal eq : stage_array;
    signal lt : stage_array;

    signal signed_lower_lt : std_logic;

begin

    gen_bit_compare : for i in 0 to 31 generate
    begin

        eq(0)(i) <= not (a(i) xor b(i));

        lt(0)(i) <= (not a(i)) and b(i);

    end generate gen_bit_compare;

    -- Prefix cmp
    gen_prefix_stage : for s in 1 to 5 generate

        gen_prefix_bit : for i in 0 to 31 generate

            gen_combine : if i >= 2 ** (s - 1) generate
            begin

                eq(s)(i) <=
                    eq(s - 1)(i) and
                    eq(s - 1)(i - 2 ** (s - 1));

                lt(s)(i) <=
                    lt(s - 1)(i) or
                    (
                        eq(s - 1)(i) and
                        lt(s - 1)(i - 2 ** (s - 1))
                    );

            end generate gen_combine;


            gen_copy : if i < 2 ** (s - 1) generate
            begin

                eq(s)(i) <= eq(s - 1)(i);
                lt(s)(i) <= lt(s - 1)(i);

            end generate gen_copy;

        end generate gen_prefix_bit;

    end generate gen_prefix_stage;

    -- Unsigned
    unsigned_lt <= lt(5)(31);

    -- Mag cmp
    signed_lower_lt <= lt(5)(30);

    signed_lt <=
        (a(31) and not b(31)) or
        (
            not (a(31) xor b(31))
            and signed_lower_lt
        );

end architecture structural;

-- The whole ALU
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity alu32 is
  port (
    a      : in  std_logic_vector(31 downto 0);
    b      : in  std_logic_vector(31 downto 0);
    op     : in  std_logic_vector(3 downto 0);
    result : out std_logic_vector(31 downto 0);
    zero   : out std_logic);
end entity alu32;

architecture rtl of alu32 is
  constant ZERO32 : std_logic_vector(31 downto 0) := (others => '0');

  -- One signal per operation keeps the dispatch a clean selected
  -- assignment. AND is done for you as a worked example; declare the
  -- rest as you implement them.

  -- ISA: 0000 ADD
  --      0001 SLL  Shift left by b (4 downto 0), filling with zero
  -- (Naiive magnitude comparison operations)
  --      0010 SLT  1 when a < b two's complement signed values, else 0
  --      0011 SLTU 1 when a < b as unsigned values, else 0
  --      0100 XOR
  --      0101 SRL a shifted right by B (4 downto 0), zero fill
  --      1101 SRA a shifted right by b (4 downto 0) sign fill
  --      0110 OR
  --      0111 AND
  --      1000 SUB

  -- We will need a barrel shifter. This relies on a register primitive
  -- And a mux primitive.

  -- We will also mux everything coming out of the ALU at the end,
  -- Rather than the beginning to keep things fast.
  -- I also made a CLA adder.

  signal and_r : std_logic_vector(31 downto 0);
  signal sub_r : std_logic_vector(31 downto 0);
  signal add_r : std_logic_vector(31 downto 0);
  signal sll_r : std_logic_vector(31 downto 0);
  signal slt_r : std_logic_vector(31 downto 0);
  signal sltu_r: std_logic_vector(31 downto 0);
  signal xor_r : std_logic_vector(31 downto 0);
  signal srl_r : std_logic_vector(31 downto 0);
  signal sra_r: std_logic_vector(31 downto 0);
  signal or_r: std_logic_vector(31 downto 0);

  -- Barrel shifter's unused left/sign output (we only need logical left).
  signal bs_left_sign : std_logic_vector(31 downto 0);

  -- Comparator flags, expanded into 0/1 result words below.
  signal signed_lt_bit   : std_logic;
  signal unsigned_lt_bit : std_logic;

  signal result_i : std_logic_vector(31 downto 0);
begin
  -- worked example: bitwise AND
  and_r <= a and b;

  -- Logic ops that are one gate wide.
  xor_r <= a xor b;
  or_r  <= a or b;

  -- Arithmetic: CLA adder does a+b directly, and a-b via a + (not b) + 1
  -- (two's complement subtraction).
  add_adder : entity work.cla_adder
    generic map (WIDTH => 32)
    port map (A => a, B => b, Cin => '0', Sum => add_r);

  sub_adder : entity work.cla_adder
    generic map (WIDTH => 32)
    port map (A => a, B => not b, Cin => '1', Sum => sub_r);

  -- Shifts: the barrel shifter takes only the low 5 bits of b, so the
  -- upper 27 bits are naturally ignored.
  shifter : entity work.bs32f
    port map (
      aval       => a,
      shiftval   => b(4 downto 0),
      left_zero  => sll_r,
      left_sign  => bs_left_sign,
      right_zero => srl_r,
      right_sign => sra_r);

  -- Comparisons: the comparator produces single-bit flags; expand each
  -- into a 32-bit word that is all zero except bit 0.
  comparator : entity work.cmp32f
    port map (
      a           => a,
      b           => b,
      signed_lt   => signed_lt_bit,
      unsigned_lt => unsigned_lt_bit);

  slt_r  <= (0 => signed_lt_bit,   others => '0');
  sltu_r <= (0 => unsigned_lt_bit, others => '0');

  -- Result dispatch: extend this selected assignment as you implement
  -- each operation. Do not turn it into a process.
  with op select result_i <=
    add_r  when "0000",
    sub_r  when "1000",
    sll_r  when "0001",
    slt_r  when "0010",
    sltu_r when "0011",
    xor_r  when "0100",
    srl_r  when "0101",
    sra_r  when "1101",
    or_r   when "0110",
    and_r  when "0111",
    ZERO32 when others;
  result <= result_i;

  -- Flag. The zero flag below is already correct once result_i is correct.
  zero <= '1' when result_i = ZERO32 else '0';
end architecture rtl;
