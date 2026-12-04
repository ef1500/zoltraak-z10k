-- My Return Address Stack.
-- calls push pc+4, rets pop it, and fetch just goes there instead of
-- falling through and waiting around for ra.
-- before this, every ret sat in rename until the lw ra landed, and fetch
-- sat there with it. fib does 287 of those lol.
-- it's circular, so going deeper than DEPTH just loses the oldest ones,
-- and those rets mispredict. no big deal, a station catches it.
-- no repair on a flush either (wrong path calls/rets just mess it up a
-- lil), it's a predictor, it's allowed to be wrong sometimes.

-- Here we go!
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ras is
    generic (
        DB : positive := 4 -- depth bits (16 entries)
    );
    port
    (
        clk, rst  : in  std_logic;
        push      : in  std_logic;                     -- a call left fetch
        push_addr : in  std_logic_vector(31 downto 0); -- its pc+4
        pop       : in  std_logic;                     -- a ret left fetch
        top       : out std_logic_vector(31 downto 0); -- where the next ret goes
        valid     : out std_logic                      -- anything in there at all
    );
end entity ras;

architecture rtl of ras is
    constant N : positive := 2**DB;
    type addr_arr is array (0 to N-1) of std_logic_vector(31 downto 0);

    signal stk : addr_arr;
    signal tos, tos_d : std_logic_vector(DB-1 downto 0); -- points at the top entry
    signal cnt, cnt_d : std_logic_vector(DB downto 0);   -- how many are real, 0 to N
    signal up : std_logic_vector(DB-1 downto 0);         -- where a push goes
    -- let's do it.
begin
    up <= std_logic_vector(unsigned(tos) + 1);

    -- push and pop never happen together: a fetch bundle stops at its
    -- first jump, so there's only ever one.
    tos_d <= up when push = '1' else std_logic_vector(unsigned(tos) - 1);
    cnt_d <= std_logic_vector(unsigned(cnt) + 1) when push = '1' and unsigned(cnt) /= N else
             std_logic_vector(unsigned(cnt) - 1) when pop = '1' and unsigned(cnt) /= 0 else
             cnt;

    tos_r : entity work.zreg
        generic map (WIDTH => DB)
        port map (clk => clk, rst => rst, en => push or pop, d => tos_d, q => tos);
    cnt_r : entity work.zreg
        generic map (WIDTH => DB+1)
        port map (clk => clk, rst => rst, en => push or pop, d => cnt_d, q => cnt);

    slots: for e in 0 to N-1 generate
        signal en : std_logic;
    begin
        en <= '1' when push = '1' and unsigned(up) = e else '0';
        s_r : entity work.zreg
            generic map (WIDTH => 32)
            port map (clk => clk, rst => rst, en => en, d => push_addr, q => stk(e));
    end generate;

    top   <= stk(to_integer(unsigned(tos))) when not is_x(tos) else (others => '0');
    valid <= '0' when unsigned(cnt) = 0 else '1';
-- and hopefully that does it!
end architecture rtl;
