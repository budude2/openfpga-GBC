// Two link ports crossed like two Pockets with a cable: independent clocks,
// wire delay, one master (internal clock) and one slave (external clock).
`timescale 1ns/1ps

// Simulation stand-in for the VHDL savestate register
module eReg_SavestateV #(parameter Adr=0, index=0, upper=0, lower=0, parameter [63:0] def=0)
  (input clk, input [63:0] BUS_Din, input [9:0] BUS_Adr, input BUS_wren, input BUS_rst,
   output [63:0] BUS_Dout, input [upper:lower] Din, output [upper:lower] Dout);
  assign Dout = def[upper:lower];
  assign BUS_Dout = 64'd0;
endmodule

module port (
  input clk, input ds,              // ds: CPU double speed
  input sck_i, input si, output sck_o, output so
);
  reg [2:0] div = 0;
  always @(posedge clk) div <= div + 3'd1;
  wire ce = ds ? (div[1:0] == 0) : (div == 0);

  reg rst = 1, sel_sc = 0, sel_sb = 0, wr_n = 1, start = 0, master = 0, fast = 0;
  reg [7:0] din = 0;
  wire [7:0] sb;
  wire irq, sc_start, sc_int_clock, sc_fast;
  integer irqs = 0;
  reg irq_d = 0;
  always @(posedge clk) begin
    irq_d <= irq;
    if (irq && !irq_d) irqs <= irqs + 1;
  end

  link link (
    .clk_sys(clk), .ce(ce), .rst(rst),
    .sel_sc(sel_sc), .sel_sb(sel_sb), .cpu_wr_n(wr_n),
    .sc_start_in(start), .sc_int_clock_in(master), .sc_fast_in(fast),
    .sb_in(din), .serial_clk_in(sck_i), .serial_data_in(si),
    .serial_clk_out(sck_o), .serial_data_out(so), .sb(sb),
    .serial_irq(irq), .sc_start(sc_start), .sc_int_clock(sc_int_clock), .sc_fast(sc_fast),
    .SaveStateBus_Din(64'd0), .SaveStateBus_Adr(10'd0),
    .SaveStateBus_wren(1'b0), .SaveStateBus_rst(1'b0), .SaveStateBus_Dout()
  );

  task cpu_write(input is_sc, input [7:0] v);
    do @(negedge clk); while (div != 0);
    din = v; sel_sc = is_sc; sel_sb = !is_sc; wr_n = 0;
    start = v[7]; fast = v[1]; master = v[0];
    @(negedge clk);
    sel_sc = 0; sel_sb = 0; wr_n = 1;
  endtask
endmodule

module tb;
  reg clk_a = 0, clk_b = 0;
  // 33.55 MHz on both sides, slightly different, unrelated phase
  always #14.901 clk_a = ~clk_a;
  initial begin #7.3; forever #14.903 clk_b = ~clk_b; end

  reg ds_a = 0, ds_b = 0;
  wire sck_a, so_a, sck_b, so_b;
  wire #40 sck_ab = sck_a;   // level shifters and cable
  wire #40 so_ab  = so_a;
  wire #40 so_ba  = so_b;

  port a (.clk(clk_a), .ds(ds_a), .sck_i(sck_ab), .si(so_ba), .sck_o(sck_a), .so(so_a)); // master
  port b (.clk(clk_b), .ds(ds_b), .sck_i(sck_ab), .si(so_ab), .sck_o(sck_b), .so(so_b)); // slave

  integer errors = 0;

  initial begin
    repeat (20) @(negedge clk_a);
    a.rst = 0; b.rst = 0;

    for (int m = 0; m < 8; m++) begin
      automatic bit fast = m[0];
      automatic int bad = 0;
      realtime t0, t1;
      ds_a = m[1]; ds_b = m[2];
      #20000;
      for (int n = 0; n < 200; n++) begin
        automatic byte unsigned x = $urandom, y = $urandom;
        automatic int ia = a.irqs, ib = b.irqs;
        b.cpu_write(0, y);
        b.cpu_write(1, {1'b1, 5'd0, fast, 1'b0});
        a.cpu_write(0, x);
        #(100 + $urandom % 2900);
        a.cpu_write(1, {1'b1, 5'd0, fast, 1'b1});
        t0 = $realtime;
        fork
          wait (a.irqs != ia && b.irqs != ib);
          #3000000;
        join_any
        disable fork;
        t1 = $realtime;
        #5000;
        if (a.irqs == ia || b.irqs == ib || a.sb !== y || b.sb !== x) bad++;
      end
      $display("fast=%0d master_2x=%0d slave_2x=%0d  byte time %6.1f us  errors %0d/200",
               fast, ds_a, ds_b, (t1 - t0) / 1000.0, bad);
      errors += bad;
    end
    if (errors != 0) $fatal(1, "FAIL");
    $display("PASS");
    $finish;
  end
endmodule
