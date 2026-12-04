-- My register.
-- Every flop in the core is one of these: WIDTH bits, a synchronous
-- reset to zero, and an enable. It's a drop-in for the course kit's
-- generic_register (same generic, same ports, same behavior, starts at
-- zero too), so the core builds without any of the course's files.
library ieee;
use ieee.std_logic_1164.all;

entity zreg is
  generic (
    WIDTH : positive := 32
  );
  port (
    clk : in  std_logic;
    rst : in  std_logic;                            -- sync, clears to 0
    en  : in  std_logic;                            -- load d this edge
    d   : in  std_logic_vector(WIDTH-1 downto 0);
    q   : out std_logic_vector(WIDTH-1 downto 0)
  );
end entity zreg;

architecture rtl of zreg is
  signal r : std_logic_vector(WIDTH-1 downto 0) := (others => '0');
begin
  -- reset wins over enable. no enable, keep what we've got.
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        r <= (others => '0');
      elsif en = '1' then
        r <= d;
      end if;
    end if;
  end process;
  q <= r;
end architecture rtl;
