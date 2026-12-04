-- My Lynch-Swartzlander Multiply Unit.
-- Same deal as kclmul, except this time the columns have carries,
-- which makes everything way more annoying lol.
-- The plan, straight off my TODO in halu32:
--   1. booth recoding, radix 4. 32 rows of partial products becomes 17.
--   2. wallace tree. a full adder takes 3 rows in and spits 2 rows out,
--      so nothing ripples anywhere in the tree.
--   3. one lynch swartzlander adder at the very end for the last 2 rows.
-- dadda maybe later. it'd save some adders but wallace is way
-- easier to keep generic.
-- And yep, it's all generic again, so SIMD doesn't make me redo it.

-- Here we go!
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- First the adder, 'cause the multiplier needs it.
-- Lynch and Swartzlander's spanning tree adder (1992):
--   * chop the add into blocks (they used 8 bits)
--   * a sparse tree only works out the carry INTO each block
--   * every block adds itself twice at once, carry in 0 and carry in 1,
--     and the tree's carry just picks which one
-- so the long path is the tree, not a 64 bit ripple. ez.
entity lsadd is
    generic (
        WIDTH : positive := 64; -- how wide
        BLK   : positive := 8   -- bits per block, LS used 8
    );
    port
    (
        a    : in  std_logic_vector(WIDTH-1 downto 0); -- a in
        b    : in  std_logic_vector(WIDTH-1 downto 0); -- b in
        cin  : in  std_logic;                          -- carry in
        sum  : out std_logic_vector(WIDTH-1 downto 0); -- a + b + cin
        cout : out std_logic                           -- carry out
    );
end entity lsadd;

architecture rtl of lsadd is
    -- pad up to a whole number of blocks with zeros.
    -- a zero bit can't make or pass a carry so it's harmless.
    constant NB : positive := (WIDTH + BLK - 1) / BLK; -- blocks
    constant PW : positive := NB * BLK;                -- padded width
    subtype pword is std_logic_vector(PW-1 downto 0);
    subtype bword is std_logic_vector(BLK-1 downto 0);
    subtype bvec  is std_logic_vector(0 to NB-1);      -- one bit per block
    subtype cvec  is std_logic_vector(0 to NB);        -- carry into each block + out the top

    -- block generate: does this block make a carry all by itself?
    -- just a ripple across the block, manchester chain style.
    function blk_gen(g, p : bword) return std_logic is
        variable c : std_logic := '0';
    begin
        for i in 0 to BLK-1 loop
            c := g(i) or (p(i) and c);
        end loop;
        return c;
    end function;

    -- the block's sum for a given carry in. gets called twice per block.
    function blk_sum(g, p : bword; c0 : std_logic) return bword is
        variable c : std_logic := c0;
        variable s : bword;
    begin
        for i in 0 to BLK-1 loop
            s(i) := p(i) xor c;
            c := g(i) or (p(i) and c);
        end loop;
        return s;
    end function;

    -- the spanning tree. kogge stone over the blocks, so log2(NB) levels,
    -- with cin folded into block 0 first.
    -- c(j) = carry into block j, c(NB) = carry out the top.
    function tree(bg, bp : bvec; ci : std_logic) return cvec is
        variable gg : bvec := bg;
        variable pp : bvec := bp;
        variable c  : cvec;
        variable d  : positive := 1;
    begin
        gg(0) := bg(0) or (bp(0) and ci);
        for lvl in 0 to NB loop -- way more levels than it needs, the if stops it
            if d < NB then
                -- top down, so gg(j-d) is still last level's
                for j in NB-1 downto 1 loop
                    if j >= d then
                        gg(j) := gg(j) or (pp(j) and gg(j-d));
                        pp(j) := pp(j) and pp(j-d);
                    end if;
                end loop;
                d := d * 2;
            end if;
        end loop;
        c(0) := ci;
        for j in 1 to NB loop
            c(j) := gg(j-1);
        end loop;
        return c;
    end function;

    signal ap, bpad, g, p, sp : pword;
    signal bg, bpr : bvec;
    signal c : cvec;
begin
    ap   <= std_logic_vector(resize(unsigned(a), PW));
    bpad <= std_logic_vector(resize(unsigned(b), PW));
    g <= ap and bpad;
    p <= ap xor bpad;

    blocks: for j in 0 to NB-1 generate
        signal gj, pj : bword;
    begin
        gj <= g(j*BLK+BLK-1 downto j*BLK);
        pj <= p(j*BLK+BLK-1 downto j*BLK);
        bg(j)  <= blk_gen(gj, pj);
        bpr(j) <= and pj;
        -- carry select: both sums are ready, the tree picks
        sp(j*BLK+BLK-1 downto j*BLK) <= blk_sum(gj, pj, '1') when c(j) = '1' else
                                        blk_sum(gj, pj, '0');
    end generate;

    c <= tree(bg, bpr, cin);
    sum <= sp(WIDTH-1 downto 0);

    -- with padding, the carry out the real top bit lands in sum bit WIDTH
    -- (the padded bit is 0 + 0, so its sum is just the carry).
    cpad: if PW > WIDTH generate
        cout <= sp(WIDTH);
    else generate
        cout <= c(NB);
    end generate;
end architecture rtl;


-- Now the actual multiplier.
-- mull doesn't care about signs at all, the low half is the same either
-- way. mulh does, so halu tells me what a and b are:
--   mul    : don't care
--   mulh   : a signed, b signed
--   mulhsu : a signed, b unsigned
--   mulhu  : both unsigned
-- one tree for all of them: give a and b one extra bit, the sign bit
-- if it's signed or a 0 if it isn't, then it's always a signed multiply.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity lsmul is
    generic (
        SIZE : positive := 32 -- 32 bits here.
    );
    port
    (
        a     : in  std_logic_vector(SIZE-1 downto 0); -- a in
        b     : in  std_logic_vector(SIZE-1 downto 0); -- b in
        a_sgn : in  std_logic;                         -- a is signed (mulh, mulhsu)
        b_sgn : in  std_logic;                         -- b is signed (mulh)
        mull  : out std_logic_vector(SIZE-1 downto 0); -- mul lo
        mulh  : out std_logic_vector(SIZE-1 downto 0)  -- mul hi
    );
end entity lsmul;

architecture rtl of lsmul is
    constant W2  : positive := 2*SIZE;                    -- the full product
    constant AW  : positive := SIZE+1;                    -- a + its sign bit
    constant BW  : positive := SIZE+1 + ((SIZE+1) mod 2); -- b + sign, rounded up to even
    constant ND  : positive := BW/2;                      -- booth digits (17 at 32 bits)
    constant PPW : positive := AW+1;                      -- one partial product, fits 2a
    constant NR  : positive := ND+1;                      -- rows into the tree (18)

    subtype prow is unsigned(W2-1 downto 0);
    type rows_t is array (0 to NR-1) of prow;
    type pair_t is array (0 to 1) of prow;

    -- Sign extension trick.
    -- every partial product is signed, so normally you'd copy its sign bit
    -- all the way up to bit 63. that's a LOT of extra adders.
    -- instead: flip the sign bit, and subtract what that flip added. the
    -- subtracts are all constants, so they add up into one constant
    -- right here at elaboration. free!
    function kconst return prow is
        variable k : prow := (others => '0');
    begin
        for j in 0 to ND-1 loop
            if PPW-1+2*j < W2 then
                k := k - shift_left(to_unsigned(1, W2), PPW-1+2*j);
            end if;
        end loop;
        return k;
    end function;

    -- radix 4 booth: 3 bits of b (overlapping by one) pick -2a, -a, 0, a, 2a.
    --   b2 b1 b0
    --   0  0  0   0
    --   0  0  1   a
    --   0  1  0   a
    --   0  1  1   2a
    --   1  0  0   -2a
    --   1  0  1   -a
    --   1  1  0   -a
    --   1  1  1   0
    -- negative = flip all the bits, and the +1 that finishes the two's
    -- complement goes in the extra row so nobody has to carry it here.
    function booth_row(xa : std_logic_vector(AW-1 downto 0);
                       b2, b1, b0 : std_logic; j : natural) return prow is
        variable one, two : std_logic;
        variable v : std_logic_vector(PPW-1 downto 0);
    begin
        one := b1 xor b0;
        two := (b2 and not b1 and not b0) or (not b2 and b1 and b0);
        if one = '1' then
            v := xa(AW-1) & xa;      -- a
        elsif two = '1' then
            v := xa & '0';           -- 2a
        else
            v := (others => '0');    -- 0
        end if;
        if b2 = '1' then
            v := not v;
        end if;
        v(PPW-1) := not v(PPW-1);    -- the sign trick
        return shift_left(resize(unsigned(v), W2), 2*j);
    end function;

    -- the +1s from the negative rows. row j's lands on bit 2j.
    function neg_row(n : std_logic_vector(ND-1 downto 0)) return prow is
        variable r : prow := (others => '0');
    begin
        for j in 0 to ND-1 loop
            r(2*j) := n(j);
        end loop;
        return r;
    end function;

    -- wallace tree!
    -- every level: rows in groups of 3, each group through a row of full
    -- adders, sum stays put and carry moves up a bit. 2 or fewer rows
    -- left over just ride along to the next level.
    -- 18 -> 12 -> 8 -> 6 -> 4 -> 3 -> 2 at 32 bits, so 6 full adders deep.
    function wallace(r : rows_t) return pair_t is
        variable cur, nxt : rows_t;
        variable n, m : natural;
        variable res : pair_t;
    begin
        cur := r;
        n := NR;
        for lvl in 0 to NR loop -- way more levels than it needs again
            if n > 2 then
                m := n / 3;
                nxt := (others => (others => '0'));
                for t in 0 to NR/3 loop
                    if t < m then
                        nxt(2*t)   := cur(3*t) xor cur(3*t+1) xor cur(3*t+2);
                        nxt(2*t+1) := shift_left((cur(3*t) and cur(3*t+1)) or
                                                 (cur(3*t) and cur(3*t+2)) or
                                                 (cur(3*t+1) and cur(3*t+2)), 1);
                    end if;
                end loop;
                for t in 0 to 1 loop
                    if 3*m + t < n then
                        nxt(2*m + t) := cur(3*m + t);
                    end if;
                end loop;
                cur := nxt;
                n := 2*m + (n - 3*m);
            end if;
        end loop;
        res(0) := cur(0);
        res(1) := cur(1);
        return res;
    end function;

    -- ancillary signals and stuff
    signal xa : std_logic_vector(AW-1 downto 0); -- a with its extra bit
    signal xb : std_logic_vector(BW downto 0);   -- b extended, plus the 0 booth wants under bit 0
    signal negs : std_logic_vector(ND-1 downto 0);
    signal rows : rows_t;
    signal two_rows : pair_t;
    signal ra, rb, prod : std_logic_vector(W2-1 downto 0);
    -- let's do it.
begin
    xa <= (a_sgn and a(SIZE-1)) & a;
    xb <= std_logic_vector(resize(signed(std_logic_vector'((b_sgn and b(SIZE-1)) & b)), BW)) & '0';

    -- do a lil booth recoding
    pps: for j in 0 to ND-1 generate
        rows(j) <= booth_row(xa, xb(2*j+2), xb(2*j+1), xb(2*j), j);
        negs(j) <= xb(2*j+2);
    end generate;
    -- the extra row: the sign trick constant and the +1s.
    -- they never overlap: the constant's lowest bit is SIZE+1 and the
    -- highest +1 is on bit BW-2, which is SIZE at most. so just or them.
    rows(ND) <= kconst or neg_row(negs);

    -- squish it down to 2
    two_rows <= wallace(rows);
    ra <= std_logic_vector(two_rows(0));
    rb <= std_logic_vector(two_rows(1));

    -- and the only carries that ever ripple are in here.
    finaladd: entity work.lsadd
        generic map (WIDTH => W2, BLK => 8)
        port map (a => ra, b => rb, cin => '0', sum => prod, cout => open);

    mull <= prod(SIZE-1 downto 0);
    mulh <= prod(W2-1 downto SIZE);
-- and hopefully that does it!
end architecture rtl;
