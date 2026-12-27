-- GHDL testbench for the copper's arithmetic: ADD, SUB, RSUB (#x and Rn), INC, DJNZ, SPLIT, MUL, and
-- LDT, JZ and JNZ with a register (copper_spec.md section 3.2). One program runs with many operands; its
-- register writes give each result and carry, and are checked against the values worked out here. The RAM
-- answers after 0 to 3 extra clocks.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_copper_alu is
end entity;

architecture sim of tb_copper_alu is
  constant TCLK : time := 17.438 ns;
  signal clk : std_logic := '0';
  signal reset_n : std_logic := '0';
  signal cpu_we : std_logic := '0';
  signal cpu_addr : std_logic_vector(4 downto 0) := (others => '0');
  signal cpu_di : std_logic_vector(7 downto 0) := (others => '0');
  signal cpu_do : std_logic_vector(7 downto 0);
  signal ram_req, ram_we, ram_ack : std_logic := '0';
  signal ram_addr : std_logic_vector(15 downto 0);
  signal ram_wdata, ram_rdata : std_logic_vector(7 downto 0) := (others => '0');
  signal bus_req, bus_we, bus_ack : std_logic := '0';
  signal bus_addr, bus_wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal done : boolean := false;
  type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  shared variable mem : mem_t := (others => (others => '0'));
  type log_t is array (0 to 255) of natural;           -- the writes: address * 256 + data
  shared variable wlog : log_t;
  shared variable nlog : natural := 0;
begin
  clk <= not clk after TCLK / 2 when not done else '0';

  dut : entity work.copper
    port map (clk => clk, reset_n => reset_n, tick_15k => '0',
              cpu_we => cpu_we, cpu_addr => cpu_addr, cpu_di => cpu_di, cpu_do => cpu_do,
              sig_any => open, sig_clear => '0',
              ram_req => ram_req, ram_we => ram_we, ram_addr => ram_addr, ram_wdata => ram_wdata,
              ram_ack => ram_ack, ram_rdata => ram_rdata,
              area_en => (others => '1'),
              bus_req => bus_req, bus_we => bus_we, bus_addr => bus_addr, bus_wdata => bus_wdata,
              bus_ack => bus_ack, bus_rdata => x"00");

  process (clk)
    variable busy, seed : natural := 0;
  begin
    if rising_edge(clk) then
      ram_ack <= '0';
      if ram_req = '1' and ram_ack = '0' then
        if busy > 0 then
          busy := busy - 1;
        else
          seed := (seed * 73 + 41) mod 1021; busy := seed mod 4;
          ram_ack <= '1';
          if ram_we = '1' then mem(to_integer(unsigned(ram_addr))) := ram_wdata;
          else ram_rdata <= mem(to_integer(unsigned(ram_addr))); end if;
        end if;
      end if;
      bus_ack <= '0';
      if bus_req = '1' and bus_ack = '0' then
        bus_ack <= '1';
        if bus_we = '1' then
          wlog(nlog) := to_integer(unsigned(bus_addr)) * 256 + to_integer(unsigned(bus_wdata));
          nlog := nlog + 1;
        end if;
      end if;
    end if;
  end process;

  stim : process
    variable errors, pc : natural := 0;
    variable exp    : log_t;
    variable nexp   : natural := 0;
    variable v, a, b, c, seed : natural := 0;
    type ops_t is array (0 to 5) of natural;           -- ADD #, ADD, SUB #, SUB, RSUB #, RSUB
    constant OPS : ops_t := (16#C2#, 16#C3#, 16#C4#, 16#C5#, 16#C6#, 16#C7#);
    type rsv_t is array (0 to 6) of natural;           -- the reserved opcodes, then LDT, JZ, JNZ with Rn, which aren't
    constant RSV : rsv_t := (16#F7#, 16#FC#, 16#FD#, 16#FF#, 16#FE#, 16#FA#, 16#FB#);
    type edge_t is array (0 to 7) of natural;
    constant EDGE : edge_t := (0, 1, 2, 127, 128, 129, 254, 255);
    variable imm : ops_t;                              -- where the #x operands are

    procedure clks(n : natural := 1) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure check(cond : boolean; msg : string) is
    begin
      if not cond then report "FAIL: " & msg severity error; errors := errors + 1; end if;
    end procedure;

    procedure host(r : natural; d : natural) is
    begin
      cpu_addr <= std_logic_vector(to_unsigned(r, 5));
      cpu_di <= std_logic_vector(to_unsigned(d, 8));
      cpu_we <= '1'; clks; cpu_we <= '0'; clks;
    end procedure;

    -- start thread 1 at pc with R0 = a, R1 = b, R2 = c, and wait for its STOP or error
    procedure run(addr : natural) is
    begin
      nlog := 0;
      host(22, addr mod 256); host(23, addr / 256); host(30, a); host(30, b); host(30, c); host(24, 1);
      cpu_addr <= std_logic_vector(to_unsigned(24, 5)); clks(100);
      for i in 0 to 20000 loop
        clks; exit when cpu_do = x"00";
      end loop;
      check(cpu_do = x"00", "still running");
      clks(60);
    end procedure;

    procedure e(x : natural) is                        -- append a program byte
    begin
      mem(pc) := std_logic_vector(to_unsigned(x, 8)); pc := pc + 1;
    end procedure;
    procedure e(x, y : natural) is begin e(x); e(y); end procedure;
    procedure e_addr(op, ad : natural) is begin e(op); e(ad mod 256, ad / 256); end procedure;

    procedure want(r, d : natural) is
    begin
      exp(nexp) := (16#A0# + r) * 256 + d mod 256; nexp := nexp + 1;
    end procedure;

    procedure compare(msg : string) is
    begin
      check(nlog = nexp, msg & ": " & integer'image(nlog) & " writes, not " & integer'image(nexp));
      for i in 0 to nexp - 1 loop
        check(wlog(i) = exp(i), msg & ": write " & integer'image(i) & " is " & integer'image(wlog(i)) &
              ", not " & integer'image(exp(i)));
      end loop;
      nexp := 0;
    end procedure;

    procedure alu_case is
      variable s : integer;
    begin
      mem(imm(0)) := std_logic_vector(to_unsigned(b, 8));
      mem(imm(2)) := std_logic_vector(to_unsigned(b, 8));
      mem(imm(4)) := std_logic_vector(to_unsigned(b, 8));
      run(16#1000#);
      for i in OPS'range loop
        case i is
          when 0 | 1  => s := a + b;
          when 2 | 3  => s := a - b;
          when others => s := b - a;
        end case;
        want(i, s mod 256);
        if s < 0 or s > 255 then want(16#E#, i); else want(16#F#, i); end if;
      end loop;
      compare("1: a " & integer'image(a) & " b " & integer'image(b) & " c " & integer'image(c));
    end procedure;
  begin
    -- $1000: for each op: C = R2; LDA R0; op R1 (or #b); MOVA i; MOVE $E,i if C = 1, else MOVE $F,i
    pc := 16#1000#;
    for i in OPS'range loop
      e(16#C0#, 0); e(16#C5#, 2);                      -- LDA #0; SUB R2: C = 1 if R2 is 1
      e(16#C1#, 0); e(OPS(i)); imm(i) := pc; e(1);
      e(16#C8#, i);
      e_addr(16#F4#, pc + 8);                          -- JC
      e(16#0F#, i); e_addr(16#F0#, pc + 5); e(16#0E#, i);
    end loop;
    e(16#D3#);

    clks(10); reset_n <= '1'; clks(10);
    host(29, 16#A0#); host(21, 1);

    report "1. ADD, SUB, RSUB: the result and the carry";
    for i in EDGE'range loop
      for j in EDGE'range loop
        for k in 0 to 1 loop
          a := EDGE(i); b := EDGE(j); c := k; alu_case;
        end loop;
      end loop;
    end loop;
    for i in 0 to 599 loop
      seed := (seed * 1229 + 7) mod 131071;
      a := seed mod 256; b := seed / 256 mod 256; c := seed / 65536; alu_case;
    end loop;

    report "2. INC and DJNZ change only their register, not ACC or C";
    -- LDA #0; SUB R2; LDA R1; INC R0; MOVA 0; JC +5; MOVE 1,0; JUMP +2; MOVE 1,1; LDA R0; MOVA 2;
    -- INC R0; DJNZ +2,R0; MOVE 3,$33; LDA R0; MOVA 4; STOP
    pc := 16#1200#;
    e(16#C0#, 0); e(16#C5#, 2); e(16#C1#, 1); e(16#CB#, 0); e(16#C8#, 0);
    e_addr(16#F4#, pc + 8); e(1, 0); e_addr(16#F0#, pc + 5); e(1, 1);
    e(16#C1#, 0); e(16#C8#, 2);
    e(16#CB#, 0); e_addr(16#F8#, pc + 6); e(0); e(3, 16#33#);
    e(16#C1#, 0); e(16#C8#, 4); e(16#D3#);
    for i in 0 to 255 loop
      a := i; b := 255 - i; c := i mod 2;
      run(16#1200#);
      want(0, b); want(1, c); want(2, a + 1);
      if a = 255 then want(3, 16#33#); end if;         -- DJNZ back to 0 (from 1) doesn't jump
      want(4, a + 1);
      compare("2: " & integer'image(i));
    end loop;

    report "3. LDT, JZ and JNZ with a register: ACC gets the byte or the register; C stays";
    -- $1300: LDA #0; SUB R2; LDT $30F0,R0; MOVA 0; LDT $FFC0,R0; MOVA 1; JZ z,R1; MOVA 2; JNZ n,R1; MOVE 3,1; n: MOVA 4;
    --        JC +2; MOVE 5,5; STOP      z: MOVA 6; JNZ $1300,R1; MOVA 7; STOP
    pc := 16#1300#;
    e(16#C0#, 0); e(16#C5#, 2);
    e_addr(16#FE#, 16#30F0#); e(0); e(16#C8#, 0);
    e_addr(16#FE#, 16#FFC0#); e(0); e(16#C8#, 1);
    e_addr(16#FA#, 16#1340#); e(1); e(16#C8#, 2);
    e_addr(16#FB#, pc + 6); e(1); e(3, 1); e(16#C8#, 4);
    e_addr(16#F4#, pc + 5); e(5, 5); e(16#D3#);
    pc := 16#1340#;
    e(16#C8#, 6); e_addr(16#FB#, 16#1300#); e(1); e(16#C8#, 7); e(16#D3#);
    for i in 0 to 255 loop mem(16#30F0# + i) := std_logic_vector(to_unsigned((i * 7 + 3) mod 256, 8)); end loop;
    for i in 0 to 63 loop mem(16#FFC0# + i) := std_logic_vector(to_unsigned(i * 3, 8)); end loop;
    for i in 0 to 255 loop
      a := i mod 64; b := (i * 5) mod 8; c := i / 2 mod 2;   -- $FFC0 + 63 is the last byte of RAM
      run(16#1300#);
      want(0, a * 7 + 3); want(1, a * 3);
      if b = 0 then want(6, 0); want(7, 0);
      else want(2, b); want(4, b); if c = 0 then want(5, 5); end if; end if;
      compare("3: " & integer'image(i));
    end loop;
    a := 255; b := 1; c := 1; run(16#1300#);            -- the last byte of a table, over a page boundary
    check(wlog(0) = 16#A000# + (255 * 7 + 3) mod 256, "3: LDT $30F0,R0 with R0 = 255");

    report "4. each counts as one instruction inside a REF";
    -- REF $1480,6; MOVA 0; STOP       $1480: LDA #5; INC R0; RSUB R0; ADD R1; LDT $3000,R1; JZ +2,R1; then, not run, MOVE 1,1; MOVE 2,2
    pc := 16#1400#; e_addr(16#80# + 5, 16#1480#); e(16#C8#, 0); e(16#D3#);
    pc := 16#1480#; e(16#C0#, 5); e(16#CB#, 0); e(16#C7#, 0); e(16#C3#, 1); e_addr(16#FE#, 16#3000#); e(1);
    e_addr(16#FA#, pc + 6); e(1); e(1, 1); e(2, 2);
    a := 9; b := 3; c := 0; run(16#1400#); want(0, 3); compare("4");

    report "5. the opcodes still reserved stop the thread with an error";
    for i in RSV'range loop
      v := RSV(i);
      pc := 16#1500#; e(v); e(4, 16#15#); e(0); e(0, 1);  -- LDT, JZ, JNZ $1504,R0; MOVE 0,1; STOP
      e(16#D3#);
      run(16#1500#);
      cpu_addr <= std_logic_vector(to_unsigned(25, 5)); clks(2);
      if i >= 4 then check(cpu_do = x"00" and nlog >= 1, "5: opcode " & integer'image(v) & " gave an error");
      else check(cpu_do = x"02" and nlog = 0, "5: opcode " & integer'image(v) & " didn't stop the thread"); end if;
    end loop;

    report "6. SPLIT: the high nibble in Rn, the low one in ACC; C and the other registers stay";
    -- LDA #0; SUB R2; LDA R0; SPLIT R1; MOVA 0; LDA R1; MOVA 1; LDA R0; MOVA 2; JC +2; MOVE 3,3; STOP
    pc := 16#1600#;
    e(16#C0#, 0); e(16#C5#, 2); e(16#C1#, 0); e(16#CD#, 1); e(16#C8#, 0); e(16#C1#, 1); e(16#C8#, 1);
    e(16#C1#, 0); e(16#C8#, 2); e_addr(16#F4#, pc + 5); e(3, 3); e(16#D3#);
    for i in 0 to 511 loop
      a := i mod 256; b := 16#AA#; c := i / 256;
      run(16#1600#);
      want(0, a mod 16); want(1, a / 16); want(2, a); if c = 0 then want(3, 3); end if;
      compare("6: " & integer'image(i));
    end loop;

    report "7. MUL: the high byte in Rn, the low one in ACC; C and the other registers stay";
    -- LDA #0; SUB R2; LDA R0; MUL R1; MOVA 0; LDA R1; MOVA 1; LDA R0; MOVA 2; JC +2; MOVE 3,3; STOP
    pc := 16#1700#;
    e(16#C0#, 0); e(16#C5#, 2); e(16#C1#, 0); e(16#CF#, 1); e(16#C8#, 0); e(16#C1#, 1); e(16#C8#, 1);
    e(16#C1#, 0); e(16#C8#, 2); e_addr(16#F4#, pc + 5); e(3, 3); e(16#D3#);
    for i in 0 to 2063 loop
      if i < 64 then a := EDGE(i / 8); b := EDGE(i mod 8); c := i mod 2;
      else seed := (seed * 1229 + 7) mod 131071; a := seed mod 256; b := seed / 256 mod 256; c := seed / 65536; end if;
      run(16#1700#);
      want(0, a * b); want(1, a * b / 256); want(2, a); if c = 0 then want(3, 3); end if;
      compare("7: a " & integer'image(a) & " b " & integer'image(b));
    end loop;

    if errors = 0 then report "ALL PASSED"; else report integer'image(errors) & " FAILURES" severity failure; end if;
    done <= true;
    wait;
  end process;
end architecture;
