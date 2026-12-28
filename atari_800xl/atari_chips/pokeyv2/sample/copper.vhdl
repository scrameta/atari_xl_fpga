---------------------------------------------------------------------------
-- PokeyMAX copper (part of the sample engine, generic ENABLE)
--
-- A small list processor: 8 threads play register-write programs from sample
-- RAM on a common tick, so music, sound effects and I/O sequences cost the
-- 6502 nothing per frame; with the copper++ instructions (an accumulator, 16
-- registers per thread, tables and branches) it also runs note engines for
-- any chip from a few parameters per note. See copper_spec.md (v0.14).
--
-- Host registers (cpu_addr is the sample engine's ADDR, $D280 + 0..31; the
-- copper's are 21..30 = $D295-$D29E, shown here as $D295 + 0..9):
--   0 CCTRL   W: bit 0 run (0 = freeze: each thread stops at its next instruction
--                outside a LOCK), bit 1 STOPALL strobe, bit 2 SYNC strobe, bit 3 MS
--                (the tick period is in ms, not scanlines; set on every write, like run)
--             R: bit 0 run, bit 3 MS, bit 5 frozen (run is 0 and no thread is loaded: the
--                6502 may write the chips itself), bit 6 a start is waiting in the
--                latch, bit 7 any thread stopped by an error
--   1 CADDRL  W: start address low
--   2 CADDRH  W: start address high
--   3 CSTART  W: bits 2..0 thread number: start it at CADDR with base CBASE and the
--                CPARAMs written since the last CSTART; bit 7 call: run the entry, then
--                go on with the WAIT the thread was in   R: running mask
--   4 CKILL   W: mask of threads to stop                  R: error mask
--   5 CSIG    W: mask of signal flags to clear            R: signal flags
--   6 CTICKL  W: tick period in scanlines (ms with MS set), low byte (taken on the CTICKH write)
--   7 CTICKH  W: high byte; the new period starts on this write.
--             0 = the default, DEFAULT_PERIOD (312: PAL; NTSC software writes 262)
--   8 CBASE   W: I/O base for CSTART
--   9 CPARAM  W: the next start parameter: R0, R1, ... R7 of the started thread
--
-- Timing (v0.7.1): the sample RAM's read data and ack, a chip read's data, the
-- chip address with its area check, and LDT's table address are registered, so
-- the RAM, the device read mux and the address adders never reach the next-state
-- logic in one clock. A RAM access takes 3 clocks (was 2), a chip access 2 more.
-- ram_req drops while its ack comes in, so a request is never granted twice.
--
-- A start waits in the latch until its thread is at rest (stopped, or waiting
-- at a WAIT): it never cuts a running program short. It is served between two
-- instructions of another thread, or between slices. The 6502 waits for CCTRL
-- bit 6 to be 0 before writing CPARAM or CSTART for the next start.
--
-- A call (CSTART bit 7) doesn't replace the program of a thread that is waiting: the
-- entry runs as one locked slice, with its own PC, base, ACC and C (the thread's R0-R15
-- are shared), and its STOP drops them. The thread's context in RAM, wait included, is
-- untouched: the call's start header goes to the unused bytes 8..14, and only the
-- stack depth comes from the thread, so the entry's CALLs stack above it. A tick during the
-- call is counted after it. A call to a stopped thread is an ordinary start; one to a
-- waiting thread stays in the latch while run is 0. An entry that WAITs, stalls or
-- FORKs its own thread takes the thread over, as an ordinary start does.
--
-- Instructions (first byte; operands follow). IO[base+io] is the I/O address $D200 + base + io,
-- with the thread's base; Rn is one of the thread's own registers, R0-R15:
--   00iiiiii v        MOVE io,v     IO[base+io] <= v
--   01nnnnnn          WAIT n+1      ticks
--   10nnnnnn lo hi    REF addr,n+1  execute n+1 instructions at addr, then go on
--   $C0-$CF: one operand byte. Bit 0 is 1 if it is a register, Rn
--   $C0 #x  $C1 Rn    LDA           ACC = x
--   $C2 #x  $C3 Rn    ADD           ACC += x, C = carry
--   $C4 #x  $C5 Rn    SUB           ACC -= x, C = borrow
--   $C6 #x  $C7 Rn    RSUB          ACC = x - ACC, C = borrow
--   $C8 io            MOVA io       IO[base+io] <= ACC
--   $C9 Rn            STA Rn
--   $CA io            STORE io      RAM[R15:R14] <= IO[base+io], then R15:R14 += 1
--   $CB Rn            INC Rn        Rn += 1 (ACC and C stay)
--   $CC b             BASE b
--   $CD Rn            SPLIT Rn      Rn = ACC / 16, ACC = ACC mod 16 (C stays)
--   $CE n             WAITL n+1
--   $CF Rn            MUL Rn        Rn = high byte of ACC * Rn, ACC = low byte (unsigned; C stays)
--   $D0-$DF: no operand, but for WAITBIT and WAITCLR
--   $D0               LOCK          the slice doesn't end at the budget ...
--   $D1               UNLOCK        ... until UNLOCK or the end of the slice
--   $D2               RET
--   $D3               STOP
--   $D4               LDA TICK      ACC = the tick counter (8 bits; +1 when a tick counts the waits)
--   $D5               LDA (R14)+    ACC = RAM[R15:R14], then R15:R14 += 1 (C stays)
--                     This and STORE stop the thread with its error flag if the pointer is in the
--                     context area.
--   $D6/$D7 io m      WAITBIT/WAITCLR: stall while (IO[base+io] & m) /= 0 ($D6) or = 0 ($D7)
--   $D8+s             SIGNAL s
--   $E0+t lo hi       FORK t,addr   (with this thread's base)
--   $E8+t             KILL t
--   $F0-$FF: an address, lo hi; with bit 3 set also a third byte, n
--   $F0               JUMP addr
--   $F1               CALL addr     (until RET)
--   $F2 JZ  $F3 JNZ  $F4 JC  $F5 JNC  addr
--   $F6               LDT addr      ACC = RAM[addr + ACC]
--   $F8               DJNZ addr,Rn  Rn -= 1, jump if Rn /= 0
--   $F9               REFL addr,n+1
--   $FA JZ  $FB JNZ   addr,Rn       ACC = Rn, then as $F2, $F3
--   $FE               LDT addr,Rn   ACC = Rn, then as $F6
--   $F7 $FC $FD $FF   reserved: the thread stops with its error flag set
--
-- Context area (sample RAM, 512 bytes at CTX_ADDR; thread t at CTX_ADDR + 64 t):
--   0,1 PC   2 wait (ticks left - 1; ready when a tick finds it 0)   3 base
--   4 bits 3..0 stack depth, bit 4 count bit 8, bit 5 carry, bit 6 running,
--     bit 7 error
--   5 count bits 7..0 (instructions left at this level; 0 = unlimited)
--   6 ACC    8..14 a call's start header (laid out like 0..6)    7, 15 unused    16..31 R0..R15
--   32 + 4 d: stack slot d = return address low, high, outer count (byte 3 unused)
-- Only the running thread's context is in registers; the others live in RAM,
-- and R0-R15 are always in RAM (one access each).
--
-- Counting: every instruction executed at a counted level (inside a REF)
-- decrements its count, and the level returns when it runs out. A REF/CALL as
-- the last instruction of a counted level replaces that level (a tail call),
-- so a stored outer count is always 1..255, or 0 for an unlimited level.
--
-- Scheduling: a thread runs until WAIT, a stalled WAITBIT, STOP or 16
-- instructions (more while locked), then its context is saved and the next
-- ready thread (round robin) is loaded. On a tick every waiting thread's wait
-- byte is counted down (one read, maybe one write). A FORK of another thread
-- writes that thread's context directly.
--
-- Register accesses (bus_*): a device may hold bus_ack (e.g. AMY while its FIFO
-- is full): the copper waits, so a write is never dropped and no polling is
-- needed.  MOVE/MOVA writes and WAITBIT reads at base +
-- offset, after the copper-side decode: CONFIG ($0C, $1C), the copper's own
-- registers ($95-$9F) and $D0-$FF are never reached, nor an area whose area_en
-- bit is 0 (absent or restricted chips: the write is dropped, not sent to a
-- POKEY 1 shadow; a read gives 0). The integration must decode copper accesses
-- with the full map, whatever the 6502 has mapped: $10-$2F are POKEY 2 and 3.
--   area_en: 0 POKEY2 $10  1 POKEY3 $20  2 POKEY4 $30  3 SID1 $40  4 SID2 $60
--            5 COVOX/SAMPLE $80  6 PSG1 $A0  7 PSG2 $B0  8 AMY $C0
--
-- The parts: this file is the sequencer, with the running thread's context and the sample
-- RAM port. Around it are
--   copper_host      the host registers, the start latch and the signal flags
--   copper_tick      the tick
--   copper_threads   which threads run and are ready, and the round robin
--   copper_alu       the arithmetic
--   copper_bus       the chip address, its area check and a chip read's data
---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity copper is
  generic (
    ENABLE   : boolean := true;
    CTX_ADDR : natural := 16#0000#;                   -- context area: $0000-$01FF (512-byte aligned)
    DEFAULT_PERIOD : natural := 312;                  -- tick period while CTICK is 0: one PAL frame
    CLK_PER_MS : positive := 57344                    -- clk is 57.344 MHz (pll_v2=0; pll_v2=1 would need 58240)
  );
  port (
    clk        : in  std_logic;
    reset_n    : in  std_logic;

    tick_15k   : in  std_logic;                       -- one pulse per POKEY 15 kHz period (PHI2/114)

    -- host registers
    cpu_we     : in  std_logic;                       -- one clock per 6502 write
    cpu_addr   : in  std_logic_vector(4 downto 0);   -- $D280 + n: the copper decodes n = 21..30 itself
    cpu_di     : in  std_logic_vector(7 downto 0);
    cpu_do     : out std_logic_vector(7 downto 0);   -- 0 outside $D295-$D29E, so it can be ORed in

    -- signals: SAMIRQACT bit 4
    sig_any    : out std_logic;                       -- any signal flag set
    sig_clear  : in  std_logic := '0';                -- SAMIRQACT bit 4 written 0: clear all flags

    -- sample RAM (shared; the arbiter gives sample DMA and the 6502 priority)
    ram_req    : out std_logic;                       -- held until ram_ack
    ram_we     : out std_logic;
    ram_addr   : out std_logic_vector(15 downto 0);
    ram_wdata  : out std_logic_vector(7 downto 0);
    ram_ack    : in  std_logic;                       -- one clock; a read's data is valid with it
    ram_rdata  : in  std_logic_vector(7 downto 0);

    -- chip registers (the internal register bus, after the 6502)
    area_en    : in  std_logic_vector(8 downto 0);
    bus_req    : out std_logic;                       -- held until bus_ack
    bus_we     : out std_logic;
    bus_addr   : out std_logic_vector(7 downto 0);    -- $D2xx low byte
    bus_wdata  : out std_logic_vector(7 downto 0);
    bus_ack    : in  std_logic;                       -- one clock; a read's data is valid with it
    bus_rdata  : in  std_logic_vector(7 downto 0)
  );
end entity;

architecture vhdl of copper is
  type state_t is (st_idle, st_init, st_par, st_tick, st_tickw, st_load, st_fetch, st_opnd, st_exec,
                   st_chk, st_bus, st_busr, st_reg, st_regw, st_tab, st_waitw, st_push, st_pop, st_next,
                   st_after, st_save, st_mul,
                   st_sp, st_sw, st_spw);   -- STORE, LDA (R14)+: read the pointer, move the byte, write the pointer
  signal state_reg, state_next : state_t := st_idle;

  constant BUDGET : unsigned(3 downto 0) := to_unsigned(15, 4);   -- 16 instructions a slice
  constant CTX_HI : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(CTX_ADDR / 512, 7));

  -- host registers
  signal run          : std_logic;
  signal ms           : std_logic;
  signal period       : unsigned(15 downto 0);
  signal sync         : std_logic;
  signal restart      : std_logic;
  signal stop_all     : std_logic;
  signal kill         : std_logic_vector(7 downto 0);
  signal sig_set      : std_logic_vector(7 downto 0);
  signal frozen       : std_logic;                                         -- run = 0 and no thread loaded
  -- ... the start latch
  signal start        : std_logic;                                         -- a start is waiting
  signal start_done   : std_logic;
  signal start_thread : unsigned(2 downto 0);
  signal start_call   : std_logic;
  signal start_pc     : std_logic_vector(15 downto 0);
  signal start_base   : std_logic_vector(7 downto 0);
  signal start_params : unsigned(3 downto 0);
  signal param        : std_logic_vector(7 downto 0);                      -- number idx_reg

  -- tick
  signal tick_pending : std_logic;
  signal tick_take    : std_logic;
  signal tick_count   : unsigned(7 downto 0);

  -- threads: the sequencer changes one a clock, thread th
  signal running      : std_logic_vector(7 downto 0);
  signal ready        : std_logic_vector(7 downto 0);
  signal err          : std_logic_vector(7 downto 0);
  signal th           : unsigned(2 downto 0);
  signal th_start     : std_logic;
  signal th_stop      : std_logic;
  signal th_fail      : std_logic;
  signal th_suspend   : std_logic;
  signal th_resume    : std_logic;
  signal pick         : unsigned(2 downto 0);
  signal pick_valid   : std_logic;

  -- the running thread
  signal cur_reg, cur_next       : unsigned(2 downto 0) := (others => '0');
  signal pc_reg, pc_next         : unsigned(15 downto 0) := (others => '0');
  signal base_reg, base_next     : unsigned(7 downto 0) := (others => '0');
  signal depth_reg, depth_next   : unsigned(3 downto 0) := (others => '0');
  signal rem_reg, rem_next       : unsigned(8 downto 0) := (others => '0');    -- 0 = unlimited
  signal budget_reg, budget_next : unsigned(3 downto 0) := (others => '0');
  signal endsl_reg, endsl_next   : std_logic := '0';                           -- end the slice after this
  signal acc_reg, acc_next       : unsigned(7 downto 0) := (others => '0');
  signal c_reg, c_next           : std_logic := '0';
  signal lock_reg, lock_next     : std_logic := '0';
  signal call_reg, call_next     : std_logic := '0';                           -- a call is being set up or runs

  -- the instruction
  signal op_reg, op_next         : std_logic_vector(7 downto 0) := (others => '0');
  signal o1_reg, o1_next         : std_logic_vector(7 downto 0) := (others => '0');
  signal o2_reg, o2_next         : std_logic_vector(7 downto 0) := (others => '0');
  signal o3_reg, o3_next         : std_logic_vector(7 downto 0) := (others => '0');
  signal oi_reg, oi_next         : unsigned(1 downto 0) := (others => '0');

  -- RAM operations
  signal idx_reg, idx_next       : unsigned(2 downto 0) := (others => '0');    -- byte of a multi-byte op
  signal tt_reg, tt_next         : unsigned(2 downto 0) := (others => '0');    -- init/tick: the other thread
  signal wv_reg, wv_next         : std_logic_vector(7 downto 0) := (others => '0');  -- wait / register byte to write
  signal iret_reg, iret_next     : std_logic_vector(1 downto 0) := (others => '0');  -- init: 0 host start between
                                                                                     -- slices, 1 FORK, 2 host start
                                                                                     -- between instructions
  -- combinational
  signal nops     : unsigned(1 downto 0);          -- operand bytes of op_reg
  signal io       : unsigned(7 downto 0);          -- MOVE / MOVA / WAITBIT / STORE I/O offset
  signal io_ok    : std_logic;                     -- ... base + io is allowed
  signal io_check : std_logic;
  signal io_req   : std_logic;
  signal io_rdata : std_logic_vector(7 downto 0);  -- WAITBIT / STORE: the byte read

  -- timing: the RAM's read data and ack are registered here, the chip address, its check and a
  -- chip read's data in copper_bus, so none of them reaches the next-state logic (the PC above
  -- all) in the same clock: a RAM access then takes a clock more, a chip access two
  signal rack_reg     : std_logic := '0';
  signal rdat_reg     : std_logic_vector(7 downto 0) := (others => '0');
  signal ram_req_i    : std_logic;
  signal tadr_reg, tadr_next : unsigned(15 downto 0) := (others => '0');   -- LDT: the table byte's address
  signal alu_x      : unsigned(7 downto 0);        -- LDA, ADD, SUB, RSUB: the operand
  signal alu_result : unsigned(7 downto 0);        -- ... ACC after them
  signal alu_c      : std_logic;                   -- ... and C
  signal rn_step    : unsigned(7 downto 0);        -- INC, DJNZ: the register after them
  signal product    : unsigned(15 downto 0);       -- MUL: ACC * Rn
  signal target   : unsigned(15 downto 0);         -- REF/JUMP/CALL/FORK/LDT/branch address
  signal refn     : unsigned(8 downto 0);          -- REF/REFL count, 0 for CALL
  signal outer    : unsigned(7 downto 0);          -- push: the outer level's count after this instruction
  signal hdr_off  : unsigned(2 downto 0);          -- load/save: header byte 0, 1, 3, 4, 5, 6
  signal rn       : std_logic_vector(3 downto 0);  -- STA/LDA/ADD/SUB/DJNZ register
  signal is_wr    : boolean;                       -- MOVE or MOVA
  signal is_store : boolean;                       -- STORE
  signal is_ptr   : boolean;                       -- STORE or LDA (R14)+
  signal ptr_inc  : unsigned(7 downto 0);          -- ... the pointer: R14 + 1 (st_sw) or R15 + 1 (st_spw)
  signal st_rest  : boolean;                       -- the latched start's thread is at rest
  signal st_call  : boolean;                       -- the latched start is a call, and its thread is running
  function nops_of(op : std_logic_vector(7 downto 0)) return unsigned is
  begin
    case op(7 downto 6) is
      when "00" => return "01";                                    -- MOVE io,v
      when "01" => return "00";                                    -- WAIT
      when "10" => return "10";                                    -- REF lo hi
      when others =>
        case op(5 downto 4) is
          when "00" => return "01";                                -- $C0-$CF: one operand byte
          when "01" =>                                             -- $D0-$DF: none, but WAITBIT, WAITCLR io m
            if op(3 downto 1) = "011" then return "10"; else return "00"; end if;
          when "10" => return (not op(3)) & '0';                   -- FORK lo hi; KILL
          when others => return '1' & op(3);                       -- $F0-$F7: lo hi; $F8-$FF: lo hi n
        end case;
    end case;
  end function;

begin

  g_on : if ENABLE generate

    host : entity work.copper_host
      port map (
        clk          => clk,
        reset_n      => reset_n,
        cpu_we       => cpu_we,
        cpu_addr     => cpu_addr,
        cpu_di       => cpu_di,
        cpu_do       => cpu_do,
        run          => run,
        ms           => ms,
        period       => period,
        sync         => sync,
        restart      => restart,
        stop_all     => stop_all,
        kill         => kill,
        start        => start,
        start_done   => start_done,
        start_thread => start_thread,
        start_call   => start_call,
        start_pc     => start_pc,
        start_base   => start_base,
        start_params => start_params,
        param_index  => idx_reg,
        param        => param,
        sig_set      => sig_set,
        sig_clear    => sig_clear,
        sig_any      => sig_any,
        frozen       => frozen,
        running      => running,
        error        => err
      );

    tick : entity work.copper_tick
      generic map (
        DEFAULT_PERIOD => DEFAULT_PERIOD,
        CLK_PER_MS     => CLK_PER_MS
      )
      port map (
        clk      => clk,
        reset_n  => reset_n,
        tick_15k => tick_15k,
        ms       => ms,
        period   => period,
        restart  => restart,
        sync     => sync,
        pending  => tick_pending,
        take     => tick_take,
        count    => tick_count
      );

    threads : entity work.copper_threads
      port map (
        clk        => clk,
        reset_n    => reset_n,
        thread     => th,
        start      => th_start,
        stop       => th_stop,
        fail       => th_fail,
        suspend    => th_suspend,
        resume     => th_resume,
        kill       => kill,
        stop_all   => stop_all,
        running    => running,
        ready      => ready,
        error      => err,
        last       => cur_reg,
        pick       => pick,
        pick_valid => pick_valid
      );

    alu : entity work.copper_alu
      port map (
        clk     => clk,
        op      => op_reg,
        acc     => acc_reg,
        c       => c_reg,
        x       => alu_x,
        rn      => unsigned(rdat_reg),
        result  => alu_result,
        c_out   => alu_c,
        rn_step => rn_step,
        product => product
      );

    io_bus : entity work.copper_bus
      port map (
        clk       => clk,
        reset_n   => reset_n,
        area_en   => area_en,
        base      => base_reg,
        io        => io,
        check     => io_check,
        request   => io_req,
        allowed   => io_ok,
        rdata     => io_rdata,
        bus_req   => bus_req,
        bus_addr  => bus_addr,
        bus_ack   => bus_ack,
        bus_rdata => bus_rdata
      );

    ------------------------------------------------------------------ registers
    process (clk, reset_n)
    begin
      if reset_n = '0' then
        state_reg   <= st_idle;
        cur_reg     <= (others => '0');
        pc_reg      <= (others => '0');
        base_reg    <= (others => '0');
        depth_reg   <= (others => '0');
        rem_reg     <= (others => '0');
        budget_reg  <= (others => '0');
        endsl_reg   <= '0';
        acc_reg     <= (others => '0');
        c_reg       <= '0';
        rack_reg    <= '0';
        lock_reg    <= '0';
        call_reg    <= '0';
        op_reg      <= (others => '0');
        o1_reg      <= (others => '0');
        o2_reg      <= (others => '0');
        o3_reg      <= (others => '0');
        oi_reg      <= (others => '0');
        idx_reg     <= (others => '0');
        tt_reg      <= (others => '0');
        wv_reg      <= (others => '0');
        iret_reg    <= (others => '0');
      elsif rising_edge(clk) then
        state_reg   <= state_next;
        cur_reg     <= cur_next;
        pc_reg      <= pc_next;
        base_reg    <= base_next;
        depth_reg   <= depth_next;
        rem_reg     <= rem_next;
        budget_reg  <= budget_next;
        endsl_reg   <= endsl_next;
        acc_reg     <= acc_next;
        c_reg       <= c_next;
        lock_reg    <= lock_next;
        call_reg    <= call_next;
        op_reg      <= op_next;
        o1_reg      <= o1_next;
        o2_reg      <= o2_next;
        o3_reg      <= o3_next;
        oi_reg      <= oi_next;
        idx_reg     <= idx_next;
        tt_reg      <= tt_next;
        wv_reg      <= wv_next;
        iret_reg    <= iret_next;
        rack_reg    <= ram_ack;
        rdat_reg    <= ram_rdata;
        tadr_reg    <= tadr_next;
      end if;
    end process;

    -- LDT's table byte: ready by st_tab (op, operands, ACC set in st_exec); or the pointer, R15:R14 in o2:o1
    tadr_next <= target when is_ptr else target + resize(acc_reg, 16);

    ------------------------------------------------------------------ decode
    nops     <= nops_of(op_reg);
    is_wr    <= op_reg(7 downto 6) = "00" or op_reg = x"C8";
    is_store <= op_reg = x"CA";
    is_ptr   <= op_reg = x"CA" or op_reg = x"D5";
    ptr_inc  <= unsigned(o2_reg) + 1 when state_reg = st_spw else unsigned(o1_reg) + 1;
    io       <= resize(unsigned(op_reg(5 downto 0)), 8) when op_reg(7 downto 6) = "00" else unsigned(o1_reg);
    target   <= unsigned(o2_reg) & unsigned(o1_reg);
    -- the ALU's operand is o1 (#x, in st_exec) or a register (st_reg)
    alu_x    <= unsigned(rdat_reg) when state_reg = st_reg else unsigned(o1_reg);
    refn     <= (others => '0')                         when op_reg = x"F1" else      -- CALL
                resize(unsigned(o3_reg), 9) + 1         when op_reg = x"F9" else      -- REFL
                resize(unsigned(op_reg(5 downto 0)), 9) + 1;                          -- REF
    outer    <= (others => '0') when rem_reg = 0 else resize(rem_reg - 1, 8);
    rn       <= o3_reg(3 downto 0) when op_reg(4 downto 3) = "11" else o1_reg(3 downto 0);   -- $F8-$FF: n is the 3rd operand
    st_rest  <= running(to_integer(start_thread)) = '0' or ready(to_integer(start_thread)) = '0';
    st_call  <= start_call = '1' and running(to_integer(start_thread)) = '1';
    with to_integer(idx_reg) select hdr_off <=
      "000" when 0, "001" when 1, "011" when 2, "100" when 3, "101" when 4, "110" when others;

    ------------------------------------------------------------------ sample RAM
    -- address: the PC, a table byte, or a context byte (thread, offset)
    process (state_reg, pc_reg, idx_reg, tt_reg, cur_reg, hdr_off, call_reg, iret_reg, depth_reg, running, ready,
             target, acc_reg, rn, tadr_reg, op_reg)
      variable thr : std_logic_vector(2 downto 0);
      variable off : std_logic_vector(5 downto 0);
      variable d   : unsigned(2 downto 0);
    begin
      ram_req_i <= '0';
      ram_we  <= '0';
      thr := std_logic_vector(cur_reg);
      off := "000" & std_logic_vector(hdr_off);
      if state_reg = st_pop then d := depth_reg(2 downto 0) - 1; else d := depth_reg(2 downto 0); end if;
      case state_reg is
        when st_fetch | st_opnd | st_tab => ram_req_i <= '1';
        when st_init            => ram_req_i <= '1'; ram_we <= '1';
                                   thr := std_logic_vector(tt_reg); off := "000" & std_logic_vector(idx_reg);
                                   if iret_reg = "00" then off(3) := call_reg; end if;   -- not a FORK or a start during a call
        when st_par             => ram_req_i <= '1'; ram_we <= '1';
                                   thr := std_logic_vector(tt_reg); off := "010" & std_logic_vector(idx_reg);
        when st_reg             => ram_req_i <= '1'; off := "01" & rn;
        when st_regw            => ram_req_i <= '1'; ram_we <= '1'; off := "01" & rn;
        when st_tick            => ram_req_i <= running(to_integer(tt_reg)) and not ready(to_integer(tt_reg));
                                   thr := std_logic_vector(tt_reg); off := "000010";
        when st_tickw           => ram_req_i <= '1'; ram_we <= '1';
                                   thr := std_logic_vector(tt_reg); off := "000010";
        when st_waitw           => ram_req_i <= '1'; ram_we <= '1'; off := "000010";
        when st_load            => ram_req_i <= '1';
                                   if idx_reg /= 3 then off(3) := call_reg; end if;   -- a call: all but the depth
        when st_save            => ram_req_i <= '1'; ram_we <= '1';
        when st_push            => ram_req_i <= '1'; ram_we <= '1';
                                   off := '1' & std_logic_vector(d) & std_logic_vector(idx_reg(1 downto 0));
        when st_pop             => ram_req_i <= '1';
                                   off := '1' & std_logic_vector(d) & std_logic_vector(idx_reg(1 downto 0));
        when st_sp              => ram_req_i <= '1'; off := "01111" & std_logic_vector(idx_reg(0 downto 0));  -- R14, R15
        when st_spw             => ram_req_i <= '1'; ram_we <= '1'; off := "01111" & std_logic_vector(idx_reg(0 downto 0));
        when st_sw              => ram_req_i <= idx_reg(0); ram_we <= not op_reg(0);   -- a clock for tadr_reg first
        when others             => null;
      end case;
      if state_reg = st_fetch or state_reg = st_opnd then
        ram_addr <= std_logic_vector(pc_reg);
      elsif state_reg = st_tab or state_reg = st_sw then     -- LDT's table byte, the pointer
        ram_addr <= std_logic_vector(tadr_reg);
      else
        ram_addr <= CTX_HI & thr & off;
      end if;
    end process;

    process (state_reg, idx_reg, pc_reg, base_reg, rem_reg, depth_reg, running, err, cur_reg,
             outer, wv_reg, o1_reg, o2_reg, acc_reg, c_reg, iret_reg, start_pc, start_base, param)
      variable sel : natural range 0 to 11;
      variable fk  : boolean;
    begin
      -- 0 PC low, 1 PC high, 2 base, 3 flags, 4 count, 5 outer count, 6 wait/register byte,
      -- 7 start address low, 8 high, 9 start base, 10 $40, 11 $00 / ACC
      sel := 6;
      fk := iret_reg = "01";
      case state_reg is
        when st_save =>
          case to_integer(idx_reg) is
            when 0 => sel := 0; when 1 => sel := 1; when 2 => sel := 2; when 3 => sel := 3;
            when 4 => sel := 4; when others => sel := 11;
          end case;
        when st_push =>
          case to_integer(idx_reg) is
            when 0 => sel := 0; when 1 => sel := 1; when others => sel := 5;
          end case;
        when st_init =>
          case to_integer(idx_reg) is
            when 0 => sel := 7; when 1 => sel := 8; when 3 => sel := 9; when 4 => sel := 10;
            when others => sel := 11;
          end case;
        when others => null;
      end case;
      case sel is
        when 0 => ram_wdata <= std_logic_vector(pc_reg(7 downto 0));
        when 1 => ram_wdata <= std_logic_vector(pc_reg(15 downto 8));
        when 2 => ram_wdata <= std_logic_vector(base_reg);
        when 3 => ram_wdata <= err(to_integer(cur_reg)) & running(to_integer(cur_reg)) & c_reg &
                               rem_reg(8) & std_logic_vector(depth_reg);
        when 4 => ram_wdata <= std_logic_vector(rem_reg(7 downto 0));
        when 5 => ram_wdata <= std_logic_vector(outer);
        when 7 => if fk then ram_wdata <= o1_reg; else ram_wdata <= start_pc(7 downto 0); end if;
        when 8 => if fk then ram_wdata <= o2_reg; else ram_wdata <= start_pc(15 downto 8); end if;
        when 9 => if fk then ram_wdata <= std_logic_vector(base_reg); else ram_wdata <= start_base; end if;
        when 10 => ram_wdata <= x"40";
        when 11 => if state_reg = st_save then ram_wdata <= std_logic_vector(acc_reg); else ram_wdata <= x"00"; end if;
        when others =>
          if state_reg = st_par then ram_wdata <= param; else ram_wdata <= wv_reg; end if;
      end case;
    end process;

    -- a request is dropped while its ack comes in (ram_ack, then rack_reg), so it isn't granted twice
    ram_req   <= ram_req_i and not ram_ack and not rack_reg;

    ------------------------------------------------------------------ chip registers
    io_check  <= '1' when state_reg = st_chk else '0';
    io_req    <= '1' when state_reg = st_bus else '0';
    bus_we    <= '1' when is_wr else '0';
    bus_wdata <= o1_reg when op_reg(7) = '0' else std_logic_vector(acc_reg);

    -- frozen: no thread is loaded (a host start being served is not one)
    frozen <= '1' when run = '0' and (state_reg = st_idle or
                                          ((state_reg = st_init or state_reg = st_par) and iret_reg = "00" and
                                           call_reg = '0')) else '0';

    ------------------------------------------------------------------ next state
    process (state_reg, cur_reg, pc_reg, base_reg, depth_reg, rem_reg, budget_reg, endsl_reg, acc_reg, c_reg,
             lock_reg, call_reg, op_reg, o1_reg, o2_reg, o3_reg, oi_reg, idx_reg, tt_reg, wv_reg, iret_reg,
             nops, target, refn, is_wr, is_store, ptr_inc, st_rest, st_call,
             run, start, start_thread, start_params, tick_pending, tick_count, running, ready, pick, pick_valid,
             alu_x, alu_result, alu_c, rn_step, product, io_ok, io_rdata, rack_reg, rdat_reg, bus_ack)
      variable t      : integer;
      variable u      : integer;
      variable stall  : boolean;
      variable take   : boolean;
      variable callgo : boolean;                  -- a call is set up: load it
    begin
      callgo := false;
      state_next   <= state_reg;
      cur_next     <= cur_reg;
      pc_next      <= pc_reg;
      base_next    <= base_reg;
      depth_next   <= depth_reg;
      rem_next     <= rem_reg;
      budget_next  <= budget_reg;
      endsl_next   <= endsl_reg;
      acc_next     <= acc_reg;
      c_next       <= c_reg;
      lock_next    <= lock_reg;
      call_next    <= call_reg;
      op_next      <= op_reg;
      o1_next      <= o1_reg;
      o2_next      <= o2_reg;
      o3_next      <= o3_reg;
      oi_next      <= oi_reg;
      idx_next     <= idx_reg;
      tt_next      <= tt_reg;
      wv_next      <= wv_reg;
      iret_next    <= iret_reg;

      start_done   <= '0';
      sig_set      <= (others => '0');
      tick_take    <= '0';
      th           <= cur_reg;
      th_start     <= '0';
      th_stop      <= '0';
      th_fail      <= '0';
      th_suspend   <= '0';
      th_resume    <= '0';

      t := to_integer(cur_reg);
      u := to_integer(unsigned(op_reg(2 downto 0)));

      case state_reg is

        when st_idle =>
          idx_next <= (others => '0');
          call_next <= '0';
          if start = '1' and st_rest and not (st_call and run = '0') then          -- a host start whose thread is at rest
            tt_next <= start_thread; iret_next <= "00";
            if st_call then call_next <= '1';                   -- the thread stays as it is: waiting
            else th <= start_thread; th_start <= '1'; end if;
            state_next <= st_init;
          elsif run = '1' then
            if tick_pending = '1' then                          -- count the waits down
              tick_take <= '1';
              tt_next <= (others => '0');
              state_next <= st_tick;
            elsif pick_valid = '1' then
              cur_next <= pick;
              budget_next <= BUDGET;
              lock_next <= '0';
              state_next <= st_load;
            end if;
          end if;

        when st_init =>                                         -- write thread tt's context header
          if rack_reg = '1' then
            if idx_reg = 6 then
              idx_next <= (others => '0');
              if iret_reg /= "01" and start_params /= 0 then
                state_next <= st_par;
              else
                if iret_reg /= "01" then start_done <= '1'; end if;
                case iret_reg is
                  when "00" => state_next <= st_idle; callgo := call_reg = '1';
                  when "01" => state_next <= st_next;
                  when others => state_next <= st_after;
                end case;
              end if;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

        when st_par =>                                          -- ... and the start parameters, R0 on
          if rack_reg = '1' then
            if resize(idx_reg, 4) + 1 = start_params then
              idx_next <= (others => '0');
              start_done <= '1';
              if iret_reg = "00" then state_next <= st_idle; callgo := call_reg = '1';
              else state_next <= st_after; end if;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

        when st_tick =>
          if running(to_integer(tt_reg)) = '0' or ready(to_integer(tt_reg)) = '1' then
            if tt_reg = 7 then state_next <= st_idle; else tt_next <= tt_reg + 1; end if;
          elsif rack_reg = '1' then
            if rdat_reg = x"00" then
              th <= tt_reg; th_resume <= '1';
              if tt_reg = 7 then state_next <= st_idle; else tt_next <= tt_reg + 1; end if;
            else
              wv_next <= std_logic_vector(unsigned(rdat_reg) - 1);
              state_next <= st_tickw;
            end if;
          end if;

        when st_tickw =>
          if rack_reg = '1' then
            if tt_reg = 7 then state_next <= st_idle;
            else tt_next <= tt_reg + 1; state_next <= st_tick; end if;
          end if;

        when st_load =>                                         -- header bytes 0, 1, 3, 4, 5, 6
          if rack_reg = '1' then
            case to_integer(idx_reg) is
              when 0 => pc_next(7 downto 0) <= unsigned(rdat_reg);
              when 1 => pc_next(15 downto 8) <= unsigned(rdat_reg);
              when 2 => base_next <= unsigned(rdat_reg);
              when 3 => depth_next <= unsigned(rdat_reg(3 downto 0)); rem_next(8) <= rdat_reg(4);
                        c_next <= rdat_reg(5) and not call_reg;   -- (count bit 8 is 0 at any WAIT)
              when 4 => rem_next(7 downto 0) <= unsigned(rdat_reg);
              when others => acc_next <= unsigned(rdat_reg);
            end case;
            if idx_reg = 5 then
              idx_next <= (others => '0');
              state_next <= st_fetch;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

        when st_fetch =>
          if rack_reg = '1' then
            pc_next <= pc_reg + 1;
            op_next <= rdat_reg;
            endsl_next <= '0';
            oi_next <= (others => '0');
            if nops_of(rdat_reg) = 0 then state_next <= st_exec; else state_next <= st_opnd; end if;
          end if;

        when st_opnd =>
          if rack_reg = '1' then
            pc_next <= pc_reg + 1;
            case to_integer(oi_reg) is
              when 0 => o1_next <= rdat_reg;
              when 1 => o2_next <= rdat_reg;
              when others => o3_next <= rdat_reg;
            end case;
            if oi_reg + 1 = nops then
              state_next <= st_exec;
            else
              oi_next <= oi_reg + 1;
            end if;
          end if;

        when st_exec =>
          state_next <= st_next;                                -- most instructions: count them
          idx_next <= (others => '0');
          if op_reg(7 downto 6) = "00" or op_reg = x"C8" then   -- MOVE, MOVA
            state_next <= st_chk;
          elsif op_reg(7 downto 6) = "01" or op_reg = x"CE" then  -- WAIT, WAITL
            if op_reg(7) = '0' then wv_next <= "00" & op_reg(5 downto 0); else wv_next <= o1_reg; end if;
            th_suspend <= '1';
            endsl_next <= '1';
            state_next <= st_waitw;
          elsif op_reg(7 downto 6) = "10" or op_reg = x"F9" or op_reg = x"F1" then  -- REF, REFL, CALL
            if rem_reg = 1 then                                 -- last of a level: replace it
              pc_next <= target; rem_next <= refn;
              state_next <= st_after;
            elsif depth_reg = 8 then                            -- stack overflow
              th_fail <= '1';
              state_next <= st_save;
            else
              state_next <= st_push;
            end if;
          elsif op_reg = x"CC" then                             -- BASE
            base_next <= unsigned(o1_reg);
          elsif op_reg = x"D0" or op_reg = x"D1" then           -- LOCK, UNLOCK
            lock_next <= not op_reg(0);
          elsif op_reg = x"F0" then                             -- JUMP
            pc_next <= target;
          elsif op_reg = x"D2" then                             -- RET
            if depth_reg = 0 then
              th_fail <= '1';
              state_next <= st_save;
            else
              state_next <= st_pop;
            end if;
          elsif op_reg = x"D6" or op_reg = x"D7" or is_store then  -- WAITBIT, WAITCLR, STORE
            state_next <= st_chk;
          elsif op_reg = x"D5" then                             -- LDA (R14)+
            state_next <= st_sp;
          elsif op_reg = x"D3" then                             -- STOP
            if call_reg = '1' then state_next <= st_idle;       -- a call's end: the thread waits on
            else th_stop <= '1'; state_next <= st_save; end if;
          elsif op_reg(7 downto 3) = "11011" then               -- SIGNAL
            sig_set(u) <= '1';
          elsif op_reg(7 downto 3) = "11100" then               -- FORK
            if u = t then                                       -- onto itself: restart
              pc_next <= target; depth_next <= (others => '0'); rem_next <= (others => '0');
              call_next <= '0'; th_resume <= '1';               -- from a call: it takes the thread over
              state_next <= st_after;
            else                                                -- write its context, then count
              tt_next <= unsigned(op_reg(2 downto 0)); iret_next <= "01";
              th <= unsigned(op_reg(2 downto 0)); th_start <= '1';
              state_next <= st_init;
            end if;
          elsif op_reg(7 downto 3) = "11101" then               -- KILL
            th <= unsigned(op_reg(2 downto 0)); th_stop <= '1';
            if u = t then state_next <= st_save; end if;
          elsif op_reg = x"C9" then                             -- STA
            wv_next <= std_logic_vector(acc_reg);
            state_next <= st_regw;
          elsif op_reg(7 downto 3) = "11000" then               -- LDA, ADD, SUB, RSUB
            if op_reg(0) = '1' then
              state_next <= st_reg;                             -- Rn: read it first
            else
              acc_next <= alu_result; c_next <= alu_c;
            end if;
          elsif op_reg = x"CD" then                             -- SPLIT: the high nibble to Rn, the low one to ACC
            wv_next <= "0000" & std_logic_vector(acc_reg(7 downto 4));
            acc_next <= "0000" & acc_reg(3 downto 0);
            state_next <= st_regw;
          elsif op_reg = x"FE" or op_reg = x"FA" or op_reg = x"FB" then  -- LDT, JZ, JNZ with Rn: read it first
            state_next <= st_reg;
          elsif op_reg = x"CB" or op_reg = x"CF" or op_reg = x"F8" then  -- INC, MUL, DJNZ
            state_next <= st_reg;
          elsif op_reg = x"D4" then                                            -- LDA TICK
            acc_next <= tick_count;
          elsif op_reg = x"F6" then                             -- LDT
            state_next <= st_tab;
          elsif op_reg(7 downto 3) = "11110" and op_reg(2 downto 1) /= "11" then   -- JZ JNZ JC JNC ($F2-$F5)
            case op_reg(2 downto 0) is
              when "010" => take := acc_reg = 0;
              when "011" => take := acc_reg /= 0;
              when "100" => take := c_reg = '1';
              when others => take := c_reg = '0';
            end case;
            if take then pc_next <= target; end if;
          else                                                  -- reserved
            th_fail <= '1';
            state_next <= st_save;
          end if;

        when st_chk =>                                          -- the chip address, checked a clock ago
          state_next <= st_next;                                -- not allowed: MOVE, MOVA, WAITBIT go on
          if io_ok = '1' then
            state_next <= st_bus;
          elsif is_store then                                   -- reads 0: STORE stores 0
            idx_next <= (others => '0');
            state_next <= st_sp;
          elsif op_reg = x"D7" then                             -- reads 0: WAITCLR stalls
            th_resume <= '1';
            pc_next <= pc_reg - 3;
            state_next <= st_save;
          end if;

        when st_bus =>
          if bus_ack = '1' then
            if is_wr then
              state_next <= st_next;
            elsif is_store then
              idx_next <= (others => '0');
              state_next <= st_sp;
            else
              state_next <= st_busr;
            end if;
          end if;

        when st_sp =>                                           -- the pointer: R14 into o1, R15 into o2
          if rack_reg = '1' then                                -- (o1, STORE's I/O address, is done with)
            if idx_reg(0) = '0' then
              o1_next <= rdat_reg;
              idx_next <= idx_reg + 1;
            else
              o2_next <= rdat_reg;
              idx_next <= (others => '0');
              if rdat_reg(7 downto 1) = CTX_HI then             -- into the context area: error
                th_fail <= '1';
                state_next <= st_save;
              else
                wv_next <= io_rdata;                            -- (STORE's byte)
                state_next <= st_sw;
              end if;
            end if;
          end if;

        when st_sw =>                                           -- the byte, to or from R15:R14
          if idx_reg(0) = '0' then
            idx_next <= idx_reg + 1;                            -- tadr_reg takes the new pointer
          elsif rack_reg = '1' then
            if op_reg(0) = '1' then acc_next <= unsigned(rdat_reg); end if; -- LDA (R14)+
            wv_next <= std_logic_vector(ptr_inc);               -- R14 + 1
            idx_next <= (others => '0');
            state_next <= st_spw;
          end if;

        when st_spw =>                                          -- the pointer: R14 + 1, and R15 + 1 on a carry
          if rack_reg = '1' then
            if idx_reg(0) = '0' and o1_reg = x"FF" then
              wv_next <= std_logic_vector(ptr_inc);             -- R15 + 1
              idx_next <= idx_reg + 1;
            else
              state_next <= st_next;
            end if;
          end if;

        when st_busr =>                                         -- WAITBIT/WAITCLR: the byte read (io_rdata)
          if op_reg(0) = '0' then stall := (io_rdata and o2_reg) /= x"00";
          else stall := (io_rdata and o2_reg) = x"00"; end if;
          if stall then
            th_resume <= '1';                                   -- (from a call: it takes the thread over)
            pc_next <= pc_reg - 3;                              -- try again on the next turn
            state_next <= st_save;
          else
            state_next <= st_next;
          end if;

        when st_reg =>                                          -- a register's value: ALU, DJNZ, LDT addr,Rn
          if rack_reg = '1' then
            if op_reg(5) = '1' and op_reg(2 downto 1) /= "00" then  -- LDT, JZ, JNZ with Rn: ACC = Rn, then
              acc_next <= alu_x;                                -- the instruction without it ($F2, $F3, $F6)
              op_next(3) <= '0';
              state_next <= st_exec;
            elsif op_reg(3 downto 2) = "11" then                -- MUL: the product is there in a clock
              state_next <= st_mul;
            elsif op_reg(3) = '1' then                          -- DJNZ, INC
              wv_next <= std_logic_vector(rn_step);
              state_next <= st_regw;
            else
              acc_next <= alu_result; c_next <= alu_c;
              state_next <= st_next;
            end if;
          end if;

        when st_mul =>                                          -- MUL: the high byte to Rn, the low one to ACC
          acc_next <= product(7 downto 0);
          wv_next <= std_logic_vector(product(15 downto 8));
          state_next <= st_regw;

        when st_regw =>                                         -- STA, DJNZ, INC, SPLIT, MUL: write the register
          if rack_reg = '1' then
            if op_reg(4 downto 3) = "11" and wv_reg /= x"00" then pc_next <= target; end if;
            state_next <= st_next;
          end if;

        when st_tab =>                                          -- LDT
          if rack_reg = '1' then
            acc_next <= unsigned(rdat_reg);
            state_next <= st_next;
          end if;

        when st_waitw =>
          if rack_reg = '1' then state_next <= st_next; end if;

        when st_push =>
          if rack_reg = '1' then
            if idx_reg = 2 then
              depth_next <= depth_reg + 1;
              pc_next <= target; rem_next <= refn;
              idx_next <= (others => '0');
              state_next <= st_after;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

        when st_pop =>
          if rack_reg = '1' then
            case to_integer(idx_reg) is
              when 0 => pc_next(7 downto 0) <= unsigned(rdat_reg);
              when 1 => pc_next(15 downto 8) <= unsigned(rdat_reg);
              when others => rem_next <= resize(unsigned(rdat_reg), 9);
            end case;
            if idx_reg = 2 then
              depth_next <= depth_reg - 1;
              idx_next <= (others => '0');
              state_next <= st_after;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

        when st_next =>                                         -- count the instruction
          idx_next <= (others => '0');
          if rem_reg = 1 then
            state_next <= st_pop;                               -- the level is done
          else
            if rem_reg /= 0 then rem_next <= rem_reg - 1; end if;
            state_next <= st_after;
          end if;

        when st_after =>                                        -- between instructions
          idx_next <= (others => '0');
          if start = '1' and start_thread /= cur_reg and st_rest and not st_call then   -- serve a host start first
            tt_next <= start_thread; iret_next <= "10";
            th <= start_thread; th_start <= '1';
            state_next <= st_init;
          elsif endsl_reg = '1' or running(t) = '0' or
                ((budget_reg = 0 or run = '0') and lock_reg = '0' and call_reg = '0') then
            state_next <= st_save;
          else
            if budget_reg /= 0 then budget_next <= budget_reg - 1; end if;
            state_next <= st_fetch;
          end if;

        when st_save =>                                         -- header bytes 0, 1, 3, 4, 5, 6
          if rack_reg = '1' then
            if idx_reg = 5 then
              idx_next <= (others => '0');
              state_next <= st_idle;
            else
              idx_next <= idx_reg + 1;
            end if;
          end if;

      end case;

      if callgo then                                            -- a call is set up: run it now, whoever is ready
        cur_next <= tt_reg;
        budget_next <= BUDGET;
        lock_next <= '0';
        state_next <= st_load;
      end if;
    end process;

  end generate;

  g_off : if not ENABLE generate
    cpu_do    <= (others => '0');
    sig_any   <= '0';
    ram_req   <= '0';
    ram_we    <= '0';
    ram_addr  <= (others => '0');
    ram_wdata <= (others => '0');
    bus_req   <= '0';
    bus_we    <= '0';
    bus_addr  <= (others => '0');
    bus_wdata <= (others => '0');
  end generate;

end architecture;
