// SID_pair with a flash, and its output summed over each 1MHz tick of 57 clocks
module sid_player(
	input CLK, input RESET_N,
	input [4:0] ADDR, input [7:0] DATA, input WRITE,             // a register write to both SIDs, one per tick
	output reg signed [23:0] SUM_8580, output reg signed [23:0] SUM_6581
);
	reg [31:0] rom [0:65535];
	initial $readmemh("rom.hex", rom);

	reg [5:0] count;
	reg enable, write;
	reg [4:0] addr;
	reg [7:0] data;
	reg signed [23:0] acc0, acc1;
	wire [31:0] audio;
	wire signed [15:0] audio0 = audio[15:0];
	wire signed [15:0] audio1 = audio[31:16];

	// flash: about 4 clocks a read, the SIDs take turns
	reg [1:0] state;
	reg who;
	reg [1:0] ready;
	reg [31:0] rom_data;
	reg [16:0] rom_addr;
	wire [16:0] rom_addr1, rom_addr2;
	wire [1:0] request;
	wire next_who = request[!who] ? !who : who;

	always @(posedge CLK)
		if (!RESET_N) begin
			count <= 0; enable <= 0; write <= 0;
			state <= 0; who <= 0; ready <= 0;
			acc0 <= 0; acc1 <= 0;
		end else begin
			count <= count==56 ? 0 : count+1;
			enable <= count==56;
			write <= WRITE && count==30;
			addr <= ADDR;
			data <= DATA;

			if (count==0) begin
				SUM_8580 <= acc0; SUM_6581 <= acc1;
				acc0 <= audio0; acc1 <= audio1;
			end else begin
				acc0 <= acc0+audio0; acc1 <= acc1+audio1;
			end

			ready <= 0;
			case (state)
			0: if (request!=0 && ready==0) begin
				who <= next_who;
				rom_addr <= next_who ? rom_addr2 : rom_addr1;
				state <= 1;
			end
			1: state <= 2;
			default: begin
				rom_data <= rom[rom_addr[15:0]];
				ready <= 2'b01<<who;
				state <= 0;
			end
			endcase
		end

	SID_pair sids(.CLK(CLK), .RESET_N(RESET_N), .ENABLE(enable),
		.ADDR(addr), .WRITE_ENABLE({write,write}), .READ_ENABLE(2'b00), .DI(data),
		.POT_X(1'b0), .POT_Y(1'b0), .SIDTYPE(2'b10), .EXT1(2'b00), .EXT2(2'b00), .EXT_ADC(32'h0),
		.ROM_ADDR1(rom_addr1), .ROM_ADDR2(rom_addr2), .ROM_REQUEST(request), .ROM_READY(ready), .ROM_DATA(rom_data),
		.AUDIO_OUT(audio));
endmodule
