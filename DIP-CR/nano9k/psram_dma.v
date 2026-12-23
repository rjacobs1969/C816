// DMA engine: copies between block RAM 1 and 2 ($2000-$5FFF) and the 8 MB PSRAM
// inside the 9K's FPGA. The CPU keeps running meanwhile. 8 KB takes about 0.23 ms.
//
// Registers (the last hex digit; the CPU sees them at $DF28-$DF2F):
//   8, 9     MADDR   block RAM address, $2000-$5FFF, low byte first
//   A, B, C  PADDR   PSRAM address, $000000-$7FFFFF, low byte first
//   D, E     LEN     number of bytes, 2-16382; 0 = 16384
//   F        DMACTL  write: bit 0 = start, bit 1 = direction: 0 = PSRAM to block
//                    RAM, 1 = block RAM to PSRAM
//                    read: bit 7 = busy, bit 6 = error in the last transfer (no
//                    answer from the PSRAM), bit 5 = PSRAM ready, bit 1 = direction
// Bit 0 of the addresses and of the length is ignored: everything is even.
// While busy, writes to the registers are ignored. After a transfer MADDR and PADDR
// point behind it, so the next piece only needs a new start. LEN stays the same.
// After $5FFF comes $2000. A reset of the CPU ends the transfer.
// Do not use the part of the block RAM that is being copied until busy is 0.
//
// The PSRAM is two chips of 4 MB with a HyperBus interface: clock CK, 8 data lines,
// and RWDS, which marks the bytes on a read. CK is 24 MHz, four steps of clk:
//   step 0-1  first byte, CK rises in the middle
//   step 2-3  second byte, CK falls in the middle
// On a read, RWDS changes together with each byte. Both are sampled every 5.2 ns, and
// the byte is taken two samples after RWDS changed. That works with any delay.
// Transfers are cut into pieces of at most 64 bytes, because the PSRAM must be
// released within 4 us to refresh itself.
module psram_dma #(
    parameter INIT_CLOCKS = 65536       // after power-up: 1/4 reset, 3/4 waiting (min. 150 us)
) (
    input  wire        clk,             // 96 MHz
    input  wire        res_n,           // reset of the CPU
    input  wire        wr,
    input  wire [2:0]  a,
    input  wire [7:0]  d,
    output reg  [7:0]  q,

    // Second ports of block RAM 1 and 2
    output wire [12:0] ram_a,
    output wire [7:0]  ram_d,
    output wire        ram1_we,
    output wire        ram2_we,
    input  wire [7:0]  ram1_q,
    input  wire [7:0]  ram2_q,

    // PSRAM. Both chips get the same signals, only CS differs
    output reg         ps_res_n,
    output reg         ps_ck,
    output reg         ps_ck_n,
    output reg  [1:0]  ps_cs_n,
    output reg  [7:0]  ps_dq_o,
    output reg         ps_dq_oe,
    output reg         ps_rwds_oe,      // drives 0: write every byte
    input  wire [15:0] ps_dq_i,
    input  wire [1:0]  ps_rwds_i
);
    // Configuration of the PSRAM: 3 clocks latency, always twice. The first byte
    // of a memory access comes in clock 2 + 2 x 3, counted from 0
    localparam [63:0] CONFIG = 64'h6000_0100_0000_8FEF;
    localparam [5:0]  FIRST  = 6'd8;

    initial begin
        ps_res_n = 1'b0;   ps_ck = 1'b0;     ps_ck_n = 1'b1;   ps_cs_n = 2'b11;
        ps_dq_o = 8'd0;    ps_dq_oe = 1'b0;  ps_rwds_oe = 1'b0;
    end

    // ---- Registers ----
    reg  [13:0] m = 14'd0;              // byte in block RAM 1 and 2
    reg  [21:0] p = 22'd0;              // word in the PSRAM; bit 21 = chip
    reg  [12:0] len = 13'd0;            // words
    reg  [13:0] left = 14'd0;           // words still to do
    reg         busy = 1'b0, to_psram = 1'b0, error = 1'b0, ready = 1'b0;

    always @(posedge clk)
        case (a)
            3'd0: q <= m[7:0];
            3'd1: q <= {1'b0, m[13], !m[13], m[12:8]};
            3'd2: q <= {p[6:0], 1'b0};
            3'd3: q <= p[14:7];
            3'd4: q <= {1'b0, p[21:15]};
            3'd5: q <= {len[6:0], 1'b0};
            3'd6: q <= {2'b00, len[12:7]};
            3'd7: q <= {busy, error, ready, 3'd0, to_psram, 1'b0};
        endcase

    // ---- One access to the PSRAM ----
    localparam [2:0] S_POWER = 3'd0, S_IDLE = 3'd1, S_SIZE = 3'd2, S_START = 3'd3,
                     S_RUN = 3'd4, S_GAP = 3'd5;
    reg  [2:0]  state = S_POWER;
    reg  [16:0] init = 17'd0;
    reg  [1:0]  configs = 2'd0;         // chips that are configured
    reg         config_now = 1'b0;
    reg  [1:0]  ph = 2'd0;              // step in the clock
    reg  [5:0]  cyc = 6'd0;             // clock in the access
    reg  [63:0] out = 64'd0;            // command, and the value for the configuration
    reg  [5:0]  room = 6'd0, n = 6'd0;  // words: until the next 64 bytes, in this access
    reg         chip = 1'b0;
    reg         sending = 1'b0;         // data from the block RAM goes out
    reg         first_soon = 1'b0, last_word = 1'b0;
    reg  [2:0]  gap = 3'd0;
    reg         stop = 1'b0;

    reg  [6:0]  rx_left = 7'd0;         // bytes still to come
    reg         rx_on = 1'b0;
    reg         rx_we = 1'b0;
    reg  [7:0]  rx_byte = 8'd0;

    wire        reading = !config_now && !to_psram;
    wire [7:0]  ram_q   = m[13] ? ram2_q : ram1_q;
    assign ram_a   = m[12:0];
    assign ram_d   = rx_byte;
    assign ram1_we = rx_we && !m[13];
    assign ram2_we = rx_we && m[13];

    // ---- Reading: two samples of each line per step, "e" is the earlier one ----
    wire [15:0] dq_e, dq_l;
    wire [1:0]  rwds_e, rwds_l;
    genvar i;
    generate
        for (i = 0; i < 16; i = i + 1) begin : in_dq
            IDDR ddr (.CLK(clk), .D(ps_dq_i[i]), .Q0(dq_e[i]), .Q1(dq_l[i]));
        end
        for (i = 0; i < 2; i = i + 1) begin : in_rwds
            IDDR ddr (.CLK(clk), .D(ps_rwds_i[i]), .Q0(rwds_e[i]), .Q1(rwds_l[i]));
        end
    endgenerate

    reg  [7:0] b_e = 8'd0, b_l = 8'd0;
    reg        s_e = 1'b0, s_l = 1'b0, s_was = 1'b0;    // RWDS; s_was = sample before s_e
    reg        got_e = 1'b0, got_l = 1'b0;
    wire       new_e   = (s_e != s_was);
    wire       new_l   = (s_l != s_e);
    wire       rx_take = rx_on && rx_left != 7'd0 && (new_e || new_l);
    always @(posedge clk) begin
        b_e   <= chip ? dq_e[15:8] : dq_e[7:0];
        b_l   <= chip ? dq_l[15:8] : dq_l[7:0];
        s_e   <= rwds_e[chip];
        s_l   <= rwds_l[chip];
        s_was <= s_l;
        got_e <= rx_take && new_e;
        got_l <= rx_take && !new_e;
        rx_we   <= got_e || got_l;
        rx_byte <= got_e ? b_e : b_l;
    end

    // ---- The sequence ----
    always @(posedge clk) begin
        ps_ck   <= 1'b0;
        ps_ck_n <= 1'b1;
        if (!res_n)
            stop <= 1'b1;

        case (state)
            S_POWER: begin
                init <= init + 17'd1;
                if (init == INIT_CLOCKS / 4)
                    ps_res_n <= 1'b1;
                if (init == INIT_CLOCKS)
                    state <= S_IDLE;
            end
            S_IDLE: begin
                room       <= 6'd32 - {1'b0, p[4:0]};
                config_now <= !configs[1];
                ready      <= configs[1];
                if (!configs[1])
                    state <= S_START;
                else if (stop || left == 14'd0) begin
                    busy <= 1'b0;
                    left <= 14'd0;
                    stop <= 1'b0;
                end else
                    state <= S_SIZE;
            end
            S_SIZE: begin
                n     <= (left < {8'd0, room}) ? left[5:0] : room;
                state <= S_START;
            end
            S_START: begin
                chip     <= config_now ? configs[0] : p[21];
                ps_cs_n  <= (config_now ? configs[0] : p[21]) ? 2'b01 : 2'b10;
                ps_dq_oe <= 1'b1;
                out      <= config_now ? CONFIG
                            : {!to_psram, 2'b01, 11'd0, p[20:3], 13'd0, p[2:0], 16'd0};
                rx_left  <= reading ? {n, 1'b0} : 7'd0;
                if (!config_now) begin
                    left <= left - {8'd0, n};
                    p    <= p + {16'd0, n};
                end
                ph       <= 2'd0;
                cyc      <= 6'd0;
                sending  <= 1'b0;
                state    <= S_RUN;
            end
            S_RUN: begin
                ph      <= ph + 2'd1;
                ps_ck   <= ph[1] ^ ph[0];
                ps_ck_n <= !(ph[1] ^ ph[0]);
                if (ph == 2'd3)
                    cyc <= cyc + 6'd1;
                if (!ph[0]) begin
                    ps_dq_o <= sending ? ram_q : out[63:56];
                    out     <= {out[55:0], 8'd0};
                    if (sending)
                        m <= m + 14'd1;
                end
                if (reading && cyc == 6'd3)
                    ps_dq_oe <= 1'b0;
                if (reading && cyc == 6'd6)
                    rx_on <= 1'b1;
                if (!reading && !config_now && cyc == FIRST - 6'd1)
                    ps_rwds_oe <= 1'b1;
                first_soon <= !reading && !config_now && cyc == FIRST - 6'd1;
                last_word  <= (n == 6'd1);
                if (ph == 2'd3) begin
                    if (first_soon)
                        sending <= 1'b1;
                    if (sending)
                        n <= n - 6'd1;
                    if (config_now ? cyc == 6'd3
                        : to_psram ? sending && last_word
                        : rx_left == 7'd0 || cyc == 6'd62) begin
                        state <= S_GAP;
                        gap   <= 3'd0;
                    end
                    if (reading && cyc == 6'd62 && rx_left != 7'd0) begin
                        error <= 1'b1;
                        left  <= 14'd0;
                    end
                end
            end
            S_GAP: begin                // the last byte stays one step after CK fell
                gap        <= gap + 3'd1;
                ps_dq_oe   <= 1'b0;
                ps_rwds_oe <= 1'b0;
                sending    <= 1'b0;
                rx_on      <= 1'b0;
                if (gap == 3'd1)
                    ps_cs_n <= 2'b11;
                if (gap == 3'd7) begin
                    if (config_now)
                        configs <= {configs[0], 1'b1};
                    state <= S_IDLE;
                end
            end
            default: state <= S_IDLE;
        endcase

        if (rx_we)
            m <= m + 14'd1;
        if (rx_take)
            rx_left <= rx_left - 7'd1;

        if (wr && !busy && res_n)
            case (a)
                3'd0: m[7:0]   <= {d[7:1], 1'b0};
                3'd1: m[13:8]  <= {d[6], d[4:0]};
                3'd2: p[6:0]   <= d[7:1];
                3'd3: p[14:7]  <= d;
                3'd4: p[21:15] <= d[6:0];
                3'd5: len[6:0] <= d[7:1];
                3'd6: len[12:7] <= d[5:0];
                3'd7: begin
                    to_psram <= d[1];
                    if (d[0]) begin
                        busy  <= 1'b1;
                        error <= 1'b0;
                        left  <= {len == 13'd0, len};
                        stop  <= 1'b0;
                    end
                end
            endcase
    end
endmodule
