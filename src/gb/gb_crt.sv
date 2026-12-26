// SPDX-License-Identifier: GPL-3.0-or-later
// gb_crt - CRT / VGA output of the Game Boy picture for the Analogizer.
// By Javier (RndMnkIII), 2026. The Pocket screen is not touched by this module.
//
// The picture that lcd.v draws (160x144, or 256x224 with the SGB border) is written to a triple
// frame buffer in the two PSRAM chips and shown with a video timing of its own:
//
//   240p   15.77 kHz, 264 lines          1x (144 lines), 1.5x (216), 5:3 (240)
//   480i   15.73 kHz, 525 lines          3x (432 lines)
//   480p   31.54 kHz, 528 lines          3x (432 lines): YPbPr, or VGA on the SVGA modes
//
// With the SGB border (224 lines) the 240p modes show 1x and the 480 line modes 2x.
//
// Two ways of following the LCD (input lowlat, "CRT sync" in the menu):
//
//   Stable (lowlat 0)      The output timing is fixed: it is never stretched or restarted to
//                          follow the game, so the display keeps its lock whatever the LCD does.
//                          Each output frame (or field) shows the latest complete frame of a
//                          triple buffer in PSRAM; an unfinished one (LCD switched off or on) is
//                          never shown. The delay is up to one frame.
//   Low latency (lowlat 1) The picture goes through a ring of rows in block RAM and is shown 3
//                          LCD lines behind. The output is locked to the LCD: when the game
//                          restarts it, whole lines are added to or removed from the frames (at
//                          most LINE_MAX a frame, the rest below one line FINE_MAX clocks a
//                          frame) and the picture may be broken until the lock is back.
//
// Source and output frames are FRAME clocks long, so nothing is dropped or repeated while the
// LCD runs. In PSRAM the even pixels are kept in chip 0 and the odd ones in chip 1; each chip
// has its own address and data pins, so both are accessed at once (asynchronous mode, address
// and data multiplexed).
`default_nettype none

module gb_crt #(
    parameter [2:0]  LINE_MAX = 3'd4,     // low latency: lines of 2128 clocks in one frame
    parameter [19:0] FINE_MAX = 20'd512   // and, below one line, clocks a frame (0.1 %)
) (
    // ------------------------------------------------ source: output of lcd.v
    input  wire        clk_w,            // 2 x clk
    input  wire        ce_w,             // one clk_w cycle per LCD pixel
    input  wire [23:0] rgb_w,
    input  wire        hbl_w,
    input  wire        vbl_w,
    input  wire        border_w,         // 256x224 SGB picture (quasi-static)
    input  wire        mono_w,           // the game picture is in the four DMG greys

    // ------------------------------------------------ output
    input  wire        clk,              // 33.554432 MHz
    input  wire        lowlat,           // 0 stable (PSRAM), 1 low latency (block RAM)
    input  wire [2:0]  size,             // 0 1x, 1 1.5x, 2 5:3, 3 480i 3x, 4 480p 3x (YPbPr)
    input  wire        smooth,           // blend rows on the non-integer sizes
    input  wire [1:0]  palette,          // 0 as the core, 1 DMG green, 2 Pocket grey, 3 GB Light
    input  wire [3:0]  video_type,       // Analogizer video type (analogizer.bin)

    output reg  [23:0] out_rgb,
    output reg         out_hs,           // VGA: active low
    output reg         out_vs,           // VGA: active low
    output reg         out_cs,           // composite sync, low = sync
    output reg         out_de,

    // ------------------------------------------------ PSRAM 0 and 1 (same controls)
    output reg  [21:16] cram_a,
    output reg  [15:0]  cram0_do,
    output reg  [15:0]  cram1_do,
    input  wire [15:0]  cram0_di,
    input  wire [15:0]  cram1_di,
    output reg          cram_drive,      // 1: cram_do goes to the dq pins
    output reg          cram_adv_n,
    output reg          cram_ce_n,
    output reg          cram_oe_n,
    output reg          cram_we_n
);

    localparam [19:0] FRAME    = 20'd561792;   // 2128 x 264
    localparam [19:0] LAG      = 20'd6384;     // low latency: 3 source lines behind the LCD

    localparam [1:0] M_240P = 2'd0, M_480I = 2'd1, M_480P = 2'd2, M_VGA = 2'd3;

    // ============================================================ source side (clk_w)
    // A ring of rows, RGB555, not a whole frame.
    //   160x144: 128 rows of 160. The output is never more than 100 rows behind the LCD (5:3,
    //            the slowest reading, needs 96 + 3).
    //   256x224: 8 rows of 256. With the border the picture is read at the rate it is written
    //            (1x, or 2x on 480 lines), 3 rows behind.
    reg [14:0] fb [0:20479];
    reg        src_tgl = 1'b0;                 // flips on the first pixel of a source frame
    reg [14:0] wbase = 15'd0;                  // address of the row being written
    wire [14:0] wnext = wide ? {4'd0, wbase[10:8] + 3'd1, 8'd0}
                             : wbase == 15'd20320 ? 15'd0 : wbase + 15'd160;
    //
    // Pixel pairs, and a mark at the end of each frame, cross to clk through a small FIFO.
    // Entry: {mark, row, pair, odd pixel, even pixel}; a mark has the row count in "row" and
    // {mono, border} in the low bits.
    // (in LUT RAM: the block RAM of the device is full)
    (* ramstyle = "MLAB, no_rw_check" *) reg [45:0] fifo [0:31];
    reg [5:0]  wptr = 6'd0, wgray = 6'd0;
    reg [7:0]  wx = 8'd0, rows = 8'd0;
    reg [14:0] even_px = 15'd0;
    reg        line_open = 1'b0, wide = 1'b0;

    wire [14:0] px555 = {rgb_w[23:19], rgb_w[15:11], rgb_w[7:3]};
    wire        mark = ce_w && vbl_w && rows != 8'd0;
    wire        pair = ce_w && !vbl_w && !hbl_w && wx[0];
    wire [5:0]  wptr_n = wptr + 6'd1;

    always @(posedge clk_w) begin
        if (mark || pair) begin
            fifo[wptr[4:0]] <= mark ? {1'b1, rows, 7'd0, 28'd0, mono_w, wide}
                                    : {1'b0, rows, wx[7:1], px555, even_px};
            wptr  <= wptr_n;
            wgray <= wptr_n ^ (wptr_n >> 1);
        end
        if (ce_w) begin
            if (vbl_w) begin
                wx <= 8'd0; rows <= 8'd0; line_open <= 1'b0;
                wide <= border_w;
                wbase <= 15'd0;
            end else if (!hbl_w) begin
                fb[wbase + {7'd0, wx}] <= px555;
                if (!line_open && rows == 8'd0) src_tgl <= ~src_tgl;
                if (!wx[0]) even_px <= px555;
                wx <= wx + 8'd1;
                line_open <= 1'b1;
            end else if (line_open) begin                  // end of a row
                wx <= 8'd0; line_open <= 1'b0; wbase <= wnext;
                if (rows != 8'd255) rows <= rows + 8'd1;
            end
        end
    end

    function automatic [14:0] row_addr(input [7:0] y, input bordered);
        row_addr = bordered ? {4'd0, y[2:0], 8'd0} : {1'b0, y[6:0], 7'd0} + {3'd0, y[6:0], 5'd0};
    endfunction

    reg [14:0] raddr = 15'd0;
    reg [14:0] fb_q;
    always @(posedge clk) fb_q <= fb[raddr];

    reg [2:0] tgl_s = 3'd0;
    reg       border_s = 1'b0, border_c = 1'b0, mono_s = 1'b0, mono_c = 1'b0;
    always @(posedge clk) begin
        tgl_s <= {tgl_s[1:0], src_tgl};
        {border_c, border_s} <= {border_s, border_w};
        {mono_c, mono_s} <= {mono_s, mono_w};
    end
    wire src_start = tgl_s[2] ^ tgl_s[1];


    // ============================================================ output mode
    // A 31 kHz picture is only sent to a display that asked for it: the SVGA modes, or YPbPr
    // with the 480p size. On any other 15 kHz mode that size shows 480i.
    wire [1:0] mode_req = video_type >= 4'd5 ? M_VGA :
                          (size >= 3'd4 && video_type == 4'd2) ? M_480P :
                          size >= 3'd3 ? M_480I : M_240P;

    reg [1:0] mode = M_240P;
    reg [2:0] size_q = 3'd1;
    reg       border = 1'b0, smooth_q = 1'b0, mono = 1'b0;
    reg [1:0] pal_q = 2'd0;

    wire interlace = mode == M_480I;
    wire low_rate  = mode == M_240P || mode == M_480I;

    // picture: height in lines, width in clocks, rows per line = S / D
    reg [9:0]  img_h;
    reg [10:0] img_w;
    reg [2:0]  s_num, d_den;
    always @* begin
        if (border) begin                                   // 256 x 224
            if (mode == M_240P) begin img_h = 10'd224; s_num = 3'd1; d_den = 3'd1; end
            else                begin img_h = 10'd448; s_num = 3'd1; d_den = 3'd2; end
            img_w = low_rate ? 11'd1413 : 11'd683;
        end else if (mode == M_240P) begin                  // 160 x 144
            case (size_q)
                3'd0:    begin img_h = 10'd144; s_num = 3'd1; d_den = 3'd1; img_w = 11'd883;  end
                3'd1:    begin img_h = 10'd216; s_num = 3'd2; d_den = 3'd3; img_w = 11'd1325; end
                default: begin img_h = 10'd240; s_num = 3'd3; d_den = 3'd5; img_w = 11'd1472; end
            endcase
        end else begin
            img_h = 10'd432; s_num = 3'd1; d_den = 3'd3;
            img_w = low_rate ? 11'd1325 : 11'd640;
        end
    end

    wire [8:0] src_w = border ? 9'd256 : 9'd160;
    wire [7:0] src_h = border ? 8'd224 : 8'd144;

    // ============================================================ timing
    // ticks per output frame (or field): lines, or half lines when interlaced
    reg [9:0] ticks = 10'd264;

    reg [19:0] period = FRAME;           // clocks of this output frame
    reg [19:0] nco = 20'd0;
    reg [19:0] fcnt = 20'd0;             // clocks since the output frame start
    reg [9:0]  tick = 10'd0;
    reg [10:0] hf = 11'd0;               // 480i: half line 0..1049; else the line
    reg        field = 1'b0;
    reg [11:0] cnt = 12'd0;              // clocks inside the output line
    reg [11:0] tcnt = 12'd0;             // clocks inside the tick
    reg [9:0]  vline = 10'd0;            // line since the frame start
    reg        new_line = 1'b0;

    wire step_ev = nco + {10'd0, ticks} >= period;
    wire frame_end = step_ev && tick == ticks - 10'd1;

    // vertical layout: first line and lines of the display area
    wire [9:0] de_first = mode == M_240P ? 10'd19 : mode == M_480I ? (field ? 10'd284 : 10'd21) :
                          mode == M_480P ? 10'd43 : 10'd38;
    wire [9:0] de_lines = interlace || mode == M_240P ? 10'd240 : 10'd480;
    wire [9:0] field_h  = interlace ? {1'b0, img_h[9:1]} : img_h;
    wire [9:0] v_first  = de_first + ((de_lines - field_h) >> 1);

    reg        lowlat_q = 1'b0;          // lowlat of the frame being shown

    // ------------------------------------------------- low latency: lock to the source
    // Clocks from the output frame start to the first picture line: 2128 a line (240p),
    // 1064 a line (480p, VGA), 1070 a half line (480i; the first picture line is a half line later in the second).
    // Interlaced: the same point of the field for both fields (their pictures start half a
    // line apart), so the fields keep the same length.
    wire [9:0]  first_tick = interlace ? 10'((10'd21 + ((10'd240 - {1'b0, img_h[9:1]}) >> 1)) << 1) : v_first;
    wire [11:0] tick_len = mode == M_240P ? 12'd2128 : mode == M_480I ? 12'd1070 : 12'd1064;
    reg  [19:0] t_first = 20'd0;
    always @(posedge clk) t_first <= first_tick * tick_len;
    wire [19:0] target = t_first - LAG;

    // The frame being shown may itself be longer or shorter than FRAME (a correction): that part
    // of the error is already dealt with, so every frame can be measured.
    wire signed [21:0] diff = $signed({2'b0, fcnt}) - $signed({2'b0, target})
                              - ($signed({2'b0, period}) - $signed({2'b0, FRAME}));
    wire signed [21:0] diff_w = diff < 0 ? diff + $signed({2'b0, FRAME}) : diff;
    wire [19:0] ahead = diff_w >= $signed({2'b0, FRAME}) ? 20'(diff_w - $signed({2'b0, FRAME}))
                                                         : 20'(diff_w);    // 0 .. FRAME-1
    wire        late = ahead > (FRAME >> 1);                               // the output is behind
    wire [19:0] err = late ? FRAME - ahead : ahead;
    wire [2:0]  whole = err >= 20'd8512 ? 3'd4 : err >= 20'd6384 ? 3'd3 :  // lines of 2128 in err
                        err >= 20'd4256 ? 3'd2 : err >= 20'd2128 ? 3'd1 : 3'd0;
    wire [2:0]  lines_now = whole > LINE_MAX ? LINE_MAX : whole;

    reg        corr_pend = 1'b0;         // a correction waits for the next frame
    reg        corr_long = 1'b0;         // 1: longer frame, 0: shorter
    reg [2:0]  corr_lines = 3'd0;        // whole lines
    reg [19:0] corr_fine = 20'd0;        // or clocks, when less than a line is left

    // A line is one tick (240p) or two (480p, VGA, and the half lines of 480i). Whole lines keep
    // the parity of the half lines, so the interlace is not disturbed.
    wire [19:0] line_clk = mode_req == M_480I ? 20'd2140 : 20'd2128;
    wire [9:0]  base_ticks = mode_req == M_240P ? 10'd264 : mode_req == M_480I ? 10'd525 : 10'd528;
    wire [9:0]  add_ticks = mode_req == M_240P ? {7'd0, corr_lines} : {6'd0, corr_lines, 1'b0};
    wire [19:0] delta = corr_lines == 3'd0 ? corr_fine : 20'(corr_lines * line_clk);

    // ------------------------------------------------- triple buffer
    // One buffer is shown, one holds the latest complete frame and one is written.
    reg [1:0] latest = 2'd0, shown = 2'd0, wbuf = 2'd1;
    reg [2:0] has_border = 3'd0, has_mono = 3'd0;
    reg       valid = 1'b0;                    // a complete frame exists
    reg       showing = 1'b0;                  // and the output frame shows one
    wire      publish;                         // the written buffer is complete
    wire      pub_border, pub_mono;
    wire [1:0] latest_n = publish ? wbuf : latest;
    wire [1:0] shown_n  = frame_end ? latest_n : shown;
    wire [1:0] free_n   = latest_n != 2'd0 && shown_n != 2'd0 ? 2'd0 :
                          latest_n != 2'd1 && shown_n != 2'd1 ? 2'd1 : 2'd2;

    always @(posedge clk) begin
        new_line <= 1'b0;
        cnt  <= cnt + 12'd1;
        tcnt <= tcnt + 12'd1;
        nco  <= step_ev ? nco + {10'd0, ticks} - period : nco + {10'd0, ticks};
        fcnt <= fcnt + 20'd1;

        if (lowlat_q && src_start && !corr_pend) begin
            corr_pend  <= 1'b1;
            corr_long  <= !late;
            corr_lines <= lines_now;
            corr_fine  <= lines_now != 3'd0 ? 20'd0 : err > FINE_MAX ? FINE_MAX : err;
        end

        latest <= latest_n;
        shown  <= shown_n;
        if (publish) begin
            has_border[wbuf] <= pub_border; has_mono[wbuf] <= pub_mono;
            valid <= 1'b1;
            wbuf  <= free_n;
        end

        if (frame_end) begin
            tick <= 10'd0; tcnt <= 12'd0; fcnt <= 20'd0; nco <= 20'd0;
            period    <= !(lowlat && corr_pend) ? FRAME : corr_long ? FRAME + delta : FRAME - delta;
            ticks     <= !(lowlat && corr_pend) ? base_ticks :
                         corr_long ? base_ticks + add_ticks : base_ticks - add_ticks;
            corr_pend <= 1'b0;
            lowlat_q  <= lowlat;
            showing   <= lowlat || valid || publish;
            size_q <= size; smooth_q <= smooth; pal_q <= palette;
            border <= lowlat ? border_c : publish ? pub_border : valid ? has_border[latest] : border_c;
            mono   <= lowlat ? mono_c   : publish ? pub_mono   : valid && has_mono[latest];
            mode   <= mode_req;
            if (mode_req != mode) begin                     // restart the raster
                field <= 1'b0; hf <= 11'd0; vline <= 10'd0; cnt <= 12'd0; new_line <= 1'b1;
            end else if (interlace && !field) begin         // second field: mid line
                field <= 1'b1; hf <= 11'd525;
            end else begin
                field <= 1'b0; hf <= 11'd0; vline <= 10'd0; cnt <= 12'd0; new_line <= 1'b1;
            end
        end else if (step_ev) begin
            tick <= tick + 10'd1;
            tcnt <= 12'd0;
            hf   <= hf + 11'd1;
            if (!interlace || hf[0]) begin                  // a line starts
                cnt <= 12'd0; new_line <= 1'b1;
                vline <= interlace ? 10'((hf + 11'd1) >> 1) : 10'(hf + 11'd1);
            end
        end
    end

    // ============================================================ rows of the next line
    // Four source rows are kept in line buffers (row modulo 4), read ahead of the output.
    wire [9:0] vnext = vline + 10'd1;
    wire       next_in = vnext >= v_first && vnext < v_first + field_h;
    wire [2:0] adv = interlace ? {s_num[1:0], 1'b0} : s_num;        // rows * D per field line

    reg [7:0]  row = 8'd0;               // source row of the next line
    reg [2:0]  acc = 3'd0;               // and its position inside the row, in 1/D
    wire       first = vnext == v_first;
    wire [3:0] asum = {1'b0, acc} + {1'b0, adv};
    wire       wrap = asum >= {1'b0, d_den};
    wire [7:0] row_n = first ? 8'd0 : row + {7'd0, wrap};
    wire [2:0] acc_n = first ? (interlace && field ? s_num : 3'd0) :
                       wrap ? 3'(asum - {1'b0, d_den}) : asum[2:0];
    wire [3:0] reach = {1'b0, acc_n} + {1'b0, s_num};               // end of the output line
    wire [1:0] mix_n = smooth_q && reach > {1'b0, d_den} ? 2'(reach - {1'b0, d_den}) : 2'd0;
    wire [7:0] row_b = row_n + 8'd1 >= src_h ? row_n : row_n + 8'd1;

    reg        pend_on = 1'b0, show_on = 1'b0;
    reg [1:0]  pend_mix = 2'd0, show_mix = 2'd0;
    reg [7:0]  pend_row = 8'd0, show_rowa = 8'd0, show_rowb = 8'd0, pend_rowb = 8'd0;

    always @(posedge clk) begin
        if (new_line) begin
            show_on <= pend_on; show_mix <= pend_mix; show_rowa <= pend_row; show_rowb <= pend_rowb;
            pend_on <= next_in;
            if (next_in) begin
                row <= row_n; acc <= acc_n;
                pend_mix <= mix_n; pend_row <= row_n; pend_rowb <= row_b;
            end
        end
    end

    // wanted: the rows of the next line and the one after them; the first ones in the top blank
    reg  [3:0] tag_ok = 4'd0;
    reg  [7:0] tag [0:3];
    // Low latency reads just in time: a row further ahead is not written yet.
    wire       may_fetch = showing && (pend_on || (!lowlat_q && vnext < v_first));
    wire [7:0] want0 = pend_on ? pend_row : 8'd0;
    wire [7:0] want1 = want0 + 8'd1, want2 = want0 + 8'd2;
    wire       miss0 = !(tag_ok[want0[1:0]] && tag[want0[1:0]] == want0);
    wire       miss1 = want1 < src_h && !(tag_ok[want1[1:0]] && tag[want1[1:0]] == want1);
    wire       miss2 = !lowlat_q && want2 < src_h && !(tag_ok[want2[1:0]] && tag[want2[1:0]] == want2);
    wire [7:0] miss_row = miss0 ? want0 : miss1 ? want1 : want2;

    // ============================================================ FIFO, read side
    reg  [5:0]  rptr = 6'd0, wg1 = 6'd0, wg2 = 6'd0;
    reg  [45:0] head;
    reg         head_ok = 1'b0;
    wire [5:0]  rgray = rptr ^ (rptr >> 1);
    wire        pop;
    always @(posedge clk) begin
        {wg2, wg1} <= {wg1, wgray};
        head    <= fifo[rptr[4:0]];
        head_ok <= rgray != wg2 && !pop;
        if (pop) rptr <= rptr + 6'd1;
    end

    // ============================================================ PSRAM
    reg [2:0] ph = 3'd0;                 // 0 idle, 1..6 an access
    reg       op_wr = 1'b0;
    reg [29:0] wdata = 30'd0;
    reg       f_act = 1'b0;              // a row is being read
    reg       f_live = 1'b0;             // the access in progress belongs to it
    reg [7:0] f_row = 8'd0;
    reg [6:0] f_col = 7'd0;
    reg       last_wr = 1'b0;

    wire idle = ph == 3'd0;
    wire do_wr = idle && head_ok && !(last_wr && f_act);
    wire do_rd = idle && f_act && !do_wr && !frame_end && !lowlat_q;
    assign pop = do_wr;
    wire   is_mark = head[45];
    assign publish    = pop && is_mark && head[44:37] == (head[0] ? 8'd224 : 8'd144);
    assign pub_border = head[0];
    assign pub_mono   = head[1];

    wire [20:0] waddr = {4'd0, wbuf, head[44:37], head[36:30]};
    wire [20:0] rdaddr = {4'd0, shown, f_row, f_col};
    wire [20:0] addr = do_wr ? waddr : rdaddr;

    reg        lw0 = 1'b0, lw1 = 1'b0;
    reg [14:0] lw_even = 15'd0, lw_odd = 15'd0;
    reg [9:0]  lw_addr = 10'd0;
    // Line buffers: the even rows in one, the odd rows in the other (the two rows of a line
    // are one of each), two rows each: one block of RAM apiece.
    reg [14:0] lb_even [0:511];
    reg [14:0] lb_odd [0:511];
    // low latency: the row comes from the ring, one pixel a clock, two clocks of delay
    reg [8:0]  b_col = 9'd0;
    reg        b1 = 1'b0, b2 = 1'b0, b1_last = 1'b0, b2_last = 1'b0;
    reg [9:0]  b1_at = 10'd0, b2_at = 10'd0;
    wire       b_go = lowlat_q && f_act && b_col < src_w && !frame_end;

    wire       lw = lw0 || lw1 || b2;
    wire [9:0] lw_at = b2 ? b2_at : lw1 ? {lw_addr[9:1], 1'b1} : lw_addr;
    wire [14:0] lw_px = b2 ? fb_q : lw1 ? lw_odd : lw_even;

    initial begin
        cram_a = 6'd0; cram0_do = 16'd0; cram1_do = 16'd0; cram_drive = 1'b0;
        cram_adv_n = 1'b1; cram_ce_n = 1'b1; cram_oe_n = 1'b1; cram_we_n = 1'b1;
    end

    always @(posedge clk) begin
        lw0 <= 1'b0; lw1 <= lw0;
        if (lw && !lw_at[8]) lb_even[{lw_at[9], lw_at[7:0]}] <= lw_px;
        if (lw &&  lw_at[8]) lb_odd[{lw_at[9], lw_at[7:0]}] <= lw_px;

        raddr <= row_addr(f_row, border) + {6'd0, b_col};
        b1 <= b_go; b1_at <= {f_row[1:0], b_col[7:0]}; b1_last <= b_col == src_w - 9'd1;
        b2 <= b1 && !frame_end; b2_at <= b1_at; b2_last <= b1_last;
        if (b_go) b_col <= b_col + 9'd1;
        if (b2 && b2_last) begin
            f_act <= 1'b0;
            tag_ok[f_row[1:0]] <= 1'b1; tag[f_row[1:0]] <= f_row;
        end

        case (ph)
            3'd0: begin
                cram_drive <= 1'b0;
                if ((do_wr && !is_mark) || do_rd) begin           // address phase
                    op_wr <= do_wr; wdata <= head[29:0]; last_wr <= do_wr;
                    cram_a <= {1'b0, addr[20:16]}; cram0_do <= addr[15:0]; cram1_do <= addr[15:0];
                    cram_drive <= 1'b1; cram_adv_n <= 1'b0; cram_ce_n <= 1'b0;
                    f_live <= do_rd;
                    ph <= 3'd1;
                end
            end
            3'd1: begin                                            // the address is latched
                cram_adv_n <= 1'b1; cram_we_n <= !op_wr;
                ph <= 3'd2;
            end
            3'd2: begin
                if (op_wr) begin cram0_do <= {1'b0, wdata[14:0]}; cram1_do <= {1'b0, wdata[29:15]}; end
                else begin cram_drive <= 1'b0; cram_oe_n <= 1'b0; end
                ph <= 3'd3;
            end
            3'd3, 3'd4: ph <= ph + 3'd1;
            default: begin                                         // 5: end of the access
                cram_we_n <= 1'b1; cram_oe_n <= 1'b1; cram_ce_n <= 1'b1;
                if (!op_wr && f_live && f_act) begin
                    lw0 <= 1'b1;
                    lw_even <= cram0_di[14:0]; lw_odd <= cram1_di[14:0];
                    lw_addr <= {f_row[1:0], f_col, 1'b0};
                    if (f_col == 7'(src_w[8:1] - 8'd1)) begin
                        f_act <= 1'b0;
                        tag_ok[f_row[1:0]] <= 1'b1; tag[f_row[1:0]] <= f_row;
                    end else f_col <= f_col + 7'd1;
                end
                ph <= 3'd0;
            end
        endcase

        if (!f_act && (idle || lowlat_q) && !b1 && !b2 && may_fetch && (miss0 || miss1 || miss2)) begin
            f_act <= 1'b1; f_row <= miss_row; f_col <= 7'd0; b_col <= 9'd0;
            tag_ok[miss_row[1:0]] <= 1'b0;
        end
        if (frame_end) begin                                       // another buffer from here
            tag_ok <= 4'd0; f_act <= 1'b0; f_live <= 1'b0; b1 <= 1'b0; b2 <= 1'b0;
        end
    end

    // ============================================================ horizontal
    wire [11:0] hs_w = mode == M_VGA ? 12'd128 : mode == M_480P ? 12'd79 : 12'd158;
    wire [11:0] de_h = mode == M_VGA ? 12'd192 : mode == M_480P ? 12'd151 : 12'd316;
    wire [11:0] de_w = mode == M_VGA ? 12'd853 : mode == M_480P ? 12'd895 : 12'd1767;
    wire [11:0] img_x = de_h + ((de_w - {1'b0, img_w}) >> 1);

    reg        h_on = 1'b0;
    reg [10:0] h_n = 11'd0;              // clocks inside the picture
    reg [11:0] h_acc = 12'd0;
    reg [7:0]  x = 8'd0;
    wire [11:0] h_sum = h_acc + {3'd0, src_w};

    always @(posedge clk) begin
        if (cnt == img_x) begin
            h_on <= show_on; h_n <= 11'd0; h_acc <= 12'd0; x <= 8'd0;
        end else if (h_on) begin
            h_n <= h_n + 11'd1;
            if (h_n == img_w - 11'd1) h_on <= 1'b0;
            if (h_sum >= {1'b0, img_w}) begin h_acc <= h_sum - {1'b0, img_w}; x <= x + 8'd1; end
            else h_acc <= h_sum;
        end
    end

    // ============================================================ pipeline
    wire de_v = vline >= de_first && vline < de_first + de_lines;
    wire de0  = de_v && cnt >= de_h && cnt < de_h + de_w;

    // syncs
    wire [10:0] hfield = field ? hf - 11'd525 : hf;                // half line inside the field
    wire        i_broad = hfield >= 11'd6 && hfield < 11'd12;
    wire        i_low = hfield < 11'd18 ? tcnt < (i_broad ? 12'd912 : 12'd77)
                                        : !hf[0] && cnt < hs_w;
    wire [9:0]  vs_lines = mode == M_480P ? 10'd6 : mode == M_VGA ? 10'd2 : 10'd3;
    wire        p_vsync = vline < vs_lines;
    wire        p_low = cnt < (p_vsync ? tick_len - hs_w : hs_w);
    wire        hs0 = interlace ? !hf[0] && cnt < hs_w : cnt < hs_w;
    wire        vs0 = interlace ? i_broad : p_vsync;
    wire        cs0 = ~(interlace ? i_low : p_low);

    // stage 1: line buffers
    reg [14:0] q_even, q_odd;
    reg        a_odd = 1'b0, b_odd = 1'b0;
    wire [14:0] qa = a_odd ? q_odd : q_even;
    wire [14:0] qb = b_odd ? q_odd : q_even;       // the same row as qa at the last line
    reg        on1 = 1'b0, de1 = 1'b0, hs1 = 1'b0, vs1 = 1'b0, cs1 = 1'b1;
    reg [7:0]  x1 = 8'd0;
    always @(posedge clk) begin
        q_even <= lb_even[{show_rowa[0] ? show_rowb[1] : show_rowa[1], x}];
        q_odd  <= lb_odd[{show_rowa[0] ? show_rowa[1] : show_rowb[1], x}];
        a_odd  <= show_rowa[0]; b_odd <= show_rowb[0];
        x1 <= x;
        {on1, de1, hs1, vs1, cs1} <= {h_on && showing, de0, hs0, vs0, cs0};
    end

    // stage 2: colours. The greys of a monochrome game take the chosen palette.
    function automatic [23:0] colour(input [14:0] p, input map, input [1:0] pal);
        reg [1:0] shade;
        reg       is_grey;
        begin
            is_grey = p[14:10] == p[9:5] && p[9:5] == p[4:0];
            case (p[4:0])
                5'd31:   shade = 2'd0;
                5'd21:   shade = 2'd1;
                5'd10:   shade = 2'd2;
                5'd0:    shade = 2'd3;
                default: begin shade = 2'd0; is_grey = 1'b0; end
            endcase
            case ({map && is_grey, pal, shade})
                // DMG green
                5'b1_01_00: colour = 24'h9BBC0F;
                5'b1_01_01: colour = 24'h8BAC0F;
                5'b1_01_10: colour = 24'h306230;
                5'b1_01_11: colour = 24'h0F380F;
                // Pocket grey
                5'b1_10_00: colour = 24'hC4CFA1;
                5'b1_10_01: colour = 24'h8B956D;
                5'b1_10_10: colour = 24'h4D533C;
                5'b1_10_11: colour = 24'h1F1F1F;
                // Game Boy Light
                5'b1_11_00: colour = 24'h00B581;
                5'b1_11_01: colour = 24'h009A71;
                5'b1_11_10: colour = 24'h00694A;
                5'b1_11_11: colour = 24'h004F3B;
                default: colour = {p[14:10], p[14:12], p[9:5], p[9:7], p[4:0], p[4:2]};
            endcase
        end
    endfunction

    // the SGB border around the game keeps its own colours
    function automatic in_game(input [7:0] px, input [7:0] py, input bordered);
        in_game = !bordered || (px >= 8'd48 && px < 8'd208 && py >= 8'd40 && py < 8'd184);
    endfunction

    reg [23:0] ca, cb;
    reg [1:0]  k2 = 2'd0;
    reg        half2 = 1'b0;
    reg        de2 = 1'b0, hs2 = 1'b0, vs2 = 1'b0, cs2 = 1'b1;
    always @(posedge clk) begin
        ca <= on1 ? colour(qa, mono && pal_q != 2'd0 && in_game(x1, show_rowa, border), pal_q) : 24'd0;
        cb <= on1 ? colour(qb, mono && pal_q != 2'd0 && in_game(x1, show_rowb, border), pal_q) : 24'd0;
        k2 <= show_mix;
        half2 <= d_den == 3'd3;             // 1.5x: the two rows share the line in halves
        {de2, hs2, vs2, cs2} <= {de1, hs1, vs1, cs1};
    end

    // stage 3: blend
    function automatic [7:0] blend(input [7:0] a, input [7:0] b, input [1:0] k, input half);
        reg [9:0]  sum;
        reg [19:0] third;
        begin
            sum = k == 2'd1 ? {1'b0, a, 1'b0} + {2'd0, b} : {1'b0, b, 1'b0} + {2'd0, a};
            third = sum * 20'd683;          // / 3, exact for sums up to 765
            if (k == 2'd0)  blend = a;
            else if (half)  blend = 8'(({1'b0, a} + {1'b0, b}) >> 1);
            else            blend = third[18:11];
        end
    endfunction

    wire vga = mode == M_VGA;
    always @(posedge clk) begin
        out_rgb <= !de2 ? 24'd0 : {blend(ca[23:16], cb[23:16], k2, half2),
                                   blend(ca[15:8],  cb[15:8],  k2, half2),
                                   blend(ca[7:0],   cb[7:0],   k2, half2)};
        out_de <= de2;
        out_hs <= hs2 ^ vga;
        out_vs <= vs2 ^ vga;
        out_cs <= cs2;
    end

endmodule

`default_nettype wire
