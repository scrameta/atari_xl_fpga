// The reconfiguration port of the PLL: 64 words of 16 bits. Read data is there two clocks after the read, for one clock.
// Before that it is X, so that data taken at the wrong time shows in the results.
module pll_model #(parameter NAME="")
(
	input [63:0] to_pll,
	output [63:0] from_pll
);
	reg [15:0] mem [0:63];
	reg [15:0] read1, read2;
	reg [21:0] log [0:255]; // address and data of all writes since clear
	integer writes, reads, i;

	wire clk = to_pll[0];
	wire [5:0] addr = to_pll[9:4];

	assign from_pll = {46'd0,1'b1,1'b1,read2};

	// Data the PLL has before: anything, but the same for both
	task clear(input integer seed);
		integer s;
		begin
			s = seed;
			for (i=0;i<64;i=i+1) mem[i] = $random(s);
			writes = 0;
			reads = 0;
		end
	endtask

	always @(posedge clk)
	begin
		read1 <= to_pll[3] ? mem[addr] : 16'hxxxx;
		read2 <= read1;
		if (to_pll[3]) reads = reads+1;
		if (to_pll[2] && to_pll[1] && !to_pll[29])
		begin
			mem[addr] <= to_pll[25:10];
			log[writes] = {addr,to_pll[25:10]};
			writes = writes+1;
			if (to_pll[27:26]!=2'b11 || to_pll[3]) begin $display("FAIL: %s bad write",NAME); tb_pll_reconfig.errors = tb_pll_reconfig.errors+1; end
		end
	end
endmodule
