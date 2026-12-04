library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

-- Cut down from the project_types package that came with Dr. Larry
-- Pyeatt's free-use generic_FIFO.
-- Helper functions that generic_FIFO.vhdl pulls in with
-- 'use work.project_types.all'. Only the four it actually needs.
package project_types is
  -- Bits needed to count 0 .. n-1. clog2(4) = 2, clog2(5) = 3.
  function clog2(n : natural) return natural;
  -- So std_logic can go straight into a 'when' condition.
  function to_boolean(b : std_logic) return boolean;
  -- One bit -> 1-bit vector, for building 'with ... select' selectors.
  function to_vector(b : std_logic) return std_logic_vector;
  -- One-hot decoder, 2**sel'length wide, bit sel gets en.
  function decode(sel : std_logic_vector; en : std_logic) return std_logic_vector;
end package project_types;

package body project_types is
  function clog2(n : natural) return natural is
    variable bits : natural := 0;
    variable span : natural := 1;
  begin
    while span < n loop
      span := span * 2;
      bits := bits + 1;
    end loop;
    return bits;
  end function clog2;

  function to_boolean(b : std_logic) return boolean is
  begin
    return b = '1';
  end function to_boolean;

  function to_vector(b : std_logic) return std_logic_vector is
    variable result : std_logic_vector(0 downto 0);
  begin
    result(0) := b;
    return result;
  end function to_vector;

  function decode(sel : std_logic_vector; en : std_logic) return std_logic_vector is
    variable result : std_logic_vector(2**sel'length - 1 downto 0) := (others => '0');
  begin
    -- metavalues during reset would crash to_integer, so just decode nothing
    if is_x(sel) then
      return result;
    end if;
    result(to_integer(unsigned(sel))) := en;
    return result;
  end function decode;
end package body project_types;
