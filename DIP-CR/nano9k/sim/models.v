// Chip models with the slowest delays from the datasheets. Outputs are unknown
// (x) until the datasheet guarantees them, so reading too early gives an error.
// K scales the times: 1 = datasheet, 0.5 = a chip that is twice as fast.
`timescale 1ns/1ps

// ok goes high once "in" has not changed for "t" ns
module settled #(parameter W = 1) (input [W-1:0] in, input real t, output reg ok);
    integer n = 0, m = 0;
    initial ok = 0;
    always @(in) begin ok = 0; n = n + 1; m <= #(t) n; end
    always @(m) if (m == n) ok = 1;
endmodule

// SN74LVC245A at 1.8 V, -40 to 85 C: tpd 12.7, ten 15.3, tdis 17 ns
// At 3.3 V (the pair for the 20K): 6.3, 8.5 and 7.5 ns
module lvc245 #(parameter real K = 1, TPD = 12.7, TEN = 15.3, TDIS = 17) (input [7:0] a, input oe_n, output [7:0] b, output reg driving);
    wire ok_a, ok_oe;
    settled #(8) s1 (a, TPD * K, ok_a);
    settled #(1) s2 (oe_n, TEN * K, ok_oe);
    initial driving = 0;
    always @(oe_n) if (oe_n === 1'b0) driving <= #1 1'b1; else driving <= #(TDIS * K) 1'b0;
    assign b = !driving ? 8'bz : (oe_n === 1'b0 && ok_a && ok_oe) ? a : 8'bx;
endmodule

// AS6C4008-55
module as6c4008 #(parameter real TAA = 55, parameter NAME = "SRAM", parameter real K = 1)
    (input [18:0] a, input ce_n, oe_n, we_n, inout [7:0] dq, output reg driving);
    reg [7:0] mem [0:524287];
    integer errors = 0;
    realtime t_a = 0, t_d = 0, t_we = 0, t_ce = 0;
    wire ok_a, ok_ce, ok_oe;
    settled #(19) s1 (a, TAA * K, ok_a);
    settled #(1)  s2 (ce_n, TAA * K, ok_ce);
    settled #(1)  s3 (oe_n, TAA * K * 30 / 55, ok_oe);
    wire on = (ce_n === 1'b0) && (oe_n === 1'b0) && (we_n === 1'b1);
    initial driving = 0;
    always @(on) if (on) driving <= #(5 * K) 1'b1; else driving <= #(20 * K) 1'b0;  // tOLZ, tOHZ
    // When switched off, the old data fades out: no new or unknown data appears
    reg [7:0] last = 8'bx;
    wire [7:0] now = (ok_a && ok_ce && ok_oe) ? mem[a] : 8'bx;
    always @(now or on) if (on) last = now;
    assign dq = !driving ? 8'bz : on ? now : last;

    reg quiet = 0;                      // the speed test tries what must fail
    task check(input good, input [8*32:1] what); if (!good) begin
        errors = errors + 1;
        if (errors < 6 && !quiet) $display("  %0t %0s: %0s violated", $realtime, NAME, what);
    end endtask
    wire writing = (ce_n === 1'b0) && (we_n === 1'b0);
    wire unsure  = (ce_n !== 1'b1) && (we_n !== 1'b1) && !writing;
    always @(unsure) if (unsure && $realtime > 0) begin #0.001 if (unsure) check(0, "CE and WE known"); end
    always @(a) begin if (writing) check(0, "address stable in write"); t_a = $realtime; end
    always @(dq) t_d = $realtime;
    always @(negedge ce_n) t_ce = $realtime;
    integer errors_was;                 // a write ends when CE or WE rises
    always @(writing) if (writing) begin t_we = $realtime; end
    else if (t_we > 0) begin
        errors_was = errors;
        check($realtime - t_we >= 45 * K * TAA / 55, "tWP 45 ns");
        check($realtime - t_a  >= 50 * K * TAA / 55, "tAW 50 ns");
        check($realtime - t_ce >= 50 * K * TAA / 55, "tCW 50 ns");
        check($realtime - t_d  >= 25 * K * TAA / 55, "tDW 25 ns");
        check(t_a <= t_we, "tAS 0 ns");
        check(^dq !== 1'bx && ^a !== 1'bx, "known data and address");
        mem[a] = (errors == errors_was) ? dq : 8'bx;    // rules broken: unknown data
    end
endmodule

// W65C22S registers as plain memory, with the bus timing of the 3.3 V column
module w65c22 (input [3:0] rs, input rwb, phi2, cs_n, inout [7:0] d, output reg driving);
    reg [7:0] r [0:15];
    integer errors = 0, uses = 0;
    realtime t_in = 0, t_d = 0;
    reg sel = 0, valid = 0; reg [3:0] rs_l = 0; reg rd = 1;
    initial driving = 0;
    task check(input good, input [8*32:1] what); if (!good) begin
        errors = errors + 1;
        if (errors < 6) $display("  %0t VIA: %0s violated", $realtime, what);
    end endtask
    always @(rs or rwb or cs_n) begin
        if (phi2 && (sel || cs_n !== 1'b1)) check(0, "select stable while PHI2 high");
        t_in = $realtime;
    end
    always @(d) t_d = $realtime;
    always @(posedge phi2) begin
        sel = (cs_n === 1'b0); rs_l = rs; rd = rwb;
        if (sel) begin
            uses = uses + 1;
            check($realtime - t_in >= 10, "tACR/tACW 10 ns");
            check(^{rs, rwb} !== 1'bx, "known address");
            if (rd) begin driving <= #5 1'b1; valid <= #25 1'b1; end
        end
    end
    always @(negedge phi2) begin
        if (sel && !rd) begin
            check($realtime - t_d >= 10 && ^d !== 1'bx, "tDCW 10 ns");
            r[rs_l] = d;
        end
        driving <= #10 1'b0; valid <= #10 1'b0; sel = 0;
    end
    assign d = !driving ? 8'bz : valid ? r[rs_l] : 8'bx;
endmodule

// The 9K's flash chip: READ (03h) only. Output 10 ns after the clock falls and
// 33 MHz at most, the slowest values found for this family.
module spi_flash (input cs_n, clk, mosi, output reg miso);
    reg [7:0] mem [0:65535];
    integer bits = 0, errors = 0, i;
    reg [31:0] cmd = 0; reg [23:0] at = 0;
    realtime t_edge = 0, t_mosi = 0, t_cs = 0;
    initial begin miso = 1'bz; for (i = 0; i < 65536; i = i + 1) mem[i] = 8'hFF; end
    task check(input good, input [8*32:1] what); if (!good) begin
        errors = errors + 1;
        if (errors < 6) $display("  %0t flash: %0s violated", $realtime, what);
    end endtask
    always @(mosi) t_mosi = $realtime;
    always @(cs_n) begin t_cs = $realtime; bits = 0; if (cs_n) miso <= #10 1'bz; end
    always @(posedge clk) if (!cs_n) begin
        check($realtime - t_edge >= 15, "clock low 15 ns");
        check($realtime - t_mosi >= 5 && $realtime - t_cs >= 10, "data or select setup");
        t_edge = $realtime;
        if (bits < 32) cmd = {cmd[30:0], mosi};
        bits = bits + 1;
        if (bits == 32) begin check(cmd[31:24] == 8'h03, "command 03h"); at = cmd[23:0]; end
    end
    always @(negedge clk) if (!cs_n) begin
        check($realtime - t_edge >= 15, "clock high 15 ns");
        t_edge = $realtime;
        if (bits >= 32) begin
            miso <= 1'bx;
            miso <= #10 mem[at[15:0]][7 - bits % 8];
            if (bits % 8 == 7) at <= #11 at + 1;
        end
    end
endmodule
