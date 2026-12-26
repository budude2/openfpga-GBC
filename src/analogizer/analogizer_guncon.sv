// SPDX-License-Identifier: GPL-3.0-or-later
// GunCon (G-Con45 / NPC-103) through SNAC PSX for Line of Fire on the Sega X Board.
// Analogizer adapter and guncon_sio.sv by @RndMnkIII; gun sync, shot calibration and
// coordinate conversion follow the GunCon test of his Analogizer Toolbox. 2026-12-16.
//
//  * 'allow' (gun game and a PSX SNAC type) puts the composite sync on 'sync_low' so
//    the gun can measure the beam.
//  * Player 1's gun goes in port 1 of the SNAC adapter, player 2's in port 2. The normal
//    PSX reader reports 'id_seen' when port 1 answers with ID 0x63. Only then 'ena' hands
//    the pins to guncon_sio.sv, polled once per frame after the last visible line. After
//    LOST_POLLS failed polls of gun 1 the pins go back to the pad reader.
//  * Position: 0..255 per axis, as the game's gun ADC (MAME lightgun ports):
//        aim_x = (X - X_ORG) * 5/8      X counts 8 MHz periods from the hsync edge
//        aim_y = (Y - Y_ORG) * 8/7      Y counts lines from the vsync edge
//    The factors are for 320x224 at 6.25 MHz. Without light the last position is kept.
//  * Gun, as the two buttons of each cabinet gun: trigger = vulcan (fire), A = missile /
//    grenade launcher (bomb). B = insert coin, the same line as the Pocket's Select.
//  * No PlayStation pad is needed (nor read) in gun mode: coin, start and both MISSILE
//    buttons come from the Pocket (core_top.sv: Select, Start, Y).
//  * Calibration: hold the Pocket's X ('cal_btn') and shoot the centre of the screen.
//    That trigger pull is not fired in game. Each gun keeps its own offsets.
//  * Range: with X held, the D-pad stretches that side of the screen (1/64 of the distance
//    to the centre per press); with L held too it shrinks it. For both guns; the centre
//    set by the calibration shot does not move. Kept until the core is left.
//  * Two players: a GunCon in port 2 is detected by itself. The guns are then read on
//    alternate frames and both measure from the same sync line.
`default_nettype none

module analogizer_guncon #(
    parameter integer X_ORG      = 82,   // 8 MHz periods from the hsync edge to pixel 0
    parameter integer Y_ORG      = 21,   // lines from the vsync edge to line 0
    parameter integer LOST_POLLS = 64,   // failed gun polls before giving the pins back
    parameter integer LOST2      = 4,    // failed reads before the second gun is gone
    parameter integer HOLDOFF    = 32    // frames ignoring 'id_seen' after giving the port back
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        allow,            // gun game, Analogizer on and a PSX SNAC type
    input  wire        id_seen,          // pad reader: a device answered ID 0x63 (pulse)

    // guncon_sio
    output reg         ena,
    output reg         poll_tgl,
    input  wire        done_tgl,
    input  wire        upd1,             // this poll read port 1
    input  wire        ok,
    input  wire [15:0] buttons,          // active low
    input  wire [15:0] x,
    input  wire [15:0] y,
    input  wire        upd2,             // this poll read port 2
    input  wire        ok2,              // second gun on port 2
    input  wire [15:0] buttons2,
    input  wire [15:0] x2,
    input  wire [15:0] y2,
    input  wire        cal_btn,          // calibrate button of the console (active high)
    input  wire [4:0]  adj_btn,          // {L, right, left, down, up} of the console (active high)

    // raster sent to the CRT (active high)
    input  wire        hs,
    input  wire        vs,
    input  wire        vblank,

    // player 1
    output wire [7:0]  aim_x,
    output wire [7:0]  aim_y,
    output wire        fire,
    output wire        bomb,
    // player 2
    output reg         two,              // the second gun is there
    output wire [7:0]  aim2_x,
    output wire [7:0]  aim2_y,
    output wire        fire2,
    output wire        bomb2,
    // shared control
    output wire        coin,
    output reg         sync_low          // 1: pull the gun sync line low
);

    // Composite sync as the CRT gets it: VS is resampled on the hsync leading edge
    // (as openFPGA_Pocket_Analogizer does) and composite = HS XNOR VS.
    reg hs_d = 1'b0, gun_vs = 1'b0;
    wire gun_vs_next = (hs & ~hs_d) ? vs : gun_vs;     // no glitch where VS changes
    always @(posedge clk) begin
        hs_d     <= hs;
        gun_vs   <= gun_vs_next;
        sync_low <= allow & (hs ^ gun_vs_next);
    end

    reg vb_d = 1'b0, done_d = 1'b0;
    wire vb_rise = vblank & ~vb_d;
    wire done    = done_tgl ^ done_d;

    // one poll per frame, between the last visible line and the vertical sync
    always @(posedge clk) begin
        vb_d   <= vblank;
        done_d <= done_tgl;
        if (ena && vb_rise) poll_tgl <= ~poll_tgl;
    end

    // ------------------------------------------------- range of each side of the screen
    reg signed [6:0] gain_l = 7'sd0, gain_r = 7'sd0, gain_u = 7'sd0, gain_d = 7'sd0;
    reg [4:0] adj_1 = 5'd0, adj_2 = 5'd0;
    reg [3:0] adj_q = 4'd0;
    wire [3:0] press = adj_2[3:0] & ~adj_q;

    // one press: one step, within -16..+32
    function automatic signed [6:0] step(input signed [6:0] v, input shrink);
        step = shrink ? (v > -7'sd16 ? v - 7'sd1 : v) : (v < 7'sd32 ? v + 7'sd1 : v);
    endfunction

    always @(posedge clk) begin
        adj_1 <= adj_btn;
        adj_2 <= adj_1;
        adj_q <= adj_2[3:0];
        if (ena && cal_btn) begin
            if (press[0]) gain_u <= step(gain_u, adj_2[4]);
            if (press[1]) gain_d <= step(gain_d, adj_2[4]);
            if (press[2]) gain_l <= step(gain_l, adj_2[4]);
            if (press[3]) gain_r <= step(gain_r, adj_2[4]);
        end
    end

    // ------------------------------------------------- the two guns
    wire        clr = rst || !allow || !ena;
    wire        fire_1, bomb_1, coin_1, fire_2, bomb_2, coin_2;

    analogizer_gun #(.X_ORG(X_ORG), .Y_ORG(Y_ORG)) gun1 (
        .clk(clk), .clr(clr), .upd(ena && done && upd1), .ok(ok), .buttons(buttons), .x(x), .y(y), .cal(cal_btn),
        .gain_l(gain_l), .gain_r(gain_r), .gain_u(gain_u), .gain_d(gain_d),
        .aim_x(aim_x), .aim_y(aim_y), .fire(fire_1), .bomb(bomb_1), .coin(coin_1));
    analogizer_gun #(.X_ORG(X_ORG), .Y_ORG(Y_ORG)) gun2 (
        .clk(clk), .clr(clr), .upd(ena && done && upd2 && ok2), .ok(ok2), .buttons(buttons2), .x(x2), .y(y2), .cal(cal_btn),
        .gain_l(gain_l), .gain_r(gain_r), .gain_u(gain_u), .gain_d(gain_d),
        .aim_x(aim2_x), .aim_y(aim2_y), .fire(fire_2), .bomb(bomb_2), .coin(coin_2));

    assign fire  = fire_1;
    assign bomb  = bomb_1;
    assign fire2 = fire_2 & two;
    assign bomb2 = bomb_2 & two;
    assign coin  = coin_1 | (coin_2 & two);

    reg [6:0] lost = 7'd0;
    reg [6:0] hold = 7'd0;                // frames after giving the port back
    reg [2:0] lost2 = 3'd0;

    initial begin
        ena = 1'b0; poll_tgl = 1'b0; two = 1'b0;
        sync_low = 1'b0;
    end

    always @(posedge clk) begin
        if (rst || !allow) begin
            ena <= 1'b0; lost <= 7'd0; hold <= 7'd0; two <= 1'b0; lost2 <= 3'd0;
        end else begin
            if (vb_rise && hold != 7'd0) hold <= hold - 7'd1;
            if (!ena) begin
                if (id_seen && hold == 7'd0) begin ena <= 1'b1; lost <= 7'd0; end
                two <= 1'b0; lost2 <= 3'd0;
            end else if (done) begin
                // second gun: there while port 2 answers as a GunCon
                if (upd2) begin
                    if (ok2) begin two <= 1'b1; lost2 <= 3'd0; end
                    else if (two) begin
                        if (lost2 == 3'(LOST2 - 1)) two <= 1'b0;
                        lost2 <= lost2 + 3'd1;
                    end
                end
                // first gun gone?
                if (upd1) begin
                    if (ok) lost <= 7'd0;
                    else if (lost == 7'(LOST_POLLS - 1)) begin
                        ena <= 1'b0; hold <= 7'(HOLDOFF);
                    end else lost <= lost + 7'd1;
                end
            end
        end
    end
endmodule

// One gun: buttons and position of its last read, with its own centre calibration.
module analogizer_gun #(
    parameter integer X_ORG = 82,
    parameter integer Y_ORG = 21
)(
    input  wire        clk,
    input  wire        clr,              // no gun in use: buttons released
    input  wire        upd,              // this gun has just been read (pulse)
    input  wire        ok,
    input  wire [15:0] buttons,          // active low
    input  wire [15:0] x,
    input  wire [15:0] y,
    input  wire        cal,              // a calibrate button is held
    input  wire signed [6:0] gain_l,     // range of each side, 64ths more than nominal
    input  wire signed [6:0] gain_r,
    input  wire signed [6:0] gain_u,
    input  wire signed [6:0] gain_d,
    output reg  [7:0]  aim_x,
    output reg  [7:0]  aim_y,
    output reg         fire,
    output reg         bomb,
    output reg         coin
);
    // ------------------------------------------------- screen position of the last shot
    wire signed [11:0] dx = $signed({2'b00, x[9:0]}) - 12'(X_ORG);
    wire signed [11:0] dy = $signed({3'b000, y[8:0]}) - 12'(Y_ORG);
    wire signed [14:0] dx5 = $signed({dx[11], dx, 2'b00}) + dx;                 // x5
    wire signed [11:0] raw_x = dx5 >>> 3;                                       // x5/8
    wire signed [11:0] raw_y = dy + (dy >>> 3) + (dy >>> 6);                    // ~x8/7

    // calibration: offsets that bring a shot at the screen centre to (128,128)
    reg signed [11:0] cal_x = 12'sd0, cal_y = 12'sd0;

    function automatic [7:0] clamp8(input signed [13:0] v);
        clamp8 = v[13] ? 8'd0 : (|v[12:8]) ? 8'd255 : v[7:0];
    endfunction

    // distance from the screen centre of the last lit reading, then stretched per side
    reg signed [11:0] off_x = 12'sd0, off_y = 12'sd0;
    wire signed [7:0]  mul_x = 8'sd64 + 8'(off_x[11] ? gain_l : gain_r);
    wire signed [7:0]  mul_y = 8'sd64 + 8'(off_y[11] ? gain_u : gain_d);
    reg signed [19:0] prod_x = 20'sd0, prod_y = 20'sd0;
    always @(posedge clk) begin
        prod_x <= off_x * mul_x;
        prod_y <= off_y * mul_y;
        aim_x  <= clamp8(14'sd128 + 14'(prod_x >>> 6));
        aim_y  <= clamp8(14'sd128 + 14'(prod_y >>> 6));
    end

    // X = 1 is the gun's "no light" / "unexpected light" answer
    wire seen = ok && (x[15:1] != 15'd0);

    wire trig_n = buttons[13], a_n = buttons[3], b_n = buttons[14];
    wire trig = ok & ~trig_n, side_a = ok & ~a_n, side_b = ok & ~b_n;
    wire cal_pull = cal && trig && !trig_q;          // a new trigger pull while calibrating

    reg       trig_q = 1'b0;
    reg       cal_pend = 1'b0;            // calibration shot waiting for a lit reading
    reg       cal_shot = 1'b0;            // that trigger pull is still held: not fired
    reg [2:0] cal_wait = 3'd0;

    initial begin
        aim_x = 8'd128; aim_y = 8'd128; fire = 1'b0; bomb = 1'b0; coin = 1'b0;
    end

    always @(posedge clk) begin
        if (clr) begin
            trig_q <= 1'b0; cal_pend <= 1'b0; cal_shot <= 1'b0;
            fire <= 1'b0; bomb <= 1'b0; coin <= 1'b0;
        end else if (upd) begin
            trig_q <= trig;
            // buttons
            if (!trig)         cal_shot <= 1'b0;
            else if (cal_pull) cal_shot <= 1'b1;
            fire  <= trig && !cal && !cal_shot;
            bomb  <= side_a;
            coin  <= side_b;
            if (cal_pull) begin cal_pend <= 1'b1; cal_wait <= 3'd4; end
            else if (cal_pend) begin
                cal_wait <= cal_wait - 3'd1;
                if (cal_wait == 3'd1) cal_pend <= 1'b0;
            end
            // position
            if (seen) begin
                if (cal_pend || cal_pull) begin
                    cal_pend <= 1'b0;
                    cal_x <= 12'sd128 - raw_x;
                    cal_y <= 12'sd128 - raw_y;
                    off_x <= 12'sd0;
                    off_y <= 12'sd0;
                end else begin
                    off_x <= raw_x + cal_x - 12'sd128;
                    off_y <= raw_y + cal_y - 12'sd128;
                end
            end
        end
    end
endmodule

`default_nettype wire
