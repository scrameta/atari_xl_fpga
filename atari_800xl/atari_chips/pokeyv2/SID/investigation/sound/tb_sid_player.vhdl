-- sid_player.v in VHDL, to check the converted Verilog against
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all; use ieee.std_logic_textio.all; use work.AudioTypes.all; use work.CommonFunctions.all;
entity tb_sid_player is generic(wave_logic:integer:=0; ticks:integer:=3000; score:string:="tune.txt"; result:string:="check.txt"); end;
architecture t of tb_sid_player is
 signal clk,rst,en,we:std_logic:='0'; signal fin:boolean:=false; signal a:std_logic_vector(4 downto 0):="00000"; signal d:std_logic_vector(7 downto 0):=x"00";
 signal r1,r2,ra:std_logic_vector(16 downto 0):=(others=>'0'); signal rq,rdy,w2:std_logic_vector(1 downto 0):="00"; signal q:std_logic_vector(31 downto 0):=(others=>'0'); signal au:SIGNED_AUDIO_TYPE(1 downto 0);
 type rt is array(0 to 65535) of std_logic_vector(31 downto 0);
 impure function rd return rt is file f:text open read_mode is "rom.hex"; variable l:line; variable r:rt; begin for i in r'range loop readline(f,l); hread(l,r(i)); end loop; return r; end;
 signal rom:rt:=rd;
begin
 clk<=not clk after 5 ns when not fin else '0'; w2<=we&we;
 s: entity work.SID_pair generic map(wave_logic=>wave_logic) port map(CLK=>clk,RESET_N=>rst,ENABLE=>en,ADDR=>a,WRITE_ENABLE=>w2,READ_ENABLE=>"00",DI=>d,POT_X=>'0',POT_Y=>'0',SIDTYPE=>"10",EXT1=>"00",EXT2=>"00",EXT_ADC=>(others=>(others=>'0')),ROM_ADDR1=>r1,ROM_ADDR2=>r2,ROM_REQUEST=>rq,ROM_READY=>rdy,ROM_DATA=>q,AUDIO_OUT=>au);
 process variable st,who:integer:=0; variable nw:integer; begin wait until rising_edge(clk); 
  if rst='1' then rdy<="00";
   if st=0 then if rq/="00" and rdy="00" then if rq(1-who)='1' then who:=1-who; end if; if who=1 then ra<=r2; else ra<=r1; end if; st:=1; end if;
   elsif st=2 then q<=rom(to_integer(unsigned(ra(15 downto 0)))); rdy(who)<='1'; st:=0; else st:=st+1; end if; end if; end process;
 process file f:text open read_mode is score; file g:text open write_mode is result; variable l:line; variable wt,wa,wd,ca,cb:integer; variable more:boolean:=true;
  procedure nx is begin if endfile(f) then more:=false; else readline(f,l); read(l,wt); read(l,wa); read(l,wd); end if; end;
 begin readline(f,l); nx; for i in 1 to 4 loop wait until rising_edge(clk); end loop; rst<='1';
  for n in 0 to ticks-1 loop ca:=0; cb:=0; for k in 0 to 56 loop wait until rising_edge(clk); ca:=ca+to_integer(au(0)); cb:=cb+to_integer(au(1)); we<='0'; if k=56 then en<='1'; else en<='0'; end if;
    if k=30 and more and wt<=n then we<='1'; a<=std_logic_vector(to_unsigned(wa,5)); d<=std_logic_vector(to_unsigned(wd,8)); nx; end if; end loop;
   write(l,ca/57); write(l,' '); write(l,cb/57); writeline(g,l); end loop; fin<=true; wait; end process;
end;
