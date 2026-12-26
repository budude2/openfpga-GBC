// Modified 2026-12-15 by Javier (RndMnkIII), Sega X Board port: input i_n64_stick_dirs passed to the N64 module. See Analogizer.md.
// Modified 2026-12-16 by Javier (RndMnkIII), Sega X Board port: GunCon on the PSX pins (guncon_sio.sv), as in Analogizer Toolbox, player 1 on port 1 and player 2 on port 2. See Analogizer.md.
//This module encapsulates all Analogizer adapter SNAC controllers
// Original work by @RndMnkIII. 
// Date: 01/2024 
// Releases: 
// * 1.0 [01/01/2024] Initial RGBS output mode
// * 1.1              Added SOG modes: RGsB, YPbPt
// * 1.2              Added Mike Simon Y/C module, Scandoubler SVGA Mist module.     
// * 1.3 [11/02/2025] Added Bridge interface to directly access to the Analogizer settings, now returns the settings. Added NES SNAC Zapper support.
// * 1.4 [20/08/2026] Added PS/2 Keyboard and Mouse support (hook) + NES/SNES/DB15 SNAC game adapter. Needs custom SNAC adapter. Analogizer global enable/disable is read from configuration file.
// * BAZSET layer [2026-12-11] Added controller type GC_N64 (5'h15): up to four N64 pads on the Joybus, polled one at a time (analogizer_n64.sv).
//   Modified 2026-12-11 by Javier (RndMnkIII). Analogizer support only; core logic unchanged. See Analogizer.md.

// *** Analogizer R.1 adapter ***
//SNAC mappings:
//USB 3 Type A connector   ______________________________________________________________________________________                             
//PIN_NUMBER:             /           1      2       3       4       5       6       7       8       9           \
//PIN_NAME:              |             VBUS   D-      D+      GND     RX-     RX+     GND_D   TX-     TX+         |
//FUNCTION:              |             +5V    OUT1    OUT2    GND     IO3     IN4     IO5     IO6     IN7         |
//                       |  A                   ^       ^              ^       |       ^       ^       |          |
//                       |  N                   |       |              |       |    +--|-------|-------+          |
//                       |  A       +-----------|-------|--------------|-------+    |  |       +----------------+ |                              
//                       |  L       |         +-|-------|--------------|------------+  +--------+               | |            
//                       |  O       |         | |       |              |      +------------+    |               | |
//                       |  G       |         | |       |              |   +->| B        B |----|------+        | |
//                       |  I       |         | |       |              +---|->| CONF. SW.  |<---+      |        | |
//                       |  Z       |         | |   +---|-------<----------|<-| A        A |<----+     |        | |
//                       |  E       |         | |   |   |                  |  +------------+     |     |        | |
//                       |  R       |         | |   |   |             +-->-+------>--------->----+     |        | |         
//                       |         I|        I| |   |   +-------+     |                                |        | |
//                       |  R      N|        N| +---------+     |    B|A     B OUT                     |        | |
//                       |  1      4|   I    7|  IO3| OUT1| OUT2|  IO3|IO5  +-----------------------------------+ |
//                       |          |   O   IN|    A|     |O    |O   O|O    |A IN                      |          |  
//                       |         I|   5+----|-----|-----|U----|U---U|U ---|--------------------------+          |  
//                       |      ___N|___B|IN__|___IN|_____|T____|T___T|T____|_____                                |  
//POCKET                 |     /    V    V    V     V     ^     ^     ^     V     \                               |    
//CARTRIDGE PIN #:        \___|     2    3    4     5 ... 28    29    30    31     |_____________________________/
//                             \____|____|____|_____|_____|_____|_____|_____|_____/
//Pocket Pin Name:                  |    |    |     |     |     |     |     |
//cart_tran_bank0[7] ---------------+    |    |     |     |     |     |     | cart_tran_bank0_dir=1'b0; //input
//cart_tran_bank0[6] --------------------+    |     |     |     |     |     |
//cart_tran_bank0[5] -------------------------+     |     |     |     |     |
//cart_tran_bank0[4] -------------------------------+     |     |     |     |
//cart_tran_bank1[6] -------------------------------------+     |     |     | cart_tran_bank1_dir=1'b1 //output
//cart_tran_bank1[7] -------------------------------------------+     |     |
//cart_tran_pin30    -------------------------------------------------+     | cart_tran_pin30_dir=1'b1, cart_pin30_pwroff_reset=1'b1 (GPIO USE)
//cart_tran_pin31    -------------------------------------------------------+ cart_tran_pin31_dir=1'b0 / 1'b1 
//-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+-------------------------------
//                                                      C O N F I G U R A T I O N   A                                                                                                            | CONFIGURATION  B 
//-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------+-------------------+-----------
//     DEV TYPE          0X0                 0X1                  0X2                 0X3                 0X4                   0X5               0X6                   0XC,0XD,0XE,0XF          | 0X11,0X13         | 0X14
//     PIN_NAME         SNAC DISABLED        DB15		          NES                 SNES                PCENGINE(2BTN)        PCENGINE(6BTN)    PCENGINE(MULTITAP)    PS/2 K&M + NES/SNES/DB15 | PSX               | JVS IO
//USB3       SNAC                                                                                                                                                                                |                   |  
//-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------+-----
//VBUS 		 	                             +5V                  +5V                 +5V                 +5V                   +5V               +5V                   +5V                      | +5V               | +5V  
//D-		 OUT1      	                     CLK(O)               CLK_1(O)            CLK_1(O)            CLR(O)(*)             CLR(O)(*)         CLR(O)(*)             CLK(O)                   | AT1(O)            | 
//D+		 OUT2      	                     LAT(O)               LAT(O)              LAT(O)              SEL(O)(*)             SEL(O)(*)         SEL(O)(*)             LAT(O)                   | AT2(O)            | 
//GND 		 	                             GND                  GND                 GND                 GND                   GND               GND                   GND                      | GND               | GND
//RX-		  IO3                            DAT(I)               D0_1(I)             D0_1(I)             D2 (I)(*)             D2 (I)(*)         D2 (I)(*)             DAT(I)                   | CLK(O)          + | 
//RX+		  IN4                                                 D4_2(I)             IO_2(I)             D0 (I)(*)             D0 (I)(*)         D0 (I)(*)             KDAT                     | DAT(I)            | 
//GND_DRAIN	  IO5                                                 CLK_2(O)            CLK_2(O)                                                                          KCLK                     | ACK(I)          + | 
//TX-		  IO6                            DAT(I)(1)            D3_2(I)             D3_2(I)             D1 (I)(*)             D1 (I)(*)         D1 (I)(*)             MCLK                     | CMD(O)          + |    
//TX+		  IN7                            D0_2(I)              D0_2(I)             D3 (I)(*)           D3 (I)(*)             D3 (I)(*)         D3 (I)(*)             MDAT                     | IRQ10(I)          | 
//
//(1) Alternate output of DAT (for male-to-male extension cables which cross Tx,Rx lines)

//(*) Needs a specific cable harness for use MiSTer SNAC adapter with the Pocket:
//  SNAC      PCENGINE     POCKET
// ADAPTER    FUNCTION     SNAC
//   D-    -> D0       ->  RX+    IN4
//   D+    -> D1       ->  TX-    IO6 (IN)
//   RX-   -> D2       ->  RX-    IO3 (IN)
//   RX+   -> CLR      ->  D-     OUT1
//   GND_D -> D3       ->  TX+    IN7 
//   TX-   -> SEL      ->  D+     OUT2
`default_nettype none
`timescale 1ns / 1ps

module openFPGA_Pocket_Analogizer_SNAC #(parameter MASTER_CLK_FREQ=50_000_000, parameter N64_PADS=2)
(
    input wire i_clk, //Core Master Freq.
    input wire i_rst, //Core general reset
    input wire conf_AB, //0 conf. A(default), 1 conf. B (see graph above)
    input wire i_n64_stick_dirs, //N64: the stick also drives the D-pad bits
    input wire [4:0] game_cont_type, //0-15 Conf. A, 16-31 Conf. B
    //input wire [2:0] game_cont_sample_rate, //0 compatibility mode (slowest), 1 normal mode, 2 fast mode, 3 superfast mode
        //PSX rumble interface joy1, joy2
    input [1:0] i_VIB_SW1,  //  Vibration SW  VIB_SW[0] Small Moter OFF 0:ON  1:
                                //VIB_SW[1] Bic Moter   OFF 0:ON  1(Dualshook Only)
	input [7:0] i_VIB_DAT1,  //  Vibration(Bic Moter)Data   8'H00-8'HFF (Dualshook Only)
    input [1:0] i_VIB_SW2,
	input [7:0] i_VIB_DAT2,  
    output reg [15:0] p1_btn_state,
    output reg [31:0] p1_joy_state,
    output reg [15:0] p2_btn_state,
    output reg [31:0] p2_joy_state,
    output reg [15:0] p3_btn_state,
    output reg [15:0] p4_btn_state,
    output reg busy,    
    //SNAC Pocket cartridge port interface (see graph above)   
    output reg [7:4] CART_BK0_OUT,
    input  wire [7:4] CART_BK0_IN,
    output reg CART_BK0_DIR, 
    output reg [7:6] CART_BK1_OUT_P76,
    output reg CART_PIN30_OUT,
    input  wire CART_PIN30_IN,
    output reg CART_PIN30_DIR, 
    output reg CART_PIN31_OUT,
    input  wire CART_PIN31_IN,
    output reg CART_PIN31_DIR,
    //debug
    output wire [3:0] DBG_TX,
    output wire o_stb,

    //PS/2 Keyboard interface decoded
    output wire  o_ps2_code_new,
    output wire [7:0] o_ps2_code,

    //PS/2 Mouse interface decoded
    output wire              o_mouse_valid,
    output wire [2:0]        o_mouse_btn,
    output wire signed [8:0] o_mouse_dx,
    output wire signed [8:0] o_mouse_dy,
    output wire signed [4:0] o_mouse_dz,
    output wire              o_mouse_ready,

    //GunCon: while i_gun_ena is set it takes the PSX pins (see guncon_sio.sv)
    input  wire              i_gun_ena,
    input  wire              i_gun_poll_tgl,     // each change asks for one poll
    output wire              o_gun_seen,         // the pad reader saw a GunCon
    output wire              o_gun_done_tgl,
    output wire              o_gun_ok,
    output wire [15:0]       o_gun_btn,
    output wire [15:0]       o_gun_x,
    output wire [15:0]       o_gun_y,
    output wire              o_gun_upd1,         // this poll read port 1 (player 1's gun)
    output wire              o_gun_upd2,         // this poll read port 2
    output wire              o_gun_ok2,          // a second GunCon answered on port 2
    output wire [15:0]       o_gun_btn2,         // active low
    output wire [15:0]       o_gun_x2,
    output wire [15:0]       o_gun_y2
); 
    //
    logic SNAC_OUT1 ; //cart_tran_bank1[6]                                           D-
    logic SNAC_OUT2 ; //cart_tran_bank1[7]                                           D+
    logic SNAC_IO3_A ;//Conf.A: cart_tran_bank0[4] (in),  Conf.B: pin30(out)         RX- 
    logic SNAC_IO3_B ;//Conf.B: cart_tran_bank0[4] (in),  Conf.B: pin30(out)         RX-
    logic SNAC_IN4 ;  //cart_tran_bank0[7]                                           RX+
    logic SNAC_IO5_A ;//Conf.A: pin30(out),               Conf.B: cart_tran_bank1[6] GND_D
	logic SNAC_IO5_B ;//Conf.A: pin30(out),               Conf.B: cart_tran_bank1[6] GND_D
    logic SNAC_IO6_A ;//Conf.A: pin31(in),                Conf.B: pin31(out)         TX-
    logic SNAC_IO6_B ;//Conf.A: pin31(in),                Conf.B: pin31(out)         TX-
    logic SNAC_IN7 ;   //cart_tran_bank0[5]                                          TX+

    wire mouse_clk_oe;
    wire mouse_dat_oe;
    wire mouse_busy;    //=~init_done|runtime  (frozen keyboard and SERLAT game controller interface).

    
    //calculate step sizes for fract clock enables
    // localparam pce_compat_polling_freq    =  20_000; //  20_000 / 5 =   4K samples/sec PCE
    localparam pce_normal_polling_freq    =  40_000; //  40_000 / 5 =   8K samples/sec PCE
    localparam pce_fast_polling_freq      =  80_000; //  80_000 / 5 =  16K samples/sec PCE
    // localparam pce_very_fast_polling_freq = 100_000; // 100_000 / 5 =  20K samples/sec PCE

    // localparam Compat_60Hz_polling_freq        =   1_080; //  
    // localparam Compat_120Hz_polling_freq        =  2_160; //  
    localparam snes_compat_polling_freq        =   50_000; //                                           
    // localparam serlatch_compat_polling_freq    =   100_000; //  100_000 / 25 =  4K samples/sec DB15    100_000 / 18 =  5.55K samples/sec NES/SNES
    localparam serlatch_normal_polling_freq    =   200_000; //  200_000 / 25 =  8K samples/sec DB15    200_000 / 18 = 11.11K samples/sec NES/SNES
    localparam serlatch_fast_polling_freq      =   400_000; //  400_000 / 25 = 16K samples/sec DB15    400_000 / 18 = 22.22K samples/sec NES/SNES
    // localparam serlatch_very_fast_polling_freq = 1_000_000; //1_000_000 / 25 = 32K samples/sec DB15  1_000_000 / 18 = 55.55K samples/sec NES/SNES

    localparam psx_normal_polling_freq = 125_000;
    localparam psx_fast_polling_freq = 250_000;
        localparam psx_ultra_fast_polling_freq = 500_000;
    localparam psx_multitap_polling_freq = 1_000_000;

    // localparam uart_dbg_freq = 500_000 * 16; //115_200 * 16;
    localparam uart_dbg_freq = 1_000_000; //115_200 * 16;
    localparam [64:0] uart_dbg_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * uart_dbg_freq * 2) / 1000;
    localparam [32:0] uart_dbg_pstep    = uart_dbg_pstep_[32:0];


    //the FSM is clocked 2x the polling freq.
    localparam [32:0] MAX_INT = 33'h0ffffffff;
    // localparam [64:0] pce_compat_pstep_ = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * pce_compat_polling_freq * 2) / 1000;
    // localparam [32:0] pce_compat_pstep  = pce_compat_pstep_[32:0];
    localparam [64:0] pce_normal_pstep_ = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * pce_normal_polling_freq * 2) / 1000;
    localparam [32:0] pce_normal_pstep  = pce_normal_pstep_[32:0];
    localparam [64:0] pce_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * pce_fast_polling_freq * 2) / 1000;
    localparam [32:0] pce_fast_pstep    = pce_fast_pstep_[32:0];

    localparam [64:0] psx_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * psx_fast_polling_freq * 2) / 1000;
    localparam [32:0] psx_fast_pstep    = psx_fast_pstep_[32:0];
    localparam [64:0] psx_normal_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * psx_normal_polling_freq * 2) / 1000;
    localparam [32:0] psx_normal_pstep    = psx_normal_pstep_[32:0];
        localparam [64:0] psx_ultra_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * psx_ultra_fast_polling_freq * 2) / 1000;
    localparam [32:0] psx_ultra_fast_pstep    = psx_ultra_fast_pstep_[32:0];
    localparam [64:0] psx_multitap_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * psx_multitap_polling_freq * 2) / 1000;
    localparam [32:0] psx_multitap_pstep    = psx_multitap_pstep_[32:0];
    // localparam [64:0] pce_very_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) *pce_very_fast_polling_freq * 2) / 1000;
    // localparam [32:0] pce_very_fast_pstep    = pce_very_fast_pstep_[32:0];

    // localparam [64:0] serlatch_compat_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * serlatch_compat_polling_freq * 2) / 1000;
    // localparam [32:0] serlatch_compat_pstep    = serlatch_compat_pstep_[32:0];
    localparam [64:0] serlatch_normal_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * serlatch_normal_polling_freq * 2) / 1000;
    localparam [32:0] serlatch_normal_pstep    = serlatch_normal_pstep_[32:0];
    localparam [64:0] serlatch_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * serlatch_fast_polling_freq * 2) / 1000;
    localparam [32:0] serlatch_fast_pstep    = serlatch_fast_pstep_[32:0];
    // localparam [64:0] serlatch_very_fast_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * serlatch_very_fast_polling_freq * 2) / 1000;
    // localparam [32:0] serlatch_very_fast_pstep    = serlatch_very_fast_pstep_[32:0];
    
    localparam [64:0] snes_compat_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * snes_compat_polling_freq  * 2) / 1000;
    localparam [32:0] snes_compat_pstep    = snes_compat_pstep_[32:0];

    // localparam [64:0] Compat_60Hz_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * Compat_60Hz_polling_freq  * 2) / 1000;
    // localparam [32:0] Compat_60Hz_pstep    = Compat_60Hz_pstep_[32:0];
    // localparam [64:0] Compat_120Hz_pstep_   = ((MAX_INT / (MASTER_CLK_FREQ / 1000)) * Compat_120Hz_polling_freq  * 2) / 1000;
    // localparam [32:0] Compat_120Hz_pstep    = Compat_120Hz_pstep_[32:0];
    
    //Supported game controller types
    localparam GC_DISABLED        = 5'h0;
    localparam GC_DB15            = 5'h1;
    localparam GC_NES             = 5'h2;
    localparam GC_SNES            = 5'h3;
    localparam GC_PCE_2BTN        = 5'h4;
    localparam GC_PCE_6BTN        = 5'h5;
    localparam GC_PCE_MULTITAP    = 5'h6;
    localparam GC_DB15_FAST       = 5'h9;
    localparam GC_SNES_SWAP       = 5'hB;
    localparam GC_PS2_NES         = 5'hC; //12 PS/2 K&M + NES 1P
    localparam GC_PS2_SNES        = 5'hD; //13 PS/2 K&M + SNES 1P
    localparam GC_PS2_DB15        = 5'hE; //14 PS/2 K&M + DB15 2P
    localparam GC_PS2_NONE        = 5'hF; //15 PS/2 K&M + sin mando SNAC
    localparam GC_PSX             = 5'h10; //16 PSX 125KHz
    localparam GC_PSX_FAST        = 5'h11; //17 PSX 250KHz
    localparam GC_PSX_ANALOG      = 5'h12; //16 PSX 125KHz
    localparam GC_PSX_ANALOG_FAST = 5'h13; //17 PSX 250KHz
    localparam GC_N64             = 5'h15; //21 N64 pads (Joybus; 5'h14 is JVS in the Analogizer Configurator), up to 4: pin30, pin31, bank0[4], bank0[7]. N64 SNAC board on adapter configuration A.

    //N64 pads (Joybus), one at a time. It owns pin30, pin31 and bank0 while this type is chosen.
    wire        n64_sel = (game_cont_type == GC_N64);
    wire        n64_p30_dir, n64_p31_dir, n64_bk0_dir;
    wire  [7:4] n64_bk0_out;
    wire  [3:0] n64_present;
    wire [63:0] n64_key, n64_joy;
    analogizer_n64 #(.CLK_HZ(MASTER_CLK_FREQ), .N_PADS(N64_PADS)) n64
    (
        .i_clk(i_clk),
        .i_ena(n64_sel),
        .i_stick_dirs(i_n64_stick_dirs),
        .i_si({CART_BK0_IN[7], CART_BK0_IN[4], CART_PIN31_IN, CART_PIN30_IN}),
        .o_pin30_dir(n64_p30_dir),
        .o_pin31_dir(n64_p31_dir),
        .o_bk0_dir(n64_bk0_dir),
        .o_bk0_out(n64_bk0_out),
        .o_present(n64_present),
        .o_key(n64_key),
        .o_joy(n64_joy)
    );

    //Configuration:
    localparam CONF_A = 1'b0;
    localparam CONF_B = 1'b1;

    reg conf_AB_r;
    reg [4:0] game_cont_type_r;
    // reg [2:0] game_cont_sample_rate_r;
    reg [32:0] strobe_step_size;
    reg reset_on_change;

    always @(posedge i_clk) begin
        //register SNAC settings
        conf_AB_r <= conf_AB;
        game_cont_type_r <= game_cont_type;
        //game_cont_sample_rate_r <= game_cont_sample_rate;

        //detect change of SNAC settings and reset clock divider and set new settings
        reset_on_change <= 1'b0;
        //if(i_rst || (game_cont_type_r != game_cont_type) || (game_cont_sample_rate_r != game_cont_sample_rate)) begin
        if(i_rst || (game_cont_type_r != game_cont_type)) begin
            reset_on_change <= 1'b1;
        end
    end

    reg serlat_ena;
    reg pce_ena;
    reg psx_ena;

    //check specific case for PS/2 SNAC options
    wire ps2_group = (game_cont_type == GC_PS2_NES)  || (game_cont_type == GC_PS2_SNES) ||
                     (game_cont_type == GC_PS2_DB15) || (game_cont_type == GC_PS2_NONE);
    always @(posedge i_clk) begin
        case (game_cont_type)
            GC_PSX, GC_PSX_ANALOG: begin
                psx_ena    <= 1'b1;
                strobe_step_size <= psx_normal_pstep;   
            end
            GC_PSX_FAST, GC_PSX_ANALOG_FAST: begin
                psx_ena    <= 1'b1;
                strobe_step_size <= psx_fast_pstep;   
            end
            GC_DB15: begin 
                serlat_ena <= 1'b1;
                strobe_step_size <= serlatch_normal_pstep;    
                // case (game_cont_sample_rate)
                //     0: begin strobe_step_size <= serlatch_compat_pstep;    end
                //     1: begin strobe_step_size <= serlatch_normal_pstep;    end
                //     2: begin strobe_step_size <= serlatch_fast_pstep;      end
                //     // 3: begin strobe_step_size <= serlatch_very_fast_pstep; end 
                //     // 4: begin strobe_step_size <= snes_compat_pstep;        end 
                //     // 5: begin strobe_step_size <= Compat_60Hz_pstep;        end
                //     // 6: begin strobe_step_size <= Compat_120Hz_pstep;       end
                //     default: begin strobe_step_size <= serlatch_compat_pstep ;  end
                // endcase
            end
            GC_DB15_FAST: begin 
                serlat_ena <= 1'b1;
                strobe_step_size <= serlatch_fast_pstep;    
            end
            GC_NES, GC_SNES, GC_SNES_SWAP: begin 
                serlat_ena <= 1'b1;
                strobe_step_size <= snes_compat_pstep;
                // case (game_cont_sample_rate)
                //     0: begin strobe_step_size <= serlatch_compat_pstep ;   end
                //     1: begin strobe_step_size <= serlatch_normal_pstep;    end
                //     2: begin strobe_step_size <= serlatch_fast_pstep;      end
                //     // 3: begin strobe_step_size <= serlatch_very_fast_pstep; end 
                //     // 4: begin strobe_step_size <= snes_compat_pstep;        end 
                //     // 5: begin strobe_step_size <= Compat_60Hz_pstep;        end
                //     // 6: begin strobe_step_size <= Compat_120Hz_pstep;       end
                //     default: begin strobe_step_size <= serlatch_compat_pstep ;  end
                // endcase
            end
            GC_PCE_2BTN, GC_PCE_6BTN: begin
                pce_ena    <= 1'b1;
                strobe_step_size <= pce_normal_pstep;
                // case (game_cont_sample_rate)
                //     0: begin strobe_step_size <= pce_compat_pstep;    end
                //     1: begin strobe_step_size <= pce_normal_pstep;    end
                //     2: begin strobe_step_size <= pce_fast_pstep;      end
                //     3: begin strobe_step_size <= pce_very_fast_pstep; end 
                //     default: begin strobe_step_size <= pce_compat_pstep;    end
                // endcase 
            end
            GC_PCE_MULTITAP: begin
                pce_ena    <= 1'b1;
                strobe_step_size <= pce_fast_pstep;
            end

            GC_PS2_NES, GC_PS2_SNES: begin //0xC, 0xD : 1 jugador NES/SNES
                serlat_ena <= 1'b1;
                strobe_step_size <= snes_compat_pstep;
            end
            GC_PS2_DB15: begin             //0xE : 2 jugadores DB15
                serlat_ena <= 1'b1;
                strobe_step_size <= serlatch_normal_pstep;
            end
            GC_PS2_NONE: begin             //0xF : solo teclado+raton, sin mando SNAC
                serlat_ena <= 1'b0;
                pce_ena    <= 1'b0;
                psx_ena    <= 1'b0;
                strobe_step_size <= 33'h0;
            end

           default: begin//disabled
                serlat_ena <= 1'b0;
                pce_ena    <= 1'b0;
                psx_ena    <= 1'b0;
                strobe_step_size <= 33'h0;
            end
        endcase
    end

    always @(posedge i_clk) begin
        case (conf_AB)         
            CONF_A: begin
                //bank0: input by default, with PS/2 mouse commute it for MDAT (bank0[5])
                CART_BK0_DIR                   <= ps2_group ? mouse_dat_oe : 1'b0;
                CART_BK0_OUT                   <= 4'b0000;   // simulated open-drain
                {SNAC_IN4,SNAC_IN7,SNAC_IO3_A} <= {CART_BK0_IN[7],CART_BK0_IN[5],CART_BK0_IN[4]};
                CART_BK1_OUT_P76               <= {SNAC_OUT2,SNAC_OUT1};
                CART_PIN30_DIR                 <= ps2_group ? 1'b0 : 1'b1;   // KCLK for PS/2 keyboard
                CART_PIN30_OUT                 <= SNAC_IO5_A;
                //pin31(MCLK): PS/2 mouse commute it to output while is inhibited.
                CART_PIN31_DIR                 <= ps2_group ? mouse_clk_oe : 1'b0;
                CART_PIN31_OUT                 <= 1'b0;      // simulated open-drain
                SNAC_IO6_A                     <= CART_PIN31_IN;
            end
            CONF_B: begin 
                CART_BK0_DIR                    <= 1'b0;                                           //INPUT
                {SNAC_IN4,SNAC_IO5_B,SNAC_IN7} <= {CART_BK0_IN[7],CART_BK0_IN[6],CART_BK0_IN[5]}; //OUTPUT
                CART_BK1_OUT_P76                <= {SNAC_OUT2,SNAC_OUT1};                          //OUTPUT 
                CART_PIN30_DIR                 <= 1'b1;                                           //OUTPUT           
                CART_PIN30_OUT                 <= SNAC_IO3_B; 
                CART_PIN31_DIR                 <= 1'b1;                                           //OUTPUT
                CART_PIN31_OUT                 <= SNAC_IO6_B;
            end
        endcase
        //N64 pads: the Joybus owns pin30, pin31 and bank0 (a line is pulled low or let go; nobody drives a 1)
        if (n64_sel) begin
            CART_BK0_DIR   <= n64_bk0_dir;
            CART_BK0_OUT   <= n64_bk0_out;
            CART_PIN30_DIR <= n64_p30_dir;
            CART_PIN30_OUT <= 1'b0;
            CART_PIN31_DIR <= n64_p31_dir;
            CART_PIN31_OUT <= 1'b0;
        end
    end
                                               
    wire stb_clk ;
    clock_divider_fract ckdiv( 
    .i_clk (i_clk),
    .i_rst(reset_on_change), //reset on polling freq change
    .i_step(strobe_step_size[31:0]),
    .o_stb (stb_clk)
    );

	//  wire dbg_clk_w;
	//  reg dbg_clk /* synthesis noprune */;
    // clock_divider_fract dbgckdiv(
    // .i_clk (i_clk),
    // .i_rst(reset_on_change), //reset on polling freq change
    // .i_step(uart_dbg_pstep[31:0]),
    // .o_stb (dbg_clk_w)
    // );
	 
	//  always @(posedge i_clk) dbg_clk <= dbg_clk_w;

    assign o_stb = stb_clk;

    //PSX game controller for 1/2 players
    wire [15:0] psx_key1, psx_key2;
    wire [31:0] psx_joy1, psx_joy2;
    wire PSX_SNAC_OUT1 ;
    wire PSX_SNAC_OUT2 ;
    wire pad_sck, pad_cmd, pad_att1, pad_att2;          // PSX pad reader
    wire gun_sck, gun_cmd, gun_att1, gun_att2;          // GunCon
    analogizer_psx #(.MASTER_CLK_FREQ(MASTER_CLK_FREQ)) psx (
        .i_clk(i_clk),
        .i_rst(reset_on_change),
        .i_ena(psx_ena & ~i_gun_ena),
        .o_gun_seen(o_gun_seen),
        .i_stb(stb_clk),
        .key1(psx_key1),
        .joy1(psx_joy1),
        .key2(psx_key2),
        .joy2(psx_joy2),
        //PSX RUMBLE INTERFACE
        .i_VIB_SW1(i_VIB_SW1), .i_VIB_DAT1(i_VIB_DAT1), .i_VIB_SW2(i_VIB_SW2), .i_VIB_DAT2(i_VIB_DAT2), 
        //PSX EXTERNAL INTERFACE
        .PSX_CLK(pad_sck),
        .PSX_DAT(SNAC_IN4),
        .PSX_CMD(pad_cmd),
        .PSX_ATT1(pad_att1),
        .PSX_ATT2(pad_att2),
        .PSX_ACK(SNAC_IO5_B),
        .DBG_TX(DBG_TX)
    );
    //assign PSX_SNAC_OUT2 = 1'b1;

    //GunCons on ports 1 and 2: same pins as the PSX pad (conf. B), one poll per frame
    guncon_sio #(.CLK_HZ(MASTER_CLK_FREQ)) gun (
        .clk(i_clk), .ena(i_gun_ena & psx_ena), .poll_tgl(i_gun_poll_tgl),
        .sck(gun_sck), .cmd(gun_cmd), .att1_n(gun_att1), .att2_n(gun_att2),
        .dat(SNAC_IN4), .ack_n(SNAC_IO5_B),
        .done_tgl(o_gun_done_tgl), .ok(o_gun_ok), .id(),
        .buttons(o_gun_btn), .x(o_gun_x), .y(o_gun_y),
        .upd1(o_gun_upd1), .upd2(o_gun_upd2), .ok2(o_gun_ok2), .buttons2(o_gun_btn2), .x2(o_gun_x2), .y2(o_gun_y2)
    );

    assign SNAC_IO3_B    = i_gun_ena ? gun_sck  : pad_sck;
    assign SNAC_IO6_B    = i_gun_ena ? gun_cmd  : pad_cmd;
    assign PSX_SNAC_OUT1 = i_gun_ena ? gun_att1 : pad_att1;
    assign PSX_SNAC_OUT2 = i_gun_ena ? gun_att2 : pad_att2;

    //DB15/NES/SNES game controller
    wire [15:0] sl_p1 ;
    wire [15:0] sl_p2 ;
    wire SERLAT_SNAC_OUT1 ;
    wire SERLAT_SNAC_OUT2 ;
    reg [1:0] i_D3_r;
    reg [1:0] i_D4_r;
    //wire SERLAT_SNAC_IO5_A /* synthesis keep */;
    
    //shift in D3 and D4 from SNAC_IN4 and SNAC_IO6_A for NES Zapper controller
    always @(posedge i_clk) begin
        i_D3_r <= {i_D3_r[0],SNAC_IO6_A};
        i_D4_r <= {i_D4_r[0],SNAC_IN4};
    end

    // Choose a serial latch type based on the game controller type. For PS/2 NES/SNES/DB15, use a specific type; otherwise, use the lower 4 bits of the game controller type.
        wire [3:0] serlat_type =
        (game_cont_type == GC_PS2_NES)  ? 4'h2 :   //NES
        (game_cont_type == GC_PS2_SNES) ? 4'h3 :   //SNES
        (game_cont_type == GC_PS2_DB15) ? 4'h1 :   //DB15
                                          game_cont_type[3:0]; //default if not PS/2 NES/SNES/DB15, use the lower 4 bits of the game controller type
    serlatch_game_controller #(.MASTER_CLK_FREQ(MASTER_CLK_FREQ)) slgc
    (
        .i_clk(i_clk),
        .i_rst(reset_on_change | mouse_busy),
        .game_controller_type(serlat_type),
        .i_stb(stb_clk),
        .p1_btn_state(sl_p1),
        .p2_btn_state(sl_p2),
        .busy(),
        //SNAC Game controller interface
        .o_clk(SERLAT_SNAC_OUT1), //shared for 2 controllers
        .o_clk2(SNAC_IO5_A),
        .o_lat(SERLAT_SNAC_OUT2), //shared for 2 controllers
        .i_dat1(((serlat_type == 4'h1 || serlat_type == 4'h9) && !ps2_group) ? SNAC_IO3_A & SNAC_IO6_A : SNAC_IO3_A ), //data from controller 1
        .i_dat2(ps2_group ? 1'b1 : SNAC_IN7)  //data from controller 2
    );

    //PCENGINE game controller
    wire [15:0] pce_p1 ;
    wire PCE_SNAC_OUT1 ;
    wire PCE_SNAC_OUT2 ;

    pcengine_game_controller #(.MASTER_CLK_FREQ(MASTER_CLK_FREQ), .PULSE_CLR_LINE(1'b1)) pcegc1
    (
        .i_clk(i_clk),
        .i_rst(reset_on_change),
        .game_controller_type(game_cont_type[3:0]), //0X4 2btn, 0X5 6btn
        .i_stb(stb_clk),
        .player_btn_state(pce_p1),
        .busy(),
        //SNAC Game controller interface
        .o_clr(PCE_SNAC_OUT1), //shared for 2 controllers
        .o_sel(PCE_SNAC_OUT2), //shared for 2 controllers
        .i_dat({SNAC_IN7,SNAC_IO3_A,SNAC_IO6_A,SNAC_IN4}) //data from controller
    );

wire [15:0] pce_multitap_p1, pce_multitap_p2, pce_multitap_p3, pce_multitap_p4;
wire PCE_MULTITAP_SNAC_OUT1, PCE_MULTITAP_SNAC_OUT2;

pcengine_game_controller_multitap #(.MASTER_CLK_FREQ(MASTER_CLK_FREQ)) pcegmutitap
(
        .i_clk(i_clk),
        .i_rst(reset_on_change),
        .game_controller_type(game_cont_type[3:0]), //0x6 multitap
        .i_stb(stb_clk),
        .player1_btn_state(pce_multitap_p1),
        .player2_btn_state(pce_multitap_p2),
        .player3_btn_state(pce_multitap_p3),
        .player4_btn_state(pce_multitap_p4),
        .player5_btn_state(),
        .busy(),
    //SNAC Game controller interface
    .o_clr(PCE_MULTITAP_SNAC_OUT1), //shared for 2 controllers
    .o_sel(PCE_MULTITAP_SNAC_OUT2), //shared for 2 controllers
    .i_dat({SNAC_IN7,SNAC_IO3_A,SNAC_IO6_A,SNAC_IN4}) //data from controller
);

    always @(*) begin
        p1_joy_state = 32'h80808080; //analog stick neutral position value
        p2_joy_state = 32'h80808080; //analog stick neutral position value

        case(game_cont_type)
        // GC_DISABLED: begin
        //     SNAC_OUT1 = 1'b0;
        //     SNAC_OUT2 = 1'b0;
        //     p1_btn_state = 16'h0; 
        //     p2_btn_state = 16'h0;
        //     p3_btn_state = 16'h0; 
        //     p4_btn_state = 16'h0;
        // end
        GC_DB15, GC_DB15_FAST, GC_SNES, GC_SNES_SWAP: begin
            SNAC_OUT1 = SERLAT_SNAC_OUT1;
            SNAC_OUT2 = SERLAT_SNAC_OUT2;            
            p1_btn_state = sl_p1;
            p2_btn_state = sl_p2;
            p3_btn_state = 16'h0; 
            p4_btn_state = 16'h0;

        end
        //added special case for NES Zapper
        GC_NES: begin
            SNAC_OUT1 = SERLAT_SNAC_OUT1;
            SNAC_OUT2 = SERLAT_SNAC_OUT2;            
            p1_btn_state = sl_p1; //{sl_p1[15:8], ~i_D4_r[1], ~i_D3_r[1], sl_p1[5:0]};  //insert D4 and D3 at 7 and 6 bit positions (X,Y buttons)                            
            p2_btn_state = {sl_p2[15:8], ~i_D4_r[1], ~i_D3_r[1], sl_p2[5:0]};
            p3_btn_state = 16'h0; 
            p4_btn_state = 16'h0;

        end
        GC_PCE_2BTN, GC_PCE_6BTN: begin
            SNAC_OUT1 = PCE_SNAC_OUT1;
            SNAC_OUT2 = PCE_SNAC_OUT2;
            p1_btn_state = pce_p1; 
            p2_btn_state = 16'h0;
            p3_btn_state = 16'h0; 
            p4_btn_state = 16'h0;
        end
        GC_PCE_MULTITAP: begin
            SNAC_OUT1 = PCE_MULTITAP_SNAC_OUT1;
            SNAC_OUT2 = PCE_MULTITAP_SNAC_OUT2;
            p1_btn_state = pce_multitap_p1; 
            p2_btn_state = pce_multitap_p2;
            p3_btn_state = pce_multitap_p3; 
            p4_btn_state = pce_multitap_p4;
        end
        GC_N64: begin
            SNAC_OUT1 = 1'b0;
            SNAC_OUT2 = 1'b0;
            p1_btn_state = n64_key[15:0];
            p1_joy_state = {16'h8080, n64_joy[15:0]};
            p2_btn_state = n64_key[31:16];
            p2_joy_state = {16'h8080, n64_joy[31:16]};
            p3_btn_state = n64_key[47:32];
            p4_btn_state = n64_key[63:48];
        end
        GC_PSX, GC_PSX_ANALOG, GC_PSX_FAST, GC_PSX_ANALOG_FAST: begin
            SNAC_OUT1 = PSX_SNAC_OUT1;
            SNAC_OUT2 = PSX_SNAC_OUT2;
            // with a GunCon in use no pad is read: the gun controls go out apart
            p1_btn_state = i_gun_ena ? 16'h0 : psx_key1;
            p1_joy_state = i_gun_ena ? 32'h80808080 : psx_joy1;
            p2_btn_state = i_gun_ena ? 16'h0 : psx_key2;
            p2_joy_state = i_gun_ena ? 32'h80808080 : psx_joy2;
            p3_btn_state = 16'h0;
            p4_btn_state = 16'h0;
        end
        GC_PS2_SNES: begin //0xD : SNES 1P
            SNAC_OUT1 = SERLAT_SNAC_OUT1;
            SNAC_OUT2 = SERLAT_SNAC_OUT2;
            p1_btn_state = sl_p1;
            p2_btn_state = 16'h0; //1 jugador
            p3_btn_state = 16'h0;
            p4_btn_state = 16'h0;
        end
        GC_PS2_DB15: begin //0xE : DB15 2P
            SNAC_OUT1 = SERLAT_SNAC_OUT1;
            SNAC_OUT2 = SERLAT_SNAC_OUT2;
            p1_btn_state = sl_p1;
            p2_btn_state = sl_p2;
            p3_btn_state = 16'h0;
            p4_btn_state = 16'h0;
        end
        GC_PS2_NES: begin //0xC : NES 1P
            SNAC_OUT1 = SERLAT_SNAC_OUT1;
            SNAC_OUT2 = SERLAT_SNAC_OUT2;
            p1_btn_state = sl_p1;
            p2_btn_state = 16'h0;
            p3_btn_state = 16'h0;
            p4_btn_state = 16'h0;
        end
        //GC_PS2_NONE (0xF) default case
        default: begin
            SNAC_OUT1 = 1'b0;
            SNAC_OUT2 = 1'b0;
            p1_btn_state = 16'h0; 
            p2_btn_state = 16'h0;
            p3_btn_state = 16'h0; 
            p4_btn_state = 16'h0;
        end
        endcase
    end

    //=========================================================================
    // PS/2 Keyboard SNAC
    // Generic ps2_keyboard with debounce: returns scancode
    //   KCLK = CART_PIN30_IN   (pin30)
    //   KDAT = CART_BK0_IN[7]  (bank0[7])
    //=========================================================================
    // debounce ~11-12 us: 2^size/CLK ~ 12us
    localparam int PS2_DEBOUNCE_SIZE = $clog2(MASTER_CLK_FREQ / 85_000);

    wire kbd_code_new_i;

    ps2_keyboard #(
        .clk_freq              (MASTER_CLK_FREQ),
        .debounce_counter_size (PS2_DEBOUNCE_SIZE)
    ) ps2_kbd_snac (
        .clk          (i_clk),
        .ps2_clk      (CART_PIN30_IN),   // KCLK
        .ps2_data     (CART_BK0_IN[7]),  // KDAT
        .ps2_code_new (kbd_code_new_i),
        .ps2_code     (o_ps2_code)
    );
    assign o_ps2_code_new = kbd_code_new_i & ~mouse_busy;


    //=========================================================================
    // PS/2 Mouse SNAC
    //   MCLK = CART_PIN31_IN (pin31, inidividual dir)
    //   MDAT = CART_BK0_IN[5] (bank0[5], shared dir)
    //=========================================================================
//    ps2_mouse #(
//        .CLK_HZ       (MASTER_CLK_FREQ),
//        .ENABLE_WHEEL (1'b1)
//    ) ps2_mouse_snac (
//        .clk        (i_clk),
//        .rst        (i_rst | ~ps2_group),   // solo activo en configs K&M (0xC..0xF)
//        .ps2_clk_i  (CART_PIN31_IN),        // MCLK
//        .ps2_dat_i  (CART_BK0_IN[5]),       // MDAT
//        .ps2_clk_oe (mouse_clk_oe),         // -> CART_PIN31_DIR (ver edit 3)
//        .ps2_dat_oe (mouse_dat_oe),         // -> CART_BK0_DIR   (ver edit 3)
//        .bus_req    (mouse_busy),           // congela teclado/SERLAT
//        .bus_grant  (1'b1),                 // unico transmisor del banco
//        .bus_busy   (1'b0),
//        .cmd_wr(1'b0), .cmd_din(8'h00), .cmd_ready(), .cmd_done(), .cmd_ack(),
//        .init_done  (o_mouse_ready),
//        .has_wheel  (),
//        .mouse_valid(o_mouse_valid),
//        .btn        (o_mouse_btn),
//        .dx         (o_mouse_dx),
//        .dy         (o_mouse_dy),
//        .dz         (o_mouse_dz),
//        .x_ovf(), .y_ovf()
//    );
endmodule