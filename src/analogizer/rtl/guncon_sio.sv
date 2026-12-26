//------------------------------------------------------------------------------
// guncon_sio.sv - Maestro SIO de PSX para la GunCon (G-Con45 / NPC-103)
//
// Modificado 2026-12-16 por Javier (RndMnkIII), port del Sega X Board: la
// pistola del jugador 1 va en el puerto 1 y la del jugador 2 en el puerto 2
// (ya no se alternan los puertos buscando una sola).  Con dos pistolas se leen
// en cuadros alternos: dos lecturas seguidas no caben entre la ultima linea y
// el sincronismo vertical.
//
//  Un sondeo por cada cambio de 'poll_tgl':
//    pistola:  -- 63 5A botonesL botonesH xL xH yL yH
//  Con una sola, tras el puerto 1 se mira si hay otra en el puerto 2.
//  250 kHz, LSB primero.  CMD cambia en el flanco de bajada de CLK y DAT se
//  muestrea en el de subida.  Tras cada byte, menos el ultimo, el mando baja
//  /ACK.  El numero de bytes sale del identificador (41 = 5 bytes; 63 y 73 = 9).
//
//  Protocolo: psx-spx, "Controllers and Memory Cards".
//------------------------------------------------------------------------------
`default_nettype none
`timescale 1ns/1ps

module guncon_sio #(
    parameter int CLK_HZ = 48_000_000,
    parameter int SCK_HZ = 250_000
)(
    input  wire        clk,
    input  wire        ena,            // 0: bus en reposo
    input  wire        poll_tgl,       // cada cambio pide un sondeo (asincrono)

    output reg         sck,
    output reg         cmd,
    output reg         att1_n,
    output reg         att2_n,
    input  wire        dat,            // asincrono
    input  wire        ack_n,          // asincrono

    // resultado: estable antes de que cambie done_tgl
    output reg         done_tgl,
    output reg         ok,             // ha contestado 63 5A
    output reg  [7:0]  id,             // ID de la pistola (FF: nada)
    output reg  [15:0] buttons,        // activos a 0
    output reg  [15:0] x,
    output reg  [15:0] y,

    // en este sondeo se ha leido el puerto 1 / el puerto 2
    output reg         upd1,
    output reg         upd2,
    // pistola del jugador 2, en el puerto 2
    output reg         ok2,
    output reg  [15:0] buttons2,       // activos a 0
    output reg  [15:0] x2,
    output reg  [15:0] y2
);
    localparam int HALF    = CLK_HZ / (2 * SCK_HZ);
    localparam int T_SEL   = CLK_HZ / 25_000;    // 40 us de ATT al primer byte
    localparam int T_ACKTO = CLK_HZ / 5_000;     // 200 us sin /ACK: no hay nadie
    localparam int T_GAP   = CLK_HZ / 100_000;   // 10 us entre bytes
    localparam int LAST    = 8;                  // indice maximo del ultimo byte

    localparam [3:0] S_IDLE = 4'd0, S_SEL = 4'd1, S_LOW = 4'd2, S_HIGH = 4'd3,
                     S_ACK  = 4'd4, S_GAP = 4'd5, S_END = 4'd6, S_PUB  = 4'd7,
                     S_NEXT = 4'd8;

    reg [2:0]  poll_s = 3'd0;
    reg [1:0]  dat_s = 2'b11;
    reg [2:0]  ack_s = 3'b111;
    always @(posedge clk) begin
        poll_s <= {poll_s[1:0], poll_tgl};
        dat_s  <= {dat_s[0], dat};
        ack_s  <= {ack_s[1:0], ack_n};
    end
    wire poll     = poll_s[2] ^ poll_s[1];
    wire ack_fall = ack_s[2] & ~ack_s[1];

    reg [3:0]  st = S_IDLE;
    reg [15:0] tmr = 16'd0;
    reg [3:0]  n = 4'd0;             // byte en curso
    reg [2:0]  b = 3'd0;             // bit en curso
    reg [7:0]  sh = 8'd0;
    reg [7:0]  rx [0:LAST];
    reg        ack_seen = 1'b0;
    reg        lost = 1'b0;          // falto un /ACK
    reg [3:0]  got = 4'd0;           // bytes recibidos
    reg        port2 = 1'b0;         // puerto en curso: 0 el 1, 1 el 2
    reg        dual = 1'b0;          // hay otra pistola en el puerto 2
    reg        turn2 = 1'b0;         // con dos pistolas, el proximo sondeo es el del puerto 2

    wire [7:0] tx = (n == 4'd0) ? 8'h01 : (n == 4'd1) ? 8'h42 : 8'h00;
    wire       found = !lost && (rx[1] == 8'h63) && (rx[2] == 8'h5A);
    // ultimo byte segun el ID: 2 + 2 x palabras (rx[1] ya vale desde el byte 2)
    wire [3:0] last = (n < 4'd2 || rx[1][3:0] >= 4'd3) ? 4'(LAST) : 4'd2 + {1'b0, rx[1][1:0], 1'b0};

    initial begin
        sck = 1'b1; cmd = 1'b1; att1_n = 1'b1; att2_n = 1'b1;
        done_tgl = 1'b0; ok = 1'b0; id = 8'hFF;
        buttons = 16'hFFFF; x = 16'd0; y = 16'd0;
        upd1 = 1'b0; upd2 = 1'b0;
        ok2 = 1'b0; buttons2 = 16'hFFFF; x2 = 16'd0; y2 = 16'd0;
    end

    always @(posedge clk) begin
        if (!ena) begin
            st <= S_IDLE; sck <= 1'b1; cmd <= 1'b1; att1_n <= 1'b1; att2_n <= 1'b1;
            port2 <= 1'b0;
            dual <= 1'b0; turn2 <= 1'b0; ok2 <= 1'b0; buttons2 <= 16'hFFFF;
        end else begin
            if (ack_fall && ((st == S_HIGH && b == 3'd7) || st == S_ACK)) ack_seen <= 1'b1;
            tmr <= tmr + 16'd1;
            case (st)
                S_IDLE: if (poll) begin
                    if (dual && turn2) begin att2_n <= 1'b0; port2 <= 1'b1; end   // jugador 2
                    else               begin att1_n <= 1'b0; port2 <= 1'b0; end   // jugador 1
                    n <= 4'd0; b <= 3'd0; got <= 4'd0; lost <= 1'b0;
                    tmr <= 16'd0; st <= S_SEL;
                end
                S_SEL: if (tmr == 16'(T_SEL - 1)) begin
                    sck <= 1'b0; cmd <= tx[0]; ack_seen <= 1'b0;
                    tmr <= 16'd0; st <= S_LOW;
                end
                S_LOW: if (tmr == 16'(HALF - 1)) begin
                    sck <= 1'b1; sh <= {dat_s[1], sh[7:1]};
                    tmr <= 16'd0; st <= S_HIGH;
                end
                S_HIGH: if (tmr == 16'(HALF - 1)) begin
                    tmr <= 16'd0;
                    if (b != 3'd7) begin
                        b <= b + 3'd1; sck <= 1'b0; cmd <= tx[b + 3'd1]; st <= S_LOW;
                    end else begin
                        rx[n] <= sh; got <= n + 4'd1; cmd <= 1'b1;
                        st <= (n == last) ? S_END : S_ACK;
                    end
                end
                S_ACK: begin
                    if (ack_seen && ack_s[1]) begin tmr <= 16'd0; st <= S_GAP; end
                    else if (tmr == 16'(T_ACKTO - 1)) begin
                        lost <= 1'b1; tmr <= 16'd0; st <= S_END;
                    end
                end
                S_GAP: if (tmr == 16'(T_GAP - 1)) begin
                    n <= n + 4'd1; b <= 3'd0; ack_seen <= 1'b0;
                    sck <= 1'b0; cmd <= 1'b0;                        // bit 0 de 42 y de 00
                    tmr <= 16'd0; st <= S_LOW;
                end
                S_END: if (tmr == 16'(T_GAP - 1)) begin
                    att1_n <= 1'b1; att2_n <= 1'b1;
                    tmr <= 16'd0;
                    if (!port2) begin
                        ok      <= found;
                        id      <= (got >= 4'd2) ? rx[1] : 8'hFF;
                        buttons <= found ? {rx[4], rx[3]} : 16'hFFFF;
                        x       <= found ? {rx[6], rx[5]} : 16'd0;
                        y       <= found ? {rx[8], rx[7]} : 16'd0;
                        upd1    <= 1'b1;
                        upd2    <= 1'b0;
                        turn2   <= 1'b1;
                        st      <= dual ? S_PUB : S_NEXT;
                    end else begin
                        ok2         <= found;
                        buttons2    <= found ? {rx[4], rx[3]} : 16'hFFFF;
                        x2          <= found ? {rx[6], rx[5]} : 16'd0;
                        y2          <= found ? {rx[8], rx[7]} : 16'd0;
                        if (dual) upd1 <= 1'b0;
                        upd2        <= 1'b1;
                        dual        <= found;
                        turn2       <= 1'b0;
                        st          <= S_PUB;
                    end
                end
                S_NEXT: if (tmr == 16'(T_SEL - 1)) begin             // ahora el puerto 2
                    att2_n <= 1'b0; port2 <= 1'b1;
                    n <= 4'd0; b <= 3'd0; got <= 4'd0; lost <= 1'b0;
                    tmr <= 16'd0; st <= S_SEL;
                end
                default: begin                     // S_PUB
                    done_tgl <= ~done_tgl; st <= S_IDLE;
                end
            endcase
        end
    end
endmodule
`default_nettype wire
