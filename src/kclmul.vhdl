-- My Xorpressing Carryless Multiply Unit.
-- After making the out of order core, I feel very confident
-- Trying my hand at this one. If OoO could be done by myself
-- Anything can be done by myself, lol.

-- My initial idea was to use a xorpresser, which took in four
-- inputs, and outputted two, then made a dadda lookin triangle
-- I planned to implement Karatsuba-style clmulling, but I actually
-- found that karatsuba would probably hurt me at 64 bit depth. So I'm
-- sticking to my own custom design.

-- Here we go!
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity kclmul is
    generic (
        SIZE : positive := 32 -- 32 bits here.
    );
    port 
    (
        a : in std_logic_vector(SIZE-1 downto 0);    -- a in
        b : in std_logic_vector(SIZE-1 downto 0);    -- b in
        clmull : out std_logic_vector(SIZE-1 downto 0); -- clmul lo
        clmulh : out std_logic_vector(SIZE-1 downto 0); -- clmul hi
        clmulr : out std_logic_vector(SIZE-1 downto 0)  -- clmul reversed
    );
end entity kclmul;

architecture rtl of kclmul is
    -- Full 2*size product
    -- signal prod : std_logic_vector(2*SIZE-1 downto 0);
    subtype word is std_logic_vector(SIZE-1 downto 0);
    -- I'm gonna try to keep this generic so when I implement SIMD,
    -- I don't have to rework at least this portion of the ALU, it's
    -- all ready generic.
    -- Love that !
    -- reverse logic: r_i = x(SIZE-1-i)
    -- simple enough.
    function reverse(k : word) return word is
        variable r: word;
    begin
        for i in 0 to SIZE-1 loop
            r(i) := k(SIZE-1-i);
        end loop;
    return r;
    end function;

    -- xorpresser!
    -- take in 4 values
    -- say you got 
    -- 0110
    --x0011
    -- you gotta do
    --    0110
    --   0110
    --  0110
    -- I was daydreaming in class and thought of a better way
    -- just box it all up in groups of four, make a wallace tree
    -- or something.
    function xorpress(v : std_logic_vector) return std_logic is
        constant LEN : natural := v'length;
        alias w : std_logic_vector(LEN-1 downto 0) is v;
        constant MID : natural := LEN/2;
    begin
        if LEN = 1 then
            return w(0);
            else
            return xorpress(w(LEN-1 downto MID)) xor xorpress(w(MID-1 downto 0));
        end if;
    end function;

    -- ancillary signals and stuff
    signal rvsel : std_logic;
    signal xi, yi : word;
    signal lo : word;
    signal lorev : word;
    signal res : word;
    -- let's do it.
begin
    -- prod <= (others => '0');
    xi <= reverse(a);
    yi <= reverse(b);

    -- do a lil xorpressing (hihalf)
    cols: for kk in 0 to SIZE-1 generate
        signal temp : std_logic_vector(kk downto 0);
    begin
        temps: for ii in 0 to kk generate
            temp(ii) <= xi(ii) and yi(kk-ii);
        end generate;
        lo(kk) <= xorpress(temp);
    end generate;
    -- lowhalf
    lowcols: for kk in 0 to SIZE-1 generate
        signal temp : std_logic_vector(kk downto 0);
    begin
        temps: for ii in 0 to kk generate
            temp(ii) <= a(ii) and b(kk-ii);
        end generate;
        clmull(kk) <= xorpress(temp);
    end generate;

    lorev <= reverse(lo);
    clmulr <= lorev;
    clmulh <= '0'&lorev(SIZE-1 downto 1);
-- and hopefully that does it!
end architecture rtl;


