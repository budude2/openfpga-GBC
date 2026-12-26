// Modified 2026-12-15 by Javier (RndMnkIII), Sega X Board port: input i_stick_dirs: the stick-to-D-pad terms can be switched off. See Analogizer.md.
// SPDX-License-Identifier: GPL-3.0-or-later
//
// analogizer_n64 - Nintendo 64 controllers (Joybus) on the Analogizer SNAC port.
// Part of the BAZSET common Analogizer layer. Joybus engine and pin map by @RndMnkIII: the bit
// timing and the one-line-at-a-time polling are those of an_joybus.sv in MIRLO64 (same author),
// reduced to what an arcade core needs (the controller-state command, no accessories).
//
// Up to four pads, one wire each, polled ONE AT A TIME (never two lines at once), a slot of
// SLOT_US per port. N_PADS says how many ports the core uses: the ports above it are never
// driven and never read, so a two-player core polls every 2 x SLOT_US and leaves bank 0 alone.
//
//   port   cartridge-port pin       SNAC signal (adapter configuration A)     direction
//     0    cart_tran_pin30          IO5                                       its own
//     1    cart_tran_pin31          IO6                                       its own
//     2    cart_tran_bank0[4]       IO3                                       bank 0's (one for its bits)
//     3    cart_tran_bank0[7]       IN4                                       bank 0's (one for its bits)
//
// The adapter is the N64 SNAC board with its cable harness: a pull-up to 3.3 V on each data line.
// The FPGA never drives a 1. A line is either pulled low (the pin an output with the value 0) or
// let go (an input, high-Z) and the pull-up makes the 1; the pin's value and the level
// translator's direction are two signals (see o_pin30_dir ... o_bk0_out below).
// Bank 0 has a single direction for its four bits: while port 2 or 3 is pulled low the bank is
// an output, the line being polled low and the other bits high (the level the pull-up gives);
// the rest of the time it is an input, so a pad's reply is never fought.
//
// Joybus, one transaction (n64brew.dev/wiki/Joybus_Protocol):
//   console -> pad   command 0x01 (controller state), high bit first, then a stop bit
//   pad -> console   4 bytes: {A B Z Start Up Down Left Right} {Rst 0 L R Cup Cdown Cleft Cright}
//                    {stick X, signed} {stick Y, signed}
// A bit is a 4 us cell: a 1 is 1 us low + 3 us high, a 0 is 3 us low + 1 us high. The console's
// stop bit is 1 us low, then the line is let go. A reply bit is read 2 us after its falling edge.
// A pad is "present" after one good reply and until MISS polls in a row have none (a poll lost to
// noise is not a pad taken out); an absent pad reads as no buttons and a centred stick.
//
// The words out are in the Pocket's key layout (docs: Analogizer.md), 16 bits a port:
//   [0] up    [1] down  [2] left  [3] right  [4] A  [5] B  [6] X  [7] Y
//   [8] L1    [9] R1    [10] L2   [11] R2    [12] L3 [13] R3 [14] select [15] start
// N64 -> Pocket: D-pad or stick (beyond +-STICK_TH, the stick's range is about +-80) -> directions;
//   A -> A, B -> B, C-Left -> X, C-Up -> Y, C-Down -> L2, C-Right -> R2, L -> L1, R -> R1,
//   Z -> select (coin in the arcade cores), Start -> start. The pad's reset flag (L+R+Start) is dropped.
// o_joy is the stick for a core that wants it analogue: 16 bits a port {Y, X}, unsigned, centre
// about 0x80, Y small = up (the convention of the PSX analogue pads in this layer).
//
// i_clk is the core's clk_vid; CLK_HZ must be its frequency in Hz.
//
`default_nettype none

module analogizer_n64 #(
    parameter int CLK_HZ        = 50_000_000,   // i_clk frequency
    parameter int N_PADS        = 2,            // ports used by the core: 1..4
    parameter int SLOT_US       = 250,          // a port's slot (a poll takes about 175 us, 140 for an empty port)
    parameter int MISS          = 32,           // polls without a reply before a pad is gone
    parameter int FIRST_WAIT_US = 100,          // how long the first bit of a reply is waited for
    parameter int STICK_TH      = 32            // stick -> direction threshold (signed, +-80 full scale)
) (
    input  wire         i_clk,
    input  wire         i_ena,                  // N64 pads are the chosen controller type
    input  wire         i_stick_dirs,           // 1: the stick also sets the D-pad bits of o_key (0: D-pad only)
    input  wire  [3:0]  i_si,                   // the lines as the pins read them: [0] pin30 [1] pin31 [2] bank0[4] [3] bank0[7]
    // cartridge port, same convention as the SNAC module (OUT is only seen while DIR is 1)
    output wire         o_pin30_dir,            // 1: pin 30 pulled low (its value is always 0)
    output wire         o_pin31_dir,            // 1: pin 31 pulled low (its value is always 0)
    output wire         o_bk0_dir,              // 1: bank 0 an output
    output wire  [7:4]  o_bk0_out,
    // pads
    output wire  [3:0]  o_present,
    output wire  [63:0] o_key,                  // 4 x 16, port 0 at [15:0]
    output wire  [63:0] o_joy                   // 4 x 16 {Y, X}, port 0 at [15:0]
);

localparam int NP = (N_PADS < 1) ? 1 : ((N_PADS > 4) ? 4 : N_PADS);

// ---- time, in i_clk cycles (rounded to the nearest)
localparam int CLK_KHZ = CLK_HZ / 1000;
localparam int C_US1   = (CLK_KHZ * 1  + 500) / 1000;
localparam int C_US2   = (CLK_KHZ * 2  + 500) / 1000;
localparam int C_US3   = (CLK_KHZ * 3  + 500) / 1000;
localparam int C_US4   = (CLK_KHZ * 4  + 500) / 1000;
localparam int C_US6   = (CLK_KHZ * 6  + 500) / 1000;
localparam int C_GAP   = (CLK_KHZ * 10 + 500) / 1000;                  // between transactions
localparam int C_SLOT  = (CLK_KHZ * SLOT_US + 500) / 1000;
localparam int C_FIRST = (CLK_KHZ * FIRST_WAIT_US + 500) / 1000;

// ---- the lines: three flip-flops, then the edge detector
wire [3:0] si_s;
reg  [3:0] si_q;
analogizer_synch #(.WIDTH(4)) si_sync (.i(i_si), .o(si_s), .clk(i_clk), .rise(), .fall());
always @(posedge i_clk) si_q <= si_s;

// ---- the engine
localparam [2:0] S_IDLE = 3'd0, S_TX = 3'd1, S_STOP = 3'd2, S_WF = 3'd3, S_SM = 3'd4, S_FIN = 3'd5;

reg  [2:0]  st;
reg  [1:0]  sel;                // the port polled next
reg  [1:0]  port;               // the port of the transaction under way
reg  [19:0] t;                  // time in the state
reg  [19:0] per;                // time since the slot began
reg  [2:0]  bit_i;
reg  [7:0]  tsh;                // the command, shifting out
reg  [5:0]  rcnt;               // reply bits read
reg  [31:0] ash;                // the reply
reg         drive;              // the line of `port` is pulled low
reg         ok;                 // the whole reply came
reg  [3:0]  pres;
reg  [5:0]  miss_q [0:3];
reg  [15:0] btn_r  [0:3];       // the N64's 16 button bits (A is bit 15 ... C-right bit 0)
reg  [15:0] stk_r  [0:3];       // {Y, X}, signed
integer     k;

wire line = si_s[port];
wire fall = si_q[port] & ~si_s[port];

always @(posedge i_clk) begin
    if (!i_ena) begin
        st <= S_IDLE; sel <= 2'd0; port <= 2'd0; t <= 20'd0; per <= 20'd0; drive <= 1'b0; ok <= 1'b0;
        pres <= 4'd0; bit_i <= 3'd0; rcnt <= 6'd0; tsh <= 8'd0; ash <= 32'd0;
        for (k = 0; k < 4; k = k + 1) begin miss_q[k] <= 6'd0; btn_r[k] <= 16'd0; stk_r[k] <= 16'd0; end
    end else begin
        if (per != 20'hFFFFF) per <= per + 20'd1;
        case (st)
        S_IDLE: begin
            drive <= 1'b0;
            if (t < C_GAP) t <= t + 20'd1;
            else if (per >= C_SLOT - 1) begin
                port <= sel; per <= 20'd0; t <= 20'd0;
                tsh <= 8'h01; bit_i <= 3'd0; rcnt <= 6'd0; ok <= 1'b0;
                st <= S_TX;
            end
        end
        S_TX: begin                                 // a 4 us cell a bit: low 1 us (a 1) or 3 us (a 0)
            t <= t + 20'd1;
            drive <= (t < (tsh[7] ? C_US1 : C_US3));
            if (t == C_US4 - 1) begin
                t <= 20'd0;
                tsh <= {tsh[6:0], 1'b0};
                if (bit_i == 3'd7) st <= S_STOP; else bit_i <= bit_i + 3'd1;
            end
        end
        S_STOP: begin                               // 1 us low, then let go and listen
            t <= t + 20'd1;
            drive <= (t < C_US1);
            if (t == C_US1) begin t <= 20'd0; drive <= 1'b0; st <= S_WF; end
        end
        S_WF: begin                                 // a bit's falling edge (the first may take a while: the pad's delay)
            t <= t + 20'd1;
            if (fall) begin t <= 20'd0; st <= S_SM; end
            else if (t == ((rcnt == 6'd0) ? C_FIRST : C_US6)) st <= S_FIN;      // nothing more comes
        end
        S_SM: begin                                 // 2 us after the edge: a 1 has let go (1 us low), a 0 has not (3 us)
            t <= t + 20'd1;
            if (t == C_US2) begin
                t <= 20'd0;
                ash <= {ash[30:0], line};
                rcnt <= rcnt + 6'd1;
                if (rcnt == 6'd31) begin ok <= 1'b1; st <= S_FIN; end
                else st <= S_WF;
            end
        end
        S_FIN: begin
            st <= S_IDLE; t <= 20'd0; drive <= 1'b0;
            if (ok) begin
                pres[sel]  <= 1'b1;
                miss_q[sel] <= 6'd0;
                btn_r[sel] <= ash[31:16] & 16'hFF3F;            // (the reset flag and the always-0 bit: out)
                stk_r[sel] <= {ash[7:0], ash[15:8]};            // {Y, X}
            end else if (miss_q[sel] == MISS) begin
                pres[sel]  <= 1'b0;
                btn_r[sel] <= 16'd0;
                stk_r[sel] <= 16'd0;
            end else miss_q[sel] <= miss_q[sel] + 6'd1;
            sel <= (sel == NP - 1) ? 2'd0 : sel + 2'd1;
        end
        default: st <= S_IDLE;
        endcase
    end
end

// ---- the pins: one line at a time, the others let go
wire [3:0] pull = drive ? (4'b0001 << port) : 4'b0000;
assign o_pin30_dir = pull[0];
assign o_pin31_dir = pull[1];
assign o_bk0_dir   = pull[2] | pull[3];
assign o_bk0_out   = {~pull[3], 1'b1, 1'b1, ~pull[2]};          // (bit 7 port 3's line, bit 4 port 2's: low to pull, the rest high)

// ---- N64 -> the Pocket's keys
function [15:0] to_pocket(input [15:0] b, input [15:0] s, input sd);
    reg signed [8:0] x, y;
    reg up, down, left, right;
    begin
        x     = {s[7],  s[7:0]};
        y     = {s[15], s[15:8]};
        up    = b[11] | (sd & (y >  STICK_TH));
        down  = b[10] | (sd & (y < -STICK_TH));
        left  = b[9]  | (sd & (x < -STICK_TH));
        right = b[8]  | (sd & (x >  STICK_TH));
        //          start  select  R3    L3    R2    L2    R1    L1    Y     X     B      A      dirs
        to_pocket = {b[12], b[13], 1'b0, 1'b0, b[0], b[2], b[4], b[5], b[3], b[1], b[14], b[15], right, left, down, up};
    end
endfunction

genvar g;
generate
    for (g = 0; g < 4; g = g + 1) begin : g_pad
        assign o_key[16*g +: 16] = to_pocket(btn_r[g], stk_r[g], i_stick_dirs);
        assign o_joy[16*g +: 16] = {~(stk_r[g][15:8] ^ 8'h80), stk_r[g][7:0] ^ 8'h80};
    end
endgenerate
assign o_present = pres;

endmodule

`default_nettype wire
