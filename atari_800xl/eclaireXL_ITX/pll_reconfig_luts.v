//-------------------------------------------------------------------------
// (c) 2026 mark watson
// I am happy for anyone to use this for non-commercial use.
// If my vhdl files are used commercially or otherwise sold,
// please contact me for explicit permission at scrameta (gmail).
// This applies for source and binary form and derived works.
//-------------------------------------------------------------------------

// The cells of pll_reconfig_small that the Fitter changes, once it has placed the PLL.
// It is free to use any of the 18 output counters for c0 to c3, and either of the two PLLs of a pair. So it writes the
// result into the LUT masks of the cells in front of the PLL's cntsel and read. The masks here are only the start:
// cnt_physical=cnt_logical, fpll_1=0, read_out=read_in.
// So these stay cells of their own: same names, inputs and masks as in altera_pll_reconfig_core.v, and dont_touch.
module pll_reconfig_luts
(
	input  wire [4:0] cnt_logical,
	output wire [4:0] cnt_physical,
	output wire       fpll_1,       // 1: the second PLL of the pair, which has the counters in reverse order
	input  wire       read_in,
	output wire       read_out
);
	wire gnd /*synthesis keep*/;
	assign gnd = 1'b0;

	cyclonev_lcell_comb lcell_cnt_sel_0 (
		.dataa(cnt_logical[0]), .datab(cnt_logical[1]), .datac(cnt_logical[2]),
		.datad(cnt_logical[3]), .datae(cnt_logical[4]), .dataf(gnd), .combout(cnt_physical[0]));
	defparam lcell_cnt_sel_0.lut_mask = 64'hAAAAAAAAAAAAAAAA;
	defparam lcell_cnt_sel_0.dont_touch = "on";

	cyclonev_lcell_comb lcell_cnt_sel_1 (
		.dataa(cnt_logical[0]), .datab(cnt_logical[1]), .datac(cnt_logical[2]),
		.datad(cnt_logical[3]), .datae(cnt_logical[4]), .dataf(gnd), .combout(cnt_physical[1]));
	defparam lcell_cnt_sel_1.lut_mask = 64'hCCCCCCCCCCCCCCCC;
	defparam lcell_cnt_sel_1.dont_touch = "on";

	cyclonev_lcell_comb lcell_cnt_sel_2 (
		.dataa(cnt_logical[0]), .datab(cnt_logical[1]), .datac(cnt_logical[2]),
		.datad(cnt_logical[3]), .datae(cnt_logical[4]), .dataf(gnd), .combout(cnt_physical[2]));
	defparam lcell_cnt_sel_2.lut_mask = 64'hF0F0F0F0F0F0F0F0;
	defparam lcell_cnt_sel_2.dont_touch = "on";

	cyclonev_lcell_comb lcell_cnt_sel_3 (
		.dataa(cnt_logical[0]), .datab(cnt_logical[1]), .datac(cnt_logical[2]),
		.datad(cnt_logical[3]), .datae(cnt_logical[4]), .dataf(gnd), .combout(cnt_physical[3]));
	defparam lcell_cnt_sel_3.lut_mask = 64'hFF00FF00FF00FF00;
	defparam lcell_cnt_sel_3.dont_touch = "on";

	cyclonev_lcell_comb lcell_cnt_sel_4 (
		.dataa(cnt_logical[0]), .datab(cnt_logical[1]), .datac(cnt_logical[2]),
		.datad(cnt_logical[3]), .datae(cnt_logical[4]), .dataf(gnd), .combout(cnt_physical[4]));
	defparam lcell_cnt_sel_4.lut_mask = 64'hFFFF0000FFFF0000;
	defparam lcell_cnt_sel_4.dont_touch = "on";

	cyclonev_lcell_comb lcell_fpll_0_1 (
		.dataa(1'b0), .combout(fpll_1));
	defparam lcell_fpll_0_1.lut_mask = 64'hAAAAAAAAAAAAAAAA;
	defparam lcell_fpll_0_1.dont_touch = "on";

	cyclonev_lcell_comb lcell_dprio_read (
		.dataa(fpll_1), .datab(read_in), .datac(1'b0),
		.datad(1'b0), .datae(1'b0), .dataf(1'b0), .combout(read_out));
	defparam lcell_dprio_read.lut_mask = 64'hCCCCCCCCCCCCCCCC;
	defparam lcell_dprio_read.dont_touch = "on";
endmodule
