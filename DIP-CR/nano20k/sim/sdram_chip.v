// Model of the SDRAM in the GW2AR-18: 2048 rows x 256 columns x 4 banks x 32 bits.
// Checks the times of the EM638325-6 datasheet. Only what sdram.v uses: single
// writes, reads of 8 words, CAS latency 2, automatic precharge.
`timescale 1ns/1ps
module sdram_chip #(
    parameter real TINIT = 200000, TAC = 6.0, TOH = 2.5, TLZ = 1.0, DELAY = 0,   // DELAY: of the way back
    parameter STORE = 1                 // 0: only check and report, saves memory
) (
    input wire clk, ras_n, cas_n, we_n, input wire [1:0] ba, input wire [10:0] a, input wire [3:0] dqm,
    inout wire [31:0] dq
);
    integer errors = 0;
    task bad(input [8*40:1] what); begin
        errors = errors + 1; if (errors < 8) $display("  %0t SDRAM: %0s", $realtime, what); end endtask
    reg [7:0] m0 [0:(STORE ? 2097151 : 0)], m1 [0:(STORE ? 2097151 : 0)], m2 [0:(STORE ? 2097151 : 0)], m3 [0:(STORE ? 2097151 : 0)];

    // Every write, for the testbench
    event wrote; reg [22:0] w_addr; reg [7:0] w_data; integer writes = 0, reads = 0, refreshes = 0;

    // Setup 1.5 ns, hold 1 ns, clock at least 2.5 ns high and low
    realtime t_in = 0, t_clk = 0, t_fall = 0;
    always @(ras_n or cas_n or we_n or ba or a or dqm) begin
        t_in = $realtime; if (t_clk > 0 && $realtime - t_clk < 1.0) bad("hold time"); end
    realtime t_dq = 0; reg w_now = 0;
    always @(dq) begin t_dq = $realtime; if (w_now && $realtime - t_clk < 1.0) bad("data hold time"); end
    always @(negedge clk) begin if ($realtime - t_clk < 2.5) bad("clock high"); t_fall = $realtime; end

    reg [3:0]  open = 0; reg [10:0] row [0:3];
    realtime   t_act [0:3], t_free [0:3];  // last activate; from when on the bank can be activated
    realtime   t_ref = 0, t_all = 0;       // last refresh; from when on any command may come
    reg        mode_ok = 0, pre_ok = 0; integer first = 0, i, n;
    initial for (i = 0; i < 4; i = i + 1) begin t_act[i] = 0; t_free[i] = 0; end

    reg [31:0] out = 0; reg drive = 0;
    assign dq = drive ? out : 32'bz;
    reg [20:0] r_at; integer r_left = 0, r_wait = 0; reg r_last = 0; reg [31:0] w; reg [1:0] l;

    always @(posedge clk) begin
        if ($realtime - t_in < 1.5) bad("setup time");
        if ($realtime - t_fall < 2.5) bad("clock low");
        if (t_clk > 0 && $realtime - t_clk < 10) bad("clock too fast for CAS latency 2");
        t_clk = $realtime; w_now = 0;

        // The next word of a read. Unknown until tAC, and again from tOH on
        if (r_last) begin drive <= #(TAC + DELAY) 0; out <= #(TOH + DELAY) 32'bx; r_last = 0; end
        if (r_wait != 0) r_wait = r_wait - 1;
        else if (r_left != 0) begin
            w = STORE ? {m3[r_at], m2[r_at], m1[r_at], m0[r_at]} : 32'd0;
            drive <= #(TLZ + DELAY) 1; out <= #((r_left == 8 ? TLZ : TOH) + DELAY) 32'bx; out <= #(TAC + DELAY) w;
            r_at[2:0] = r_at[2:0] + 1; r_left = r_left - 1; r_last = (r_left == 0); reads = reads + 1;
        end

        if (^{ras_n, cas_n, we_n} === 1'bx) bad("unknown command");
        else if ({ras_n, cas_n, we_n} != 3'b111) begin
            if ($realtime < TINIT) bad("command before 200 us");
            if ($realtime < t_all - 0.01) bad("command too soon after refresh or mode");
            if (mode_ok && $realtime - t_ref > 15625 && {ras_n, cas_n, we_n} != 3'b001) bad("refresh too late");
        end
        case ({ras_n, cas_n, we_n})
            3'b010: begin if (!a[10]) bad("precharge of one bank: not expected");
                open = 0; pre_ok = 1; t_all = $realtime + 18; end
            3'b001: begin
                if (!pre_ok) bad("refresh before precharge");
                for (n = 0; n < 4; n = n + 1) if ($realtime < t_free[n] - 0.01) bad("refresh: bank not ready");
                if (open != 0) bad("refresh with an open bank");
                first = first + 1; refreshes = refreshes + 1; t_ref = $realtime; t_all = $realtime + 60; end
            3'b000: begin
                if (first < 2) bad("mode set before two refreshes");
                if ({ba, a} !== 13'b00_0_1_00_010_0_011) bad("wrong mode"); mode_ok = 1; t_all = $realtime + 20; end
            3'b011: begin
                if (!mode_ok) bad("activate before mode"); if (^{ba, a} === 1'bx) bad("unknown row");
                if (open[ba]) bad("bank is already open");
                if ($realtime < t_free[ba] - 0.01) bad("activate too soon (tRP)");
                if (t_act[ba] > 0 && $realtime - t_act[ba] < 59.99) bad("activate too soon (tRC)");
                open[ba] = 1; row[ba] = a; t_act[ba] = $realtime; end
            3'b101, 3'b100: begin
                if (!open[ba]) bad("read or write without an open row");
                if ($realtime - t_act[ba] < 17.99) bad("read or write too soon (tRCD)");
                if (!a[10] || a[9:8] != 0 || ^a === 1'bx) bad("wrong column");
                open[ba] = 0;
                if (we_n) begin
                    if (r_left != 0) bad("read during a read"); if (a[2:0] != 0) bad("read not at a multiple of 8");
                    r_at = {row[ba], ba, a[7:0]}; r_left = 8; r_wait = 0;
                    t_free[ba] = $realtime + 8 * 18.51 + 18;
                    if (dqm !== 0) bad("read with DQM");
                end else begin
                    w_now = 1; writes = writes + 1;
                    if ($realtime - t_dq < 1.5) bad("data setup time"); if (r_left != 0 || drive) bad("write during a read");
                    t_free[ba] = $realtime + 2 * 18.51 + 18;
                    n = 0; for (i = 0; i < 4; i = i + 1) if (!dqm[i]) begin n = n + 1; l = i; end
                    if (n != 1 || ^dqm === 1'bx) bad("write not of one byte");
                    w_addr = {row[ba], ba, a[7:0], l}; w_data = dq >> (8 * l); if (^w_data === 1'bx) bad("write of unknown data");
                    if (STORE) case (l) 0: m0[w_addr[22:2]] = w_data; 1: m1[w_addr[22:2]] = w_data;
                                        2: m2[w_addr[22:2]] = w_data; 3: m3[w_addr[22:2]] = w_data; endcase
                    -> wrote;
                end end
            default: ;
        endcase
    end
endmodule
