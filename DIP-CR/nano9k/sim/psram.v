// Simulation models: one PSRAM chip (HyperBus, 4 MB) that checks its timing, and
// Gowin's IDDR
`timescale 1ns/1ps
module psram #(
    parameter real TCKD = 5,            // CK to data, 1 to 7 ns
    parameter real SKEW = 0,            // data later than RWDS, -0.8 to 0.8 ns
    parameter TVCS = 150000,            // ns after reset until the first access
    parameter DEAD = 0
) (input res_n, ck, ck_n, cs_n, inout [7:0] dq, inout rwds);
    reg [7:0] mem [0:4194303];
    reg [7:0] dq_o = 0; reg dq_en = 0, rw_o = 0, rw_en = 0;
    assign dq = dq_en ? dq_o : 8'bz; assign rwds = rw_en ? rw_o : 1'bz;
    integer errors = 0, e = 0, first = 0, reads = 0, writes = 0, lat;
    reg [47:0] ca; reg [15:0] cr0 = 16'h8F1F, v; reg [21:0] ad; reg isreg;
    realtime t_res = -1, t_low = 0, t_high = 0, t_ck = 0, t_dq = 0, t_rw = 0;
    reg wants = 0;                      // the last CK edge took data
    task check(input good, input [8*32:1] what); if (!good) begin
        errors = errors + 1; if (errors < 6) $display("  %0t PSRAM: %0s", $realtime, what); end endtask

    always @(posedge res_n) t_res = $realtime;
    always @(dq) begin t_dq = $realtime; if (!cs_n && !dq_en && t_ck > t_low) check($realtime - t_ck >= 1 || !wants, "tIH, data"); end
    always @(rwds) t_rw = $realtime;
    always @(negedge cs_n) if (!DEAD) begin
        check(res_n && t_res > 0 && $realtime - t_res >= TVCS, "tVCS: too early");
        check($realtime - t_high >= 10, "tCSHI"); check(ck === 0 && ck_n === 1, "CK not idle");
        t_low = $realtime; e = 0; wants = 0;
        rw_en <= #12 1; rw_o <= #12 1;  // fixed double latency
    end
    always @(posedge cs_n) begin
        if (t_low > 0 && !DEAD) begin
            check($realtime - t_low <= 4000, "tCSM: CS low too long");
            check(ck === 0, "CS rises while CK is high"); check(e % 2 == 0, "half a word");
            check(e > 6, "no data");
        end
        t_high = $realtime; dq_en <= #7 0; rw_en <= #7 0; wants = 0;
    end
    always @(ck) if (!cs_n && !DEAD) begin
        #0.01 check(ck_n === !ck, "CK_N is not the inverse"); #0;
        check($realtime - t_ck >= 5, "CK too fast"); t_ck = $realtime;
        if (e == 0) check($realtime - t_low >= 3, "tCSS");
        wants = 0;
        if (e < 6) begin
            check(ck === (e % 2 == 0), "wrong edge");
            check($realtime - t_dq >= 1 && ^dq !== 1'bx, "tIS, command"); wants = 1;
            ca = {ca[39:0], dq}; e = e + 1;
            if (e == 6) begin
                isreg = ca[46]; ad = {ca[34:16], ca[2:0]} << 1;
                case (cr0[7:4]) 4'hE: lat = 3; 4'hF: lat = 4; 4'h0: lat = 5; 4'h1: lat = 6; default: lat = 99; endcase
                first = isreg ? 6 : 2 * (2 + (cr0[3] ? 2 * lat : lat));
                check(ca[45], "not a linear burst"); check(ca[15:3] == 0, "reserved bits");
                if (ca[47]) begin check(!isreg, "register read"); rw_o <= #(TCKD) 0; end
                else rw_en <= #(TCKD) 0;
            end
        end else begin
            if (ca[47]) begin
                if (e == 7) check(dq === 8'bz, "bus not released");
                if (e >= first) begin
                    dq_en <= #(TCKD + SKEW) 1; dq_o <= #(TCKD + SKEW) mem[ad];
                    rw_o <= #(TCKD) (e % 2 == 0); ad = ad + 1; reads = reads + 1;
                end
            end else if (e >= first) begin
                check($realtime - t_dq >= 1 && ^dq !== 1'bx, "tIS, data"); wants = 1;
                v = {v[7:0], dq};
                if (isreg) begin
                    if (e == 7) begin check(ca == 48'h600001000000, "wrong register"); cr0 = v; end
                    check(e < 8, "register: too much data");
                end else begin
                    check(rwds === 0 && $realtime - t_rw >= 1, "RWDS not 0");
                    if (e > first) check(ad[9:0] != 0, "write crosses a row");
                    mem[ad] = dq; ad = ad + 1; writes = writes + 1;
                end
            end
            e = e + 1;
        end
    end
endmodule

module IDDR (input CLK, D, output reg Q0 = 0, Q1 = 0);
    reg a = 0, b = 0;
`ifdef SLEEP
    wire c = CLK & (D !== 1'bz);        // faster to simulate: does nothing while no chip drives the pin
`else
    wire c = CLK;
`endif
    always @(posedge c) begin a <= D; Q0 <= a; Q1 <= b; end
    always @(negedge c) b <= D;
endmodule
