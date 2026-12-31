// pll_reconfig_small and Altera's altera_pll_reconfig get the same register writes, those of pll.c for each video mode.
// Then the writes that reach the PLL have to be the same, in the same order, and so does all that the PLL holds after them.
`timescale 1ns/1ps
module tb_pll_reconfig;
	reg clk = 0;
	always #10 clk = ~clk;

	reg write = 0;
	reg [3:0] addr = 0;
	reg [31:0] data = 0;

	wire [63:0] ref_to, ref_from, small_to, small_from;

	// Which physical counters the Fitter used
	reg [4:0] placed [0:3];
	reg placed_fpll_1;

	integer errors = 0;
	integer cycle = 0;

	altera_pll_reconfig_top #(.device_family("Cyclone V"), .ENABLE_MIF(0)) ref_core
	(
		.mgmt_clk(clk), .mgmt_reset(1'b0), .mgmt_waitrequest(), .mgmt_read(1'b0), .mgmt_write(write), .mgmt_readdata(),
		.mgmt_address({2'b00,addr}), .mgmt_writedata(data), .mgmt_byteenable(4'b0000),
		.reconfig_to_pll(ref_to), .reconfig_from_pll(ref_from)
	);
	pll_model #(.NAME("ref")) ref_pll (.to_pll(ref_to), .from_pll(ref_from));

	pll_reconfig_small small_core
	(
		.CLK(clk), .WRITE_ENABLE(write), .ADDR(addr), .DATA(data),
		.RECONFIG_TO_PLL(small_to), .RECONFIG_FROM_PLL(small_from)
	);
	pll_model #(.NAME("small")) small_pll (.to_pll(small_to), .from_pll(small_from));

	// Every clock, all pins of the PLL but the counter to phase shift and the byte enables, which only matter with a phase
	// shift or a write. During power up also the writes, of 0 to each address. Later those may come in other clocks
	reg power_up = 1;
	integer power_up_writes = 0;
	always @(negedge clk)
	begin
		cycle = cycle+1;
		if ({ref_to[63:37],ref_to[31:28],ref_to[1]} !== {small_to[63:37],small_to[31:28],small_to[1]})
		begin
			$display("FAIL: control pins, clock %0d: %h %h",cycle,ref_to,small_to);
			errors = errors+1;
		end
		if (power_up && (ref_to[3:2] !== small_to[3:2] || (ref_to[2] && ref_to[27:4] !== small_to[27:4])))
		begin
			$display("FAIL: power up clock %0d: %h %h",cycle,ref_to,small_to);
			errors = errors+1;
		end
		if (power_up && ref_to[2]) power_up_writes = power_up_writes+1;
	end

	reg [31:0] settings [0:255]; // m c0 c1 c2 c3 cp bw k for each mode, from pll.c
	integer modes;

	task send(input [3:0] a, input [31:0] d);
		begin
			@(negedge clk); write = 1; addr = a; data = d;
			@(negedge clk); write = 0; addr = a; data = d; // the output of pll_fifo stays
			repeat (3) @(negedge clk);
		end
	endtask

	task reconfigure(input integer mode, input integer seed, input same_order);
		integer i;
		begin
			ref_pll.clear(seed);
			small_pll.clear(seed);
			send(4,settings[mode*8]);
			for (i=1;i<5;i=i+1) send(5,settings[mode*8+i]);
			send(9,settings[mode*8+5]);
			send(8,settings[mode*8+6]);
			send(7,settings[mode*8+7]);
			if (ref_pll.writes!=0 || small_pll.writes!=0)
			begin
				$display("FAIL: written before the start");
				errors = errors+1;
			end
			send(2,1);
			repeat (200) @(negedge clk);

			if (ref_pll.writes!=21 || small_pll.writes!=21)
			begin
				$display("FAIL: writes: %0d %0d",ref_pll.writes,small_pll.writes);
				errors = errors+1;
			end
			for (i=0;i<21;i=i+1)
				if (same_order && ref_pll.log[i] !== small_pll.log[i])
				begin
					$display("FAIL: mode %0d write %0d: %h %h",mode,i,ref_pll.log[i],small_pll.log[i]);
					errors = errors+1;
				end
			for (i=0;i<64;i=i+1)
				if (ref_pll.mem[i] !== small_pll.mem[i] || (^small_pll.mem[i])===1'bx)
				begin
					$display("FAIL: mode %0d word %h: %h %h",mode,i,ref_pll.mem[i],small_pll.mem[i]);
					errors = errors+1;
				end
		end
	endtask

	task place(input fpll_1, input [4:0] c0, input [4:0] c1, input [4:0] c2, input [4:0] c3);
		begin
			placed_fpll_1 = fpll_1;
			placed[0] = c0; placed[1] = c1; placed[2] = c2; placed[3] = c3;
			@(negedge clk);
		end
	endtask

	integer mode, trial, k, used;
	reg [4:0] pick [0:3];
	reg up;

	initial
	begin
		$readmemh("settings.hex",settings);
		modes = 0;
		while (settings[modes*8] !== 32'hxxxxxxxx) modes = modes+1;
		if (modes!=4) begin $display("FAIL: %0d modes in pll.c, 4 expected",modes); errors = errors+1; end

		ref_pll.clear(1);
		small_pll.clear(1);
		place(0,0,1,2,3);
		repeat (600) @(negedge clk);
		power_up = 0;
		if (power_up_writes<64) begin $display("FAIL: %0d writes at power up",power_up_writes); errors = errors+1; end

		for (mode=0;mode<modes;mode=mode+1) reconfigure(mode,100+mode,1);
		// back and forth, as when the menu changes the video standard
		for (mode=modes-1;mode>=0;mode=mode-1) reconfigure(mode,200+mode,1);

		// All other places of the counters
		for (trial=0;trial<400;trial=trial+1)
		begin
			used = 0;
			up = 1;
			for (k=0;k<4;k=k+1)
			begin
				pick[k] = $urandom_range(17,0);
				while (used & (1<<pick[k])) pick[k] = $urandom_range(17,0);
				used = used | (1<<pick[k]);
				if (k>0 && pick[k]<pick[k-1]) up = 0;
			end
			place(trial[0],pick[0],pick[1],pick[2],pick[3]);
			// The original goes by physical counter, so the order of c0 to c3 may differ
			reconfigure(trial%modes,1000+trial,up);
		end

		if (errors==0) $display("PASS: %0d modes, 400 counter placements",modes);
		else $display("FAILED: %0d errors",errors);
		$finish;
	end
endmodule
