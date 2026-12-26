`timescale 1ns/1ns
// Testbench of gb_crt: a source raster as lcd.v draws it, and checks on the output:
// geometry of every picture line, source rows in order, one source frame per output
// field (no tearing), line and field periods, and the distance to the source.
module tb;
    int SETTLE = 6;
    reg clk_w = 0, clk = 0;
    always #1 clk_w = ~clk_w;
    initial forever begin #1 clk = 1; #2 clk = 0; #1; end   // half the rate, edges aligned

    int size = 1, vt = 0, border = 0, phase = 100000, glitch = 0, lowlat = 0;
    reg ll = 0;
    initial begin
        void'($value$plusargs("size=%d", size));
        void'($value$plusargs("vt=%d", vt));
        void'($value$plusargs("border=%d", border));
        void'($value$plusargs("phase=%d", phase));
        void'($value$plusargs("lowlat=%d", lowlat));     // 2: switched on while running
        if (lowlat != 0) SETTLE = 70;
        ll = lowlat == 1;
        void'($value$plusargs("glitch=%d", glitch));     // restart the LCD in mid frame
    end

    // ---------------------------------------------------------------- source
    int hc = 0, vc = 0, div = 0, frame = 0, wait_n = 0;
    reg ce_w = 0, hbl_w = 1, vbl_w = 1;
    reg [23:0] rgb_w = 0;
    int W, H;
    always_comb begin W = border ? 256 : 160; H = border ? 224 : 144; end
    always @(posedge clk_w) begin
        ce_w <= 0;
        if (wait_n < phase) wait_n <= wait_n + 1;
        else begin
            div <= div + 1;
            if (div == (hc == 424 ? 15 : 9)) begin
                div <= 0; ce_w <= 1;
                hbl_w <= !(hc < W); vbl_w <= !(vc >= 20 && vc < 20 + H);
                begin
                    int x, y;
                    x = hc; y = vc - 20;
                    rgb_w <= {y[4:0], 3'b0,  1'b1, frame[0], y[7:5], 3'b0,  x[4:0], 3'b0};
                end
                if (glitch != 0 && frame % 3 == 2 && vc == 60 + frame % 90 && hc == 200) begin
                    hc <= 0; vc <= 0; frame <= frame + 1;
                end else if (hc == 424) begin
                    hc <= 0;
                    if (vc == 263) begin vc <= 0; frame <= frame + 1; end else vc <= vc + 1;
                end else hc <= hc + 1;
            end
        end
    end

    // ---------------------------------------------------------------- device
    wire [23:0] rgb;
    wire hs, vs, cs, de;
    wire [21:16] ca;
    wire [15:0]  do0, do1;
    reg  [15:0]  di0 = 0, di1 = 0;
    wire         drive, adv_n, ce_n, oe_n, we_n;
    gb_crt dut (
        .cram_a(ca), .cram0_do(do0), .cram1_do(do1), .cram0_di(di0), .cram1_di(di1),
        .cram_drive(drive), .cram_adv_n(adv_n), .cram_ce_n(ce_n), .cram_oe_n(oe_n), .cram_we_n(we_n),
        .clk_w(clk_w), .ce_w(ce_w), .rgb_w(rgb_w), .hbl_w(hbl_w), .vbl_w(vbl_w),
        .border_w(border[0]), .mono_w(1'b0),
        .clk(clk), .lowlat(ll), .size(3'(size)), .smooth(1'b0), .palette(2'd0), .video_type(4'(vt)),
        .out_rgb(rgb), .out_hs(hs), .out_vs(vs), .out_cs(cs), .out_de(de)
    );

    // ---------------------------------------------------------------- PSRAM model
    // Data is only valid 3 clocks (89 ns) after the address, and a write needs WE# low for 2
    // clocks and stable data.
    reg [15:0] mem0 [0:2097151];
    reg [15:0] mem1 [0:2097151];
    reg [20:0] maddr = 0;
    reg        adv_d = 1, we_d = 1, ce_d = 1;
    reg [15:0] d0_d = 0, d1_d = 0;
    int        age = 0, wlow = 0, merr = 0;
    always @(posedge clk) begin
        adv_d <= adv_n; we_d <= we_n; ce_d <= ce_n; d0_d <= do0; d1_d <= do1;
        age <= age + 1;
        if (!ce_n && !adv_n) begin maddr <= {ca[20:16], do0}; age <= 0; if (!drive) merr++; end
        if (!we_n) wlow <= wlow + 1; else wlow <= 0;
        if (we_n && !we_d) begin
            if (wlow < 2 || do0 !== d0_d || !drive) merr++;
            mem0[maddr] <= d0_d; mem1[maddr] <= d1_d;
        end
        if (!oe_n && !ce_n && drive) merr++;                    // bus contention
    end
    always @(negedge clk) begin
        di0 <= !ce_n && !oe_n && age >= 2 ? mem0[maddr] : 16'h7FFF ^ 16'(t);
        di1 <= !ce_n && !oe_n && age >= 2 ? mem1[maddr] : 16'h7FFF ^ 16'(t);
    end

    // ---------------------------------------------------------------- expected
    int mode, exp_lines, exp_w, s, d, tot_lines;
    initial begin
        #1;
        mode = vt >= 5 ? 3 : (size >= 4 && vt == 2) ? 2 : size >= 3 ? 1 : 0;
        if (border) begin
            if (mode == 0) begin exp_lines = 224; s = 1; d = 1; end
            else           begin exp_lines = 448; s = 1; d = 2; end
            exp_w = mode < 2 ? 1413 : 683;
        end else if (mode == 0) begin
            if (size == 0)      begin exp_lines = 144; s = 1; d = 1; exp_w = 883;  end
            else if (size == 1) begin exp_lines = 216; s = 2; d = 3; exp_w = 1325; end
            else                begin exp_lines = 240; s = 3; d = 5; exp_w = 1472; end
        end else begin
            exp_lines = 432; s = 1; d = 3; exp_w = mode == 1 ? 1325 : 640;
        end
        if (mode == 1) exp_lines = exp_lines / 2;
    end

    // ---------------------------------------------------------------- checks
    longint t = 0, t_src = 0, t_field = 0, t_line = 0;
    int errors = 0, checks = 0, fields = 0;
    int prev_id = -1;
    int n = 0, lx = 0, px = 0, steps = 0, ly = 0, lines = 0, fid = 0, field_id = 0, des = 0;
    reg hs_d = 0, vs_d = 0, old_vbl = 1;
    reg settled = 0;
    int minlag = 1000000000, maxlag = -1000000000, minper = 1000000000, maxper = 0;

    always @(posedge clk_w) begin
        if (ce_w) begin
            old_vbl <= vbl_w;
            if (old_vbl && !vbl_w) t_src <= t;
        end
    end

    task automatic fail(string m, int got, int want);
        errors++;
        if (errors < 15) $display("  FAIL field %0d line %0d: %s = %0d, expected %0d", fields, lines, m, got, want);
    endtask

    wire vga_inv = vt >= 5;
    wire hsn = hs ^ vga_inv, vsn = vs ^ vga_inv;
    reg in_line = 0;
    always @(posedge clk) begin
        t <= t + 1;
        settled <= fields > SETTLE;
        hs_d <= hsn; vs_d <= vsn;
        if (de && rgb != 0) begin
            int y, x, f;
            y = {rgb[13:11], rgb[23:19]};
            x = rgb[7:3];
            f = rgb[14];
            if (n == 0) begin
                ly = y; px = x; steps = 0; lx = x; fid = f;
                if (lines == 0) begin
                    if (settled && glitch == 0 && f == prev_id) fail("frame repeated or dropped", f, 1 - f);
                    prev_id = f;
                    field_id = f;
                    if (settled) begin
                        int lag;
                        lag = int'(t - t_src);
                        if (lag < minlag) minlag = lag;
                        if (lag > maxlag) maxlag = lag;
                    end
                end
            end else begin
                if (y != ly && settled) fail("row inside a line", y, ly);
                if (x != px) begin
                    steps++;
                    if (x != (px + 1) % 32 && settled) fail("column step", x, (px + 1) % 32);
                end
                px = x;
            end
            n++;
        end else if (n != 0) begin
            if (settled) begin
                int p, want;
                p = mode == 1 ? 2 * lines + (ly_field() ? 1 : 0) : lines;
                want = (p * s) / d;
                checks++;
                if (n != exp_w) fail("width", n, exp_w);
                if (lx != 0) fail("first column", lx, 0);
                if (steps != (border ? 255 : 159)) fail("columns", steps + 1, border ? 256 : 160);
                if (ly != want) fail("source row", ly, want);
                if (fid != field_id) fail("frame inside a field (tearing)", fid, field_id);
            end
            lines++;
            n = 0;
        end
        // new field: the vertical sync starts
        if (vsn && !vs_d && t - t_field > 100000) begin
            if (settled && fields > SETTLE + 2) begin
                int per;
                per = int'(t - t_field);
                if (per < minper) minper = per;
                if (per > maxper) maxper = per;
                if (lines != exp_lines) fail("picture lines", lines, exp_lines);
            end
            t_field <= t;
            fields++;
            lines = 0;
        end
    end
    function automatic bit ly_field();
        return dut.field;
    endfunction

    always @(posedge clk) if (lowlat == 2 && fields == 5) ll <= 1;

    // the line period must not move, not even while the lock is being sought
    longint t_hs = 0;
    int hmin = 1000000, hmax = 0;
    always @(posedge clk) begin
        if (hsn && !hs_d) begin
            if (fields > 2) begin
                int hp;
                hp = int'(t - t_hs);
                if (hp < hmin) hmin = hp;
                if (hp > hmax) hmax = hp;
            end
            t_hs <= t;
        end
    end

    initial begin
        wait (fields > SETTLE + 12);
        $display("  line %0d..%0d clk", hmin, hmax);
        if (hmax - hmin > (mode == 1 ? 24 : 6)) begin errors++; $display("  FAIL line period moves"); end
        $display("size %0d vt %0d border %0d phase %0d: mode %0d, %0d lines checked, field %0d..%0d clk, first line %0d..%0d clk behind the source, %0d errors",
                 size, vt, border, phase, mode, checks, minper, maxper, minlag, maxlag, errors);
        // the newest complete frame: never more than two frames old, and a steady distance
        if (lowlat != 0 ? (minlag < 4000 || maxlag > 9000)
                        : glitch == 0 && (minlag < 0 || maxlag > 2 * 561792 || maxlag - minlag > 600000)) begin
            errors++; $display("  FAIL distance to the source");
        end
        if (merr != 0) begin errors++; $display("  FAIL PSRAM protocol, %0d", merr); end
        if (maxper - minper > 8) begin errors++; $display("  FAIL field length is not steady"); end
        if (errors != 0 || checks < 1000) $fatal(1, "FAIL");
        $finish;
    end
    initial begin #2000000000; $fatal(1, "timeout"); end
endmodule
