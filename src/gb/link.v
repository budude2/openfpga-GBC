module link #(
  parameter CLK_DIV = 511
)(
  // system signals
  input clk_sys,
  input ce,
  input rst,

  input sel_sc,
  input sel_sb,
  input cpu_wr_n,
  input sc_start_in,
  input sc_int_clock_in,
  input sc_fast_in,          // CGB high speed clock (SC bit 1), tie low outside CGB mode

  input [7:0] sb_in,

  input serial_clk_in,
  input serial_data_in,

  output serial_clk_out,
  output serial_data_out,
  output [7:0] sb,
  output serial_irq,
  output reg sc_start,
  output reg sc_int_clock,
  output reg sc_fast,
  
  	// savestates              
  input  [63:0] SaveStateBus_Din, 
  input  [9:0]  SaveStateBus_Adr, 
  input         SaveStateBus_wren,
  input         SaveStateBus_rst, 
  output [63:0] SaveStateBus_Dout
);

// savestates
wire [17:0] SS_Link;
wire [17:0] SS_Link_BACK;

eReg_SavestateV #(0, 8, 17, 0, 64'h0000000000000000) iREG_SAVESTATE_HDMA (clk_sys, SaveStateBus_Din, SaveStateBus_Adr, SaveStateBus_wren, SaveStateBus_rst, SaveStateBus_Dout, SS_Link_BACK, SS_Link);  


reg [7:0] sb_r = 0;
assign sb = sb_r;

reg [3:0] serial_counter;

reg serial_out_r = 0;
assign serial_data_out = serial_out_r;

reg serial_clk_out_r = 1;
assign serial_clk_out = serial_clk_out_r;

reg serial_irq_r;
assign serial_irq = serial_irq_r;

reg [8:0] serial_clk_div; //8192Hz

reg [1:0]  serial_clk_in_last;

// High speed divider: ce / 16 = 262144 Hz (524288 Hz in double speed)
localparam [8:0] CLK_DIV_FAST = 9'd15;
wire [8:0] div_max = sc_fast ? CLK_DIV_FAST : CLK_DIV[8:0];

// Two flip-flop synchronizers for the link port pins. They run on every clk_sys
// cycle, not on ce, to keep the delay short enough for the high speed clock.
reg [1:0] sck_meta = 2'b11;
reg [1:0] sin_meta = 2'b11;
wire sck_in = sck_meta[1];
wire sin    = sin_meta[1];

always @(posedge clk_sys) begin
	sck_meta <= {sck_meta[0], serial_clk_in};
	sin_meta <= {sin_meta[0], serial_data_in};
end

assign SS_Link_BACK[    0] = sc_start        ;
assign SS_Link_BACK[    1] = sc_int_clock    ;
assign SS_Link_BACK[ 5: 2] = serial_counter  ;
assign SS_Link_BACK[    6] = serial_out_r    ;
assign SS_Link_BACK[    7] = serial_clk_out_r;
assign SS_Link_BACK[16: 8] = serial_clk_div  ;
assign SS_Link_BACK[   17] = sc_fast         ;

// serial master
always @(posedge clk_sys) begin
	if(rst) begin
		sc_start         <= SS_Link[    0]; //1'b0;
		sc_int_clock     <= SS_Link[    1]; //1'b0;
		serial_counter   <= SS_Link[ 5: 2]; //4'd0;
		serial_out_r     <= SS_Link[    6]; //1'b0;
		serial_clk_out_r <= SS_Link[    7]; //1'b0;
		serial_clk_div   <= SS_Link[16: 8]; //9'd0;
		sc_fast          <= SS_Link[   17]; //1'b0;

		sb_r <= sb_in;
		serial_clk_in_last <= {1'b0,sck_in};
	end else if (ce) begin 
		serial_irq_r <= 1'b0;
		if (sel_sc && !cpu_wr_n) begin     //cpu write
			sc_start <= sc_start_in;
			sc_int_clock <= sc_int_clock_in;
			sc_fast <= sc_fast_in;
			if (sc_start_in) begin                   //enable transfer
				serial_clk_div <= sc_fast_in ? CLK_DIV_FAST : CLK_DIV[8:0];
				serial_counter <= 4'd8;
				serial_clk_out_r <= 1'b1;
			//serial_clk_in_last <= serial_clk_in;
				serial_clk_in_last <= {1'b0,sck_in};
			end
		end else if (sel_sb && !cpu_wr_n) begin
			sb_r <= sb_in;
		end else if (sc_start) begin // serial transfer
		if (sc_int_clock) begin   // internal clock
			serial_clk_div <= serial_clk_div - 9'd1;
	
			if (serial_counter != 0) begin
				if (serial_clk_div == (div_max >> 1) + 9'd1) begin
				serial_clk_out_r <= ~serial_clk_out_r;
				serial_out_r <= sb[7];
				end else if (!serial_clk_div) begin
				sb_r <= {sb[6:0], sin};
						serial_clk_out_r <= ~serial_clk_out;
				serial_counter <= serial_counter - 1'd1;
				serial_clk_div <= div_max;
				end
			end else begin
				serial_irq_r <= 1'b1;
				sc_start <= 1'b0;
				serial_clk_div <= div_max;
				serial_counter <= 4'd8;
			end
		end else begin  // external clock
				serial_clk_in_last[0] <= sck_in;
				serial_clk_in_last[1] <=  serial_clk_in_last[0] ;
				if (serial_clk_in_last[1] != serial_clk_in_last[0]) begin
						if (serial_clk_in_last[1] == 0) begin
							serial_out_r <= sb[7];                 // send out bit to linked gb
							serial_counter <= serial_counter - 1'd1;
						end else begin                               // posedge external clock
						sb_r <= {sb[6:0], sin};        // capture bit into sb
						if (serial_counter == 0) begin            // read in 8 bits?
							serial_irq_r <= 1'b1;                  // set interrupt, reset counter/sc_start for next read
							sc_start <= 1'b0;
							serial_counter <= 4'd8;
						end
					end
				end
			end
		end
	end
end

endmodule
// vim:sw=3:ts=3:et:
