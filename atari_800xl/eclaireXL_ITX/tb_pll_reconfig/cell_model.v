// The LUT of the FPGA for simulation, and in the cells of the PLL reconfiguration what the Fitter would make of it.
// tb_pll_reconfig sets which physical counter each of c0 to c3 has, and which PLL of the pair it is.
module cyclonev_lcell_comb
#(
	parameter lut_mask = 64'h0,
	parameter dont_touch = "off"
)
(
	input dataa, input datab, input datac, input datad, input datae, input dataf,
	output reg combout
);
	string name;
	integer bit_no;
	wire [4:0] logical = {datae,datad,datac,datab,dataa};
	wire [4:0] physical = logical<4 ? tb_pll_reconfig.placed[logical[1:0]] : logical;

	initial
	begin
		$sformat(name,"%m");
		bit_no = -1;
		for (int i=0;i<name.len()-13;i=i+1)
		begin
			if (name.substr(i,i+13)=="lcell_cnt_sel_") bit_no = name[i+14]-"0";
			if (name.substr(i,i+13)=="lcell_fpll_0_1") bit_no = 10;
			if (name.substr(i,i+13)=="lcell_dprio_re") bit_no = 11;
		end
		if (bit_no<0) begin $display("FAIL: unknown cell %s",name); $finish; end
	end

	always @(*)
		case (bit_no)
			10: combout = tb_pll_reconfig.placed_fpll_1;
			11: combout = lut_mask[{2'b00,1'b0,1'b0,datab,dataa}];
			default: combout = physical[bit_no];
		endcase
endmodule
