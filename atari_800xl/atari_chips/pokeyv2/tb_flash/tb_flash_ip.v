// The Altera flash IP as changed for PokeyMAX (flash_NN/flash/synthesis/submodules), with a
// model of the flash block, which Altera only supplies encrypted. Random reads, writes, page and
// sector erases and write protection changes, mostly at the sector limits. Checked: the flash is
// programmed or erased exactly when the sector is writable, with the right address and data.
// With LOCKSTEP the unchanged IP (modules renamed old_*) runs beside it, and everything that
// goes to the flash block or back to the master must be the same in every half clock.
`timescale 1 ps / 1 ps
`include "params.vh"

module altera_std_synchronizer #(parameter depth = 2) (input clk, reset_n, din, output dout);
  reg [depth-1:0] r;
  always @(posedge clk or negedge reset_n) if (!reset_n) r <= 0; else r <= {r[depth-2:0], din};
  assign dout = r[depth-1];
endmodule

module lpm_shiftreg #(parameter lpm_type = "", lpm_width = 32, lpm_direction = "LEFT")
  (input [lpm_width-1:0] data, input clock, enable, load, aclr, output shiftout);
  reg [lpm_width-1:0] r;
  always @(posedge clock or posedge aclr)
    if (aclr) r <= 0; else if (enable) r <= load ? data : {r[lpm_width-2:0], 1'b0};
  assign shiftout = r[lpm_width-1];
endmodule

// Same ports as the encrypted block. drdout shows the latched address, so that a read of the
// wrong word is seen.
module altera_onchip_flash_block #(parameter DEVICE_FAMILY = "", PART_NAME = "", IS_DUAL_BOOT = "",
    IS_ERAM_SKIP = "", IS_COMPRESSED_IMAGE = "", INIT_FILENAME = "", MIN_VALID_ADDR = 0,
    MAX_VALID_ADDR = 0, MIN_UFM_VALID_ADDR = 0, MAX_UFM_VALID_ADDR = 0, ADDR_RANGE1_END_ADDR = 0,
    ADDR_RANGE2_END_ADDR = 0, ADDR_RANGE1_OFFSET = 0, ADDR_RANGE2_OFFSET = 0, ADDR_RANGE3_OFFSET = 0,
    DEVICE_ID = "", INIT_FILENAME_SIM = "")
  (input xe_ye, se, arclk, arshft, input [22:0] ardin, input drclk, drshft, drdin, nprogram, nerase,
   nosc_ena, par_en, output reg [31:0] drdout, output reg busy, se_pass, sp_pass, output osc);
  reg [22:0] ar = 0;
  reg [31:0] dr = 0;
  integer cnt = 0, programs = 0, erases = 0;
  assign osc = tb.osc;
  initial begin busy = 0; se_pass = 0; sp_pass = 0; drdout = 0; end
  always @(posedge arclk) ar <= ardin;
  always @(posedge drclk) begin
    if (drshft) dr <= {dr[30:0], drdin}; else drdout <= {9'h155, ar};
  end
  always @(negedge nprogram) programs = programs + 1;
  always @(negedge nerase) erases = erases + 1;
  always @(posedge osc)                          // sometimes the flash does not react at all
    if (nprogram && nerase) begin cnt <= 0; busy <= 0; end
    else if (!tb.dead) begin
      cnt <= cnt + 1;
      busy <= cnt >= 2 && cnt < tb.busylen;
      if (cnt == tb.busylen) begin se_pass <= !nerase; sp_pass <= !nprogram; end
    end
endmodule

module tb;
  reg clock = 0, osc = 0, reset_n = 0, dead = 0;
  integer busylen = 10;
  always #4359 clock = ~clock;
  always #3001 osc = ~osc;

  reg csr_addr = 0, csr_read = 0, csr_write = 0, rd = 0, wr = 0;
  reg [31:0] csr_wd = 0, wd = 0;
  reg [`AVMM_DATA_ADDR_WIDTH-1:0] addr = 0;
  wire [31:0] csr_q, q;
  wire waitreq, valid;

`define PORTS(w,v,d,c) (.clock(clock), .reset_n(reset_n), .avmm_data_addr(addr), .avmm_data_read(rd), \
    .avmm_data_writedata(wd), .avmm_data_write(wr), .avmm_data_readdata(d), .avmm_data_waitrequest(w), \
    .avmm_data_readdatavalid(v), .avmm_data_burstcount(2'b01), .avmm_csr_addr(csr_addr), \
    .avmm_csr_read(csr_read), .avmm_csr_writedata(csr_wd), .avmm_csr_write(csr_write), .avmm_csr_readdata(c))
  altera_onchip_flash #(`PARAMS) dut `PORTS(waitreq, valid, q, csr_q);

`ifdef LOCKSTEP
  wire [31:0] csr_q0, q0;
  wire waitreq0, valid0;
  old_altera_onchip_flash #(`PARAMS) ref0 `PORTS(waitreq0, valid0, q0, csr_q0);
`define BUS(i) {i.flash_xe_ye, i.flash_se, i.flash_arclk, i.flash_arshft, i.flash_drclk, i.flash_drshft, \
    i.flash_drdin, i.flash_nprogram, i.flash_nerase}
  integer compared = 0;
  always @(clock) if (reset_n) begin
    #4000;                                       // the end of each half clock
    compared = compared + 1;
    if (`BUS(dut) !== `BUS(ref0) || {waitreq, valid, q, csr_q} !== {waitreq0, valid0, q0, csr_q0}
        || (!dut.flash_arclk && dut.flash_ardin_wire !== ref0.flash_ardin_wire)
        || dut.altera_onchip_flash_block.ar !== ref0.altera_onchip_flash_block.ar) begin
      $display("FAIL: differs from the unchanged IP at %0t", $time); $fatal;
    end
  end
`endif

  integer seed = 1, n, r, s, k;
  integer nw = 0, nwp = 0, ne = 0, nep = 0, nr = 0, p0, e0;
  reg [4:0] wp = 5'h1f;
  reg [22:0] ea, xa;
  reg ok;
  reg [31:0] lim [0:9];
  reg [31:0] map [1:5];
  reg [22:0] e_ar;                               // the address when the erase started
  always @(negedge dut.flash_nerase) e_ar = dut.altera_onchip_flash_block.ar;

  function integer rnd(input integer m); rnd = $unsigned($random(seed)) % m; endfunction
  function writable(input [31:0] a);
    reg [4:0] w; begin
      w = ~(wp | `SECTOR_READ_PROTECTION_MODE);
      writable = (w[0] && a >= lim[0] && a <= lim[1]) || (w[1] && a >= lim[2] && a <= lim[3]) ||
                 (w[2] && a >= lim[4] && a <= lim[5]) || (w[3] && a >= lim[6] && a <= lim[7]) ||
                 (w[4] && a >= lim[8] && a <= lim[9]);
    end
  endfunction
  function [22:0] conv(input [22:0] a);
    conv = a <= `ADDR_RANGE1_END_ADDR ? a + `ADDR_RANGE1_OFFSET :
           a <= `ADDR_RANGE2_END_ADDR ? a + `ADDR_RANGE2_OFFSET : a + `ADDR_RANGE3_OFFSET;
  endfunction
  function [`AVMM_DATA_ADDR_WIDTH-1:0] anaddr(input integer x);
    anaddr = rnd(3) == 0 ? rnd(1 << `AVMM_DATA_ADDR_WIDTH) : lim[rnd(10)] + rnd(5) - 2;
  endfunction
  task check(input c, input [8*30-1:0] what);
    if (!c) begin $display("FAIL: %0s at %0t (operation %0d)", what, $time, n); $fatal; end
  endtask
  task csrw(input [31:0] d);
    begin
      csr_addr <= 1; csr_wd <= d; csr_write <= 1; @(posedge clock);
      csr_write <= 0; csr_wd <= $random(seed);
    end
  endtask
  task access(input w, input [`AVMM_DATA_ADDR_WIDTH-1:0] a, input [31:0] d);
    begin
      addr <= a; wd <= d; wr <= w; rd <= !w;
      @(posedge clock); while (waitreq) @(posedge clock);
      wr <= 0; rd <= 0; addr <= $random(seed); wd <= $random(seed);
    end
  endtask
  task idle;                                     // until the status register says so
    begin
      repeat (4) @(posedge clock);
      while (dut.csr_status_wire[1:0] != 0) @(posedge clock);
    end
  endtask

  initial begin
    lim[0] = `SECTOR1_START_ADDR; lim[1] = `SECTOR1_END_ADDR; lim[2] = `SECTOR2_START_ADDR;
    lim[3] = `SECTOR2_END_ADDR; lim[4] = `SECTOR3_START_ADDR; lim[5] = `SECTOR3_END_ADDR;
    lim[6] = `SECTOR4_START_ADDR; lim[7] = `SECTOR4_END_ADDR; lim[8] = `SECTOR5_START_ADDR;
    lim[9] = `SECTOR5_END_ADDR;
    map[1] = `SECTOR1_MAP; map[2] = `SECTOR2_MAP; map[3] = `SECTOR3_MAP; map[4] = `SECTOR4_MAP;
    map[5] = `SECTOR5_MAP;
    #100000 reset_n = 1; repeat (10) @(posedge clock);
    for (n = 0; n < `OPS; n = n + 1) begin
      r = rnd(10); dead = rnd(40) == 0; busylen = 5 + rnd(60);
      p0 = dut.altera_onchip_flash_block.programs; e0 = dut.altera_onchip_flash_block.erases;
      if (r < 2) begin                           // protection only
        wp = rnd(4) == 0 ? 5'h1f : $random(seed);
        csrw({4'hf, wp, 23'h7fffff});
        repeat (3) @(posedge clock);             // it takes 3 clocks to get through
      end else if (r < 5) begin                  // write, the address new in the same clock
        s = $random(seed); k = anaddr(0); ok = writable(k);
        access(1, k, s); idle;
        check(dut.altera_onchip_flash_block.programs - p0 == ok, "program");
        check(dut.altera_onchip_flash_block.erases == e0, "erase during a write");
        if (ok) begin
          check(dut.altera_onchip_flash_block.ar == conv(k), "program address");
          check(dut.altera_onchip_flash_block.dr == s, "program data");
          check(dut.csr_status_wire[3] == !dead, "write status");
          nw = nw + 1;
        end else nwp = nwp + 1;
      end else if (r < 7) begin                  // erase, sometimes with new protection bits
        // the erase address is only taken when idle, so wait as pokeycfg does
        idle;
        if (rnd(2) == 0) wp = $random(seed);
        if (rnd(2) == 0) begin                   // sector
          s = rnd(7); ea = {s[2:0], 20'hfffff};
          ok = s >= 1 && s <= 5 && !(((wp | `SECTOR_READ_PROTECTION_MODE) >> (s-1)) & 1);
          k = s >= 1 && s <= 5 ? map[s] : 0;
          xa = {k[2:0], 1'b0, 19'h7ffff};
        end else begin                           // page
          k = anaddr(0); ea = {3'b111, 20'h0} | k;
          ok = writable(k); xa = conv(k);
        end
        if (rnd(4) == 0) begin                   // a read starts in the same clock and goes first
          csr_addr <= 1; csr_wd <= {4'hf, wp, ea}; csr_write <= 1;
          addr <= anaddr(0); rd <= 1; @(posedge clock); csr_write <= 0;
          while (waitreq) @(posedge clock);
          rd <= 0; addr <= $random(seed);
        end else begin
          csrw({4'hf, wp, ea});
          if (rnd(2) == 0) access(0, anaddr(0), 0); // a read that has to wait for the erase
        end
        idle; idle;
        check(dut.altera_onchip_flash_block.erases - e0 == ok, "erase");
        check(dut.altera_onchip_flash_block.programs == p0, "program during an erase");
        if (ok) begin check(e_ar == xa, "erase address"); ne = ne + 1; end
        else nep = nep + 1;
      end else begin                             // read
        k = anaddr(0);
        access(0, k, 0);
        while (!valid) @(posedge clock);
        if (k <= `MAX_VALID_ADDR) begin
          check(q[31:23] == 9'h155 && q[22:0] == conv(k), "read");
          nr = nr + 1;
        end
        if (rnd(2) == 0) idle;
      end
    end
    check(nw > 100 && nwp > 100 && ne > 100 && nep > 100 && nr > 100, "too few operations");
    $display("tb_flash_ip passed: %0d writes, %0d refused, %0d erases, %0d refused, %0d reads",
      nw, nwp, ne, nep, nr);
`ifdef LOCKSTEP
    $display("  same as the unchanged IP in %0d half clocks", compared);
`endif
    $finish;
  end
endmodule
