// SPDX-License-Identifier: GPL-3.0-or-later
// Analogizer integration layer, as made for the Sega X Board Pocket port (RndMnkIII); used here by the World Rally Pocket core (no light gun).
// Analogizer adapter and openFPGA_Pocket_Analogizer RTL by @RndMnkIII.
// Derived from the layer of his BAZSET OpenFPGA Analogizer branch (common/analogizer/),
// 2026-12-15, renamed and extended with analog sticks; 2026-12-16, GunCon for gun games.
//
// One instance in core_top. It owns everything the Analogizer needs at the APF boundary:
//
//   * Cartridge port (video DAC + SNAC) through openFPGA_Pocket_Analogizer v1.4.
//   * Configuration file analogizer.bin, loaded by APF as a data slot at
//     CONFIG_ADDR<<24, and its bridge read-back (bridge_rd_hit/bridge_rd_data).
//   * A data-slot request router, for hosts that must not see the config slot.
//   * N64 pads on the SNAC port (type 0x15, rtl/analogizer_n64.sv).
//   * SNAC buttons merged into the Pocket controller words (clk_74a), keeping
//     bits [31:16] from the Pocket (type 0 is reported as a docked gamepad).
//   * SNAC analog sticks (PSX analog types 0x12/0x13 and N64) merged into the
//     Pocket joystick words, same byte layout as contN_joy.
//     stick_analog says whether the core is reading sticks: while it is not,
//     the stick moves the D-pad bits; while it is, the D-pad bits are the pad's
//     D-pad alone, so a deflected stick is not also a full-lock digital press.
//   * pocket_blank_screen request for the Pocket LCD.
//   * GunCon on SNAC PSX while gun_game is set (analogizer_guncon.sv): port 1 is player 1,
//     port 2 player 2; aim, buttons and the sync line of the guns. No pad is read while a
//     gun is in use; the Pocket controller words pass through unchanged and the guns'
//     controls come out on gun_*.
//   * Gun games with two N64 or PSX pads: the words of both reach the console; on an N64
//     pad Z becomes A (the trigger) and C-down becomes Select (the coin).
//
//
// Video input: the core's native raster in its own system clock domain
// (clk_vid with a one-cycle pixel enable). No game timing is altered.
//
// Clock-domain crossings (clk_74a <-> clk_vid) only go through analogizer_synch
// stages (including the reset and PLL-lock inputs, with no asynchronous
// clear). core_constraints.sdc keeps clk_74a asynchronous to the game PLL
// and analogizer.sdc also cuts the timing to the first stage.
// analogizer_synch is the APF synch_3 with Auto Shift Register Replacement turned
// off: with synch_3, Quartus 17.1 moved the first stage of several of these
// synchronizers into M10K shift-register RAM (altshift_taps), where the
// register names that analogizer.sdc cuts no longer exist.
//
`default_nettype none

module analogizer_layer #(
    parameter integer MASTER_CLK_FREQ  = 48_000_000,  // clk_vid frequency in Hz
    parameter integer LINE_LENGTH      = 320,         // visible pixels per line (scandoubler)
    parameter [39:0]  NTSC_PHASE_INC   = 40'd0,       // round(315e6/88 * 2^40 / MASTER_CLK_FREQ)
    parameter [39:0]  PAL_PHASE_INC    = 40'd0,       // round(4433618.75 * 2^40 / MASTER_CLK_FREQ)
    parameter [39:0]  NTSC_PHASE_INC_ALT = NTSC_PHASE_INC,  // used while alt_clk
    parameter [39:0]  PAL_PHASE_INC_ALT  = PAL_PHASE_INC,
    parameter [26:0]  COLORBURST_RANGE = {7'd40, 10'd200, 10'd240}, // {start, NTSC end, PAL end} in clk_vid cycles
    parameter [15:0]  CONFIG_SLOT_ID   = 16'd10,      // data.json id of analogizer.bin
    parameter [7:0]   CONFIG_ADDR      = 8'hF7,       // data.json address 0xF7000000
    parameter integer N64_PADS         = 2,           // N64 pads (SNAC type 0x15) the core polls: 1..4 (ports above it are left alone)
    parameter integer GUN_X_ORG        = 82,          // GunCon: 8 MHz periods from the hsync edge to pixel 0
    parameter integer GUN_Y_ORG        = 21           // GunCon: lines from the vsync edge to line 0
)(
    // ---------------------------------------------------------------- APF host
    input  wire        clk_74a,
    input  wire        reset_n,               // core_bridge_cmd reset_n (1 = running)
    input  wire        pll_locked,            // clk_vid PLL lock (asynchronous)

    input  wire        bridge_endian_little,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,
    output wire        bridge_rd_hit,         // bridge_addr in the Analogizer window
    output wire [31:0] bridge_rd_data,

    // Data slot write-request router (core_bridge_cmd <-> game loader)
    input  wire        slot_req,              // dataslot_requestwrite from core_bridge_cmd
    input  wire [15:0] slot_id,               // dataslot_requestwrite_id
    output wire        core_slot_req,         // request forwarded to the game loader
    input  wire        core_slot_ack,         // game loader answer
    input  wire        core_slot_ok,
    output wire        slot_ack,              // answer to core_bridge_cmd
    output wire        slot_ok,

    // Pocket controller words (clk_74a): Pocket in, Pocket/SNAC mix out
    input  wire [31:0] cont1_key_in,
    input  wire [31:0] cont2_key_in,
    output reg  [31:0] cont1_key_out,
    output reg  [31:0] cont2_key_out,
    // Pocket joystick words (clk_74a): {right Y, right X, left Y, left X}, unsigned, centre 0x80
    input  wire [31:0] cont1_joy_in,
    input  wire [31:0] cont2_joy_in,
    output reg  [31:0] cont1_joy_out,
    output reg  [31:0] cont2_joy_out,
    input  wire        stick_analog,          // clk_vid domain, quasi-static: the core reads analog sticks
    input  wire        vib,                   // clk_vid domain: run the motors of a PSX pad on SNAC
    // SNAC players 3 and 4 as Pocket key words (clk_74a; same bit layout as the low 16 bits of a controller
    // word). Only N64 pads (and a PC Engine multitap) fill them; a core with two players leaves them open.
    output wire [15:0] snac_p3_key,
    output wire [15:0] snac_p4_key,

    // ------------------------------------------------------- native video
    input  wire        clk_vid,
    input  wire        ce_pix,                // one clk_vid cycle per native pixel
    input  wire [7:0]  r,
    input  wire [7:0]  g,
    input  wire [7:0]  b,
    input  wire        hs,                    // any polarity (normalised inside)
    input  wire        vs,
    input  wire        hblank,                // active high
    input  wire        vblank,                // active high

    output wire        pocket_blank_screen,   // clk_vid domain, quasi-static: blank the Pocket LCD

    input  wire        alt_clk,               // clk_vid runs at its other frequency (quasi-static)

    // ------------------------------------------- rotated video (clk_vid)
    output wire [3:0]  video_type,            // Analogizer video type in use
    input  wire        rot_sel,               // 1: RGBS, YPbPr and SVGA show the signals below
    input  wire        rot_ce,
    input  wire [23:0] rot_rgb,
    input  wire        rot_hs,
    input  wire        rot_vs,
    input  wire        rot_cs,                // composite sync, low = sync
    input  wire        rot_de,

    // ------------------------------------------------- PS/2 keyboard (clk_vid)
    output wire        kbd_ena,               // the SNAC port is in a PS/2 mode
    output wire        kbd_code_new,          // rises when kbd_code is a new scan code
    output wire [7:0]  kbd_code,

    // ------------------------------- SNAC pad assignment from the core menu (clk_74a)
    input  wire        assign_ovr_en,         // 0: as analogizer.bin says
    input  wire [1:0]  assign_ovr,            // same codes as the assignment table below

    // ---------------------------------------------------- GunCon (clk_vid)
    input  wire        gun_game,              // the loaded game uses guns (quasi-static)
    input  wire        gun_cal_btn,           // calibrate button of the console
    input  wire [4:0]  gun_adj_btn,           // {L, right, left, down, up} of the console
    output wire        gun_active,            // a GunCon is in use
    output wire [7:0]  gun_aim_x,             // 0..255, left to right
    output wire [7:0]  gun_aim_y,             // 0..255, top to bottom
    output wire        gun_fire,
    output wire        gun_bomb,
    output wire        gun_coin,
    output wire        gun_two,               // a second GunCon is in use (player 2)
    output wire [7:0]  gun_aim2_x,
    output wire [7:0]  gun_aim2_y,
    output wire        gun_fire2,
    output wire        gun_bomb2,
    output wire        gun_sync_low,          // 1: pull the gun's sync line low (open drain)

    // ------------------------------------------------------ cartridge port
    inout  wire [7:0]  cart_tran_bank2,
    output wire        cart_tran_bank2_dir,
    inout  wire [7:0]  cart_tran_bank3,
    output wire        cart_tran_bank3_dir,
    inout  wire [7:0]  cart_tran_bank1,
    output wire        cart_tran_bank1_dir,
    inout  wire [7:4]  cart_tran_bank0,
    output wire        cart_tran_bank0_dir,
    inout  wire        cart_tran_pin30,
    output wire        cart_tran_pin30_dir,
    output wire        cart_pin30_pwroff_reset,
    inout  wire        cart_tran_pin31,
    output wire        cart_tran_pin31_dir
);

// ---------------------------------------------------------------------------
// Reset (clk_vid domain, like the core logic that uses it): Analogizer outputs
// stay released while APF holds the core in reset (data slots loading) or
// while the video PLL is unlocked. The configuration registers themselves are
// written by the bridge regardless of reset, so analogizer.bin loaded during
// the APF reset phase is kept.
//
// Both inputs are asynchronous to clk_vid (pll_locked is derived from the
// clk_74a power-on counter and the PLL lock flags), so each goes through a
// analogizer_synch and rst_apf is a plain synchronous register. An asynchronous clear
// here would add a recovery/removal check between clk_74a and the game clock
// that the core constraints do not cut.
// ---------------------------------------------------------------------------
wire reset_n_vid, pll_locked_vid;
analogizer_synch rst_s (.i(reset_n),    .o(reset_n_vid),    .clk(clk_vid), .rise(), .fall());
analogizer_synch lock_s(.i(pll_locked), .o(pll_locked_vid), .clk(clk_vid), .rise(), .fall());

reg rst_apf = 1'b1;
always @(posedge clk_vid) rst_apf <= ~reset_n_vid | ~pll_locked_vid;

// openFPGA_Pocket_Analogizer also has a register that runs on clk_74a (i_busyr). It needs a reset of
// its own clock domain: rst_apf belongs to clk_vid, and feeding it to a clk_74a register is a crossing
// that nothing cuts (the first Quartus 17.0.2 compile in GitHub Actions reported it at about -6.7 ns).
wire pll_locked_74;
analogizer_synch lock74_s(.i(pll_locked), .o(pll_locked_74), .clk(clk_74a), .rise(), .fall());
reg rst_74a = 1'b1;
always @(posedge clk_74a) rst_74a <= ~reset_n | ~pll_locked_74;

// ---------------------------------------------------------------------------
// Data slot router
// ---------------------------------------------------------------------------
wire cfg_slot = (slot_id == CONFIG_SLOT_ID);

assign core_slot_req = slot_req & ~cfg_slot;
assign slot_ack      = cfg_slot ? slot_req : core_slot_ack;
assign slot_ok       = cfg_slot ? slot_req : core_slot_ok;

assign bridge_rd_hit = (bridge_addr[31:24] == CONFIG_ADDR);

// ---------------------------------------------------------------------------
// Analogizer settings and Y/C subcarrier selection (clk_vid)
// ---------------------------------------------------------------------------
wire       analogizer_ena;
wire [4:0] snac_game_cont_type;
wire [3:0] snac_cont_assignment;
wire [3:0] analogizer_video_type;
wire       pocket_blank_screen_vid;

wire       pal_flag = (analogizer_video_type == 4'h4);
reg [39:0] chroma_phase_inc = 40'd0;
always @(posedge clk_vid) chroma_phase_inc <= pal_flag ? (alt_clk ? PAL_PHASE_INC_ALT : PAL_PHASE_INC)
                                                         : (alt_clk ? NTSC_PHASE_INC_ALT : NTSC_PHASE_INC);

assign pocket_blank_screen = pocket_blank_screen_vid & analogizer_ena;
assign video_type = analogizer_video_type;
assign kbd_ena = analogizer_ena && snac_game_cont_type >= 5'hC && snac_game_cont_type <= 5'hF;

// ---------------------------------------------------------------------------
// Analogizer core
// ---------------------------------------------------------------------------
wire [15:0] p1_btn, p2_btn, p3_btn, p4_btn;
wire [31:0] p1_joy, p2_joy;

// GunCon: only for gun games with a PSX SNAC type selected
wire        gun_allow = gun_game & analogizer_ena & (snac_game_cont_type[4:2] == 3'b100);   // 0x10..0x13
wire        gun_poll_tgl, gun_done_tgl, gun_seen, gun_ok;
wire [15:0] gun_btn, gun_x, gun_y;
wire        gun_upd1, gun_upd2, gun_ok2;
wire [15:0] gun_btn2, gun_x2, gun_y2;

analogizer_guncon #(.X_ORG(GUN_X_ORG), .Y_ORG(GUN_Y_ORG)) guncon (
    .clk(clk_vid), .rst(rst_apf), .allow(gun_allow), .id_seen(gun_seen),
    .ena(gun_active), .poll_tgl(gun_poll_tgl),
    .done_tgl(gun_done_tgl), .upd1(gun_upd1), .ok(gun_ok), .buttons(gun_btn), .x(gun_x), .y(gun_y),
    .upd2(gun_upd2), .ok2(gun_ok2), .buttons2(gun_btn2), .x2(gun_x2), .y2(gun_y2),
    .cal_btn(gun_cal_btn), .adj_btn(gun_adj_btn),
    .hs(hs), .vs(vs), .vblank(vblank),
    .aim_x(gun_aim_x), .aim_y(gun_aim_y),
    .fire(gun_fire), .bomb(gun_bomb), .coin(gun_coin),
    .two(gun_two), .aim2_x(gun_aim2_x), .aim2_y(gun_aim2_y), .fire2(gun_fire2), .bomb2(gun_bomb2),
    .sync_low(gun_sync_low)
);

openFPGA_Pocket_Analogizer #(
    .MASTER_CLK_FREQ           ( MASTER_CLK_FREQ ),
    .LINE_LENGTH               ( LINE_LENGTH     ),
    .ADDRESS_ANALOGIZER_CONFIG ( CONFIG_ADDR     ),
    .N64_PADS                  ( N64_PADS        )
) analogizer (
    .clk_74a                   ( clk_74a               ),
    .i_clk                     ( clk_vid               ),
    .i_rst_apf                 ( rst_apf               ),
    .i_rst_74a                 ( rst_74a               ),
    .i_rst_core                ( rst_apf               ),
    // Video
    .video_clk                 ( clk_vid               ),
    .R                         ( r                     ),
    .G                         ( g                     ),
    .B                         ( b                     ),
    .Hblank                    ( hblank                ),
    .Vblank                    ( vblank                ),
    .Hsync                     ( hs                    ),
    .Vsync                     ( vs                    ),
    .i_rot_sel                 ( rot_sel               ),
    .i_rot_ce                  ( rot_ce                ),
    .i_rot_rgb                 ( rot_rgb               ),
    .i_rot_hs                  ( rot_hs                ),
    .i_rot_vs                  ( rot_vs                ),
    .i_rot_cs                  ( rot_cs                ),
    .i_rot_de                  ( rot_de                ),
    // Bridge
    .bridge_endian_little      ( bridge_endian_little  ),
    .bridge_addr               ( bridge_addr           ),
    .bridge_rd                 ( bridge_rd             ),
    .analogizer_bridge_rd_data ( bridge_rd_data        ),
    .bridge_wr                 ( bridge_wr             ),
    .bridge_wr_data            ( bridge_wr_data        ),
    // Settings
    .i_ena                     ( 1'b1                  ),
    .analogizer_ena_out        ( analogizer_ena        ),
    .snac_game_cont_type_out   ( snac_game_cont_type   ),
    .snac_cont_assignment_out  ( snac_cont_assignment  ),
    .analogizer_video_type_out ( analogizer_video_type ),
    .SC_fx_out                 (                       ),
    .pocket_blank_screen_out   ( pocket_blank_screen_vid ),
    .analogizer_osd_out        (                       ),
    // Y/C encoder
    .CHROMA_PHASE_INC          ( chroma_phase_inc      ),
    .COLORBURST_RANGE          ( COLORBURST_RANGE      ),
    .CHROMA_ADD                ( 5'd0                  ),
    .CHROMA_MUL                ( 5'd0                  ),
    .PALFLAG                   ( pal_flag              ),
    // Scandoubler
    .ce_pix                    ( ce_pix                ),
    .scandoubler               ( 1'b1                  ),
    // SNAC
    .p1_btn_state              ( p1_btn                ),
    .p1_joy_state              ( p1_joy                ),
    .p2_btn_state              ( p2_btn                ),
    .p2_joy_state              ( p2_joy                ),
    .p3_btn_state              ( p3_btn                ),
    .p4_btn_state              ( p4_btn                ),
    .i_n64_stick_dirs          ( ~stick_analog         ),
    .i_VIB_SW1                 ( {2{vib}}              ),
    .i_VIB_DAT1                ( {8{vib}}              ),
    .i_VIB_SW2                 ( 2'b00                 ),
    .i_VIB_DAT2                ( 8'h00                 ),
    .busy                      (                       ),
    // Cartridge port
    .cart_tran_bank2           ( cart_tran_bank2         ),
    .cart_tran_bank2_dir       ( cart_tran_bank2_dir     ),
    .cart_tran_bank3           ( cart_tran_bank3         ),
    .cart_tran_bank3_dir       ( cart_tran_bank3_dir     ),
    .cart_tran_bank1           ( cart_tran_bank1         ),
    .cart_tran_bank1_dir       ( cart_tran_bank1_dir     ),
    .cart_tran_bank0           ( cart_tran_bank0         ),
    .cart_tran_bank0_dir       ( cart_tran_bank0_dir     ),
    .cart_tran_pin30           ( cart_tran_pin30         ),
    .cart_tran_pin30_dir       ( cart_tran_pin30_dir     ),
    .cart_pin30_pwroff_reset   ( cart_pin30_pwroff_reset ),
    .cart_tran_pin31           ( cart_tran_pin31         ),
    .cart_tran_pin31_dir       ( cart_tran_pin31_dir     ),
    // Debug / PS/2 hooks (unused by the arcade cores)
    .DBG_TX                    (                       ),
    .o_stb                     (                       ),
    .o_ps2_code_new            ( kbd_code_new          ),
    .o_ps2_code                ( kbd_code              ),
    .o_mouse_valid             (                       ),
    .o_mouse_btn               (                       ),
    .o_mouse_dx                (                       ),
    .o_mouse_dy                (                       ),
    .o_mouse_dz                (                       ),
    .o_mouse_ready             (                       ),
    // GunCon
    .i_gun_ena                 ( gun_active            ),
    .i_gun_poll_tgl            ( gun_poll_tgl          ),
    .o_gun_seen                ( gun_seen              ),
    .o_gun_done_tgl            ( gun_done_tgl          ),
    .o_gun_ok                  ( gun_ok                ),
    .o_gun_btn                 ( gun_btn               ),
    .o_gun_x                   ( gun_x                 ),
    .o_gun_y                   ( gun_y                 ),
    .o_gun_upd1                ( gun_upd1              ),
    .o_gun_upd2                ( gun_upd2              ),
    .o_gun_ok2                 ( gun_ok2               ),
    .o_gun_btn2                ( gun_btn2              ),
    .o_gun_x2                  ( gun_x2                ),
    .o_gun_y2                  ( gun_y2                )
);

// ---------------------------------------------------------------------------
// SNAC -> Pocket controller and joystick words (clk_74a)
// Same assignment table as the other RndMnkIII Analogizer cores:
//   0: SNAC P1 -> P1          1: SNAC P1 -> P2
//   2: SNAC P1/P2 -> P1/P2    3: SNAC P1/P2 -> P2/P1
// Joystick words are only replaced for SNAC types that have sticks.
// ---------------------------------------------------------------------------
wire [15:0] p1_btn_74, p2_btn_74, p3_btn_74, p4_btn_74;
wire [31:0] p1_joy_74, p2_joy_74;
wire [4:0]  cont_type_74;
wire [3:0]  cont_assign_74;
wire        ana_ena_74;
wire        stick_analog_74;
wire        gun_active_74;
wire        gun_game_74;

analogizer_synch #(.WIDTH(16)) p1b_s (.i(p1_btn), .o(p1_btn_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(16)) p2b_s (.i(p2_btn), .o(p2_btn_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(16)) p3b_s (.i(p3_btn), .o(p3_btn_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(16)) p4b_s (.i(p4_btn), .o(p4_btn_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(32)) p1j_s (.i(p1_joy), .o(p1_joy_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(32)) p2j_s (.i(p2_joy), .o(p2_joy_74), .clk(clk_74a), .rise(), .fall());
analogizer_synch #(.WIDTH(13)) cfg_s (.i({gun_game, gun_active, stick_analog, analogizer_ena, snac_cont_assignment, snac_game_cont_type}),
                             .o({gun_game_74, gun_active_74, stick_analog_74, ana_ena_74, cont_assign_74, cont_type_74}), .clk(clk_74a), .rise(), .fall());

wire snac_is_psx_analog = (cont_type_74 == 5'h12) || (cont_type_74 == 5'h13);
wire snac_is_n64        = (cont_type_74 == 5'h15);
wire snac_has_sticks    = snac_is_psx_analog || snac_is_n64;

// Pocket key layout: [0] up [1] down [2] left [3] right [4] A [5] B [6] X [7] Y
//                    [8] L1 [9] R1 [10] L2 [11] R2 [12] L3 [13] R3 [14] select [15] start
// N64 pads arrive with their stick already mixed (or not) by analogizer_n64.
function automatic [15:0] snac_pad(input [15:0] btn, input [31:0] joy, input stick_dirs);
    reg up, down, left, right;
    begin
        up    = btn[0] | (stick_dirs & (joy[15:8] < 8'h40));
        down  = btn[1] | (stick_dirs & (joy[15:8] > 8'hC0));
        left  = btn[2] | (stick_dirs & (joy[7:0]  < 8'h40));
        right = btn[3] | (stick_dirs & (joy[7:0]  > 8'hC0));
        snac_pad = {btn[15:4], right, left, down, up};
    end
endfunction

// The N64 stick only travels about +-80 of the +-127 a core expects: x1.625, saturating.
function automatic [7:0] n64_axis(input [7:0] u);
    reg signed [9:0] s, v;
    begin
        s = $signed({2'b00, u}) - 10'sd128;
        v = s + (s >>> 1) + (s >>> 3);
        if (v > 10'sd127)       n64_axis = 8'hFF;
        else if (v < -10'sd128) n64_axis = 8'h00;
        else                    n64_axis = {~v[7], v[6:0]};
    end
endfunction

function automatic [31:0] snac_stick(input [31:0] joy, input n64);
    // an N64 pad has one stick: the right one stays centred
    snac_stick = n64 ? {16'h8080, n64_axis(joy[15:8]), n64_axis(joy[7:0])} : joy;
endfunction

wire psx_stick_dirs = snac_is_psx_analog & ~stick_analog_74;
// Gun games on an N64 pad, so that everything is within reach of the grip: Z (Select
// elsewhere) is the trigger, A, and C-down (L2 elsewhere) takes its place as Select.
function automatic [15:0] n64_gun(input [15:0] b);
    n64_gun = {b[15], b[10], b[13:11], 1'b0, b[9:5], b[4] | b[14], b[3:0]};
endfunction

wire n64_as_gun = snac_is_n64 & gun_game_74;
wire [15:0] word_p1 = snac_pad(p1_btn_74, p1_joy_74, psx_stick_dirs);
wire [15:0] word_p2 = snac_pad(p2_btn_74, p2_joy_74, psx_stick_dirs);
wire [15:0] snac_p1 = n64_as_gun ? n64_gun(word_p1) : word_p1;
wire [15:0] snac_p2 = n64_as_gun ? n64_gun(word_p2) : word_p2;
wire [31:0] stick_p1 = snac_stick(p1_joy_74, snac_is_n64);
wire [31:0] stick_p2 = snac_stick(p2_joy_74, snac_is_n64);

// Players 3 and 4 are not mixed with Pocket controllers (the Pocket has two): the SNAC words as they are.
assign snac_p3_key = ana_ena_74 ? p3_btn_74 : 16'd0;
assign snac_p4_key = ana_ena_74 ? p4_btn_74 : 16'd0;

// A SNAC pad routed to a player with no Pocket controller attached would
// arrive with controller type [31:28] = 0 ("none"), which some cores ignore.
// Report it as a docked gamepad (type 2) in that case only.
function automatic [31:0] snac_word(input [31:0] pocket, input [15:0] pad);
    snac_word = {(pocket[31:28] == 4'h0) ? 4'h2 : pocket[31:28], pocket[27:16], pad};
endfunction

// which SNAC port feeds each player
reg use_p1, use_p2, from2_p1, from2_p2;
always @* begin
    use_p1 = 1'b0; use_p2 = 1'b0; from2_p1 = 1'b0; from2_p2 = 1'b0;
    // a GunCon or a keyboard without pads (type 0xF) leaves the Pocket words alone
    // keyboard with one NES / SNES pad (types 0xC, 0xD): the pad is player 1, together
    // with the P1 keys of the keyboard (the core ORs both sources)
    if (ana_ena_74 && (cont_type_74 == 5'hC || cont_type_74 == 5'hD)) begin
        use_p1 = 1'b1;
    end else if (ana_ena_74 && cont_type_74 != 5'h0 && cont_type_74 != 5'hF && !gun_active_74) begin
        case (assign_ovr_en ? assign_ovr : cont_assign_74[1:0])
            2'd0:    begin use_p1 = 1'b1; end
            2'd1:    begin use_p2 = 1'b1; end
            2'd2:    begin use_p1 = 1'b1; use_p2 = 1'b1; from2_p2 = 1'b1; end
            default: begin use_p1 = 1'b1; use_p2 = 1'b1; from2_p1 = 1'b1; end
        endcase
    end
end

always @(posedge clk_74a) begin
    cont1_key_out <= use_p1 ? snac_word(cont1_key_in, from2_p1 ? snac_p2 : snac_p1) : cont1_key_in;
    cont2_key_out <= use_p2 ? snac_word(cont2_key_in, from2_p2 ? snac_p2 : snac_p1) : cont2_key_in;
    cont1_joy_out <= (use_p1 && snac_has_sticks) ? (from2_p1 ? stick_p2 : stick_p1) : cont1_joy_in;
    cont2_joy_out <= (use_p2 && snac_has_sticks) ? (from2_p2 ? stick_p2 : stick_p1) : cont2_joy_in;
end

endmodule

`default_nettype wire

// ---------------------------------------------------------------------------
// analogizer_synch - 3-stage synchronizer, same ports and behavior as the APF
// synch_3 (i -> stage_1 -> stage_2 -> o -> stage_3).
// Auto Shift Register Replacement is turned off for this entity so that
// stage_1/stage_2/stage_3 stay ordinary registers. Without it Quartus 17.1
// merged chains of this kind into altshift_taps RAM blocks (first stage inside
// an M10K input register), which hid the first stage from the constraints in
// analogizer.sdc and left clk_74a <-> game-clock paths unconstrained.
// ---------------------------------------------------------------------------
(* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *)
module analogizer_synch #(parameter WIDTH = 1) (
    input  wire [WIDTH-1:0] i,
    output reg  [WIDTH-1:0] o,
    input  wire             clk,
    output wire             rise,
    output wire             fall
);

reg [WIDTH-1:0] stage_1;
reg [WIDTH-1:0] stage_2;
reg [WIDTH-1:0] stage_3;

assign rise = (WIDTH == 1) ? (o & ~stage_3) : 1'b0;
assign fall = (WIDTH == 1) ? (~o & stage_3) : 1'b0;

always @(posedge clk)
    {stage_3, o, stage_2, stage_1} <= {o, stage_2, stage_1, i};

endmodule
