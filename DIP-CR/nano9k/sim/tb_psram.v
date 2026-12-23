// Simulation of the DMA engine with both PSRAM chips. Run with run_psram.sh
`timescale 1ns/1ps
module tb_psram;
    parameter real D_OUT = 5, D_IN = 4, TCKD = 5, SKEW = 0;     // delays of the FPGA pins and PSRAM
    parameter DEAD = 0, SEED = 1, RUNS = 60;
    reg clk = 0; always #5.2085 clk = ~clk;
    integer errors = 0, seed = SEED, i, k, n, dir; realtime t0;
    task bad(input [8*40:1] s); begin errors = errors + 1; if (errors < 8) $display("  %0t %0s", $realtime, s); end endtask

    reg res_n = 1, wr = 0; reg [2:0] a = 0; reg [7:0] d = 0; wire [7:0] q;
    wire [12:0] ra; wire [7:0] rd, q1, q2; wire we1, we2;
    wire f_res, f_ck, f_ckn, f_oe, f_rwoe; wire [1:0] f_cs; wire [7:0] f_dq;
    reg p_res = 0, p_ck = 0, p_ckn = 1, p_oe = 0, p_rwoe = 0; reg [1:0] p_cs = 3; reg [7:0] p_dq = 0;
    always @* p_res <= #(D_OUT) f_res; always @* p_ck <= #(D_OUT) f_ck; always @* p_ckn <= #(D_OUT) f_ckn;
    always @* p_oe <= #(D_OUT) f_oe;   always @* p_rwoe <= #(D_OUT) f_rwoe; always @* p_cs <= #(D_OUT) f_cs;
    always @* p_dq <= #(D_OUT) f_dq;
    wire [15:0] dq = p_oe ? {p_dq, p_dq} : 16'bz; wire [1:0] rwds = p_rwoe ? 2'b00 : 2'bz;
    reg [15:0] dq_i; reg [1:0] rw_i;
    always @* dq_i <= #(D_IN) dq; always @* rw_i <= #(D_IN) rwds;
    psram_dma #(.INIT_CLOCKS(20000)) dut (.clk(clk), .res_n(res_n), .wr(wr), .a(a), .d(d), .q(q),
        .ram_a(ra), .ram_d(rd), .ram1_we(we1), .ram2_we(we2), .ram1_q(q1), .ram2_q(q2),
        .ps_res_n(f_res), .ps_ck(f_ck), .ps_ck_n(f_ckn), .ps_cs_n(f_cs), .ps_dq_o(f_dq), .ps_dq_oe(f_oe),
        .ps_rwds_oe(f_rwoe), .ps_dq_i(dq_i), .ps_rwds_i(rw_i));
    block_ram b1 (.clk_a(clk), .en_a(1'b0), .we_a(1'b0), .addr_a(13'd0), .d_a(8'd0), .q_a(),
        .clk_b(clk), .en_b(1'b1), .we_b(we1), .addr_b(ra), .d_b(rd), .q_b(q1));
    block_ram b2 (.clk_a(clk), .en_a(1'b0), .we_a(1'b0), .addr_a(13'd0), .d_a(8'd0), .q_a(),
        .clk_b(clk), .en_b(1'b1), .we_b(we2), .addr_b(ra), .d_b(rd), .q_b(q2));
    psram #(.TCKD(TCKD), .SKEW(SKEW), .DEAD(DEAD), .TVCS(150000)) c0 (.res_n(p_res), .ck(p_ck), .ck_n(p_ckn), .cs_n(p_cs[0]), .dq(dq[7:0]), .rwds(rwds[0]));
    psram #(.TCKD(TCKD), .SKEW(SKEW), .DEAD(DEAD), .TVCS(150000)) c1 (.res_n(p_res), .ck(p_ck), .ck_n(p_ckn), .cs_n(p_cs[1]), .dq(dq[15:8]), .rwds(rwds[1]));

    task set(input [2:0] r, input [7:0] v); begin @(negedge clk) a = r; d = v; wr = 1; @(negedge clk) wr = 0; end endtask
    task get(input [2:0] r); begin @(negedge clk) a = r; repeat (2) @(negedge clk); end endtask
    // An independent picture: what must be in both memories
    reg [7:0] wb [0:16383]; reg [7:0] wp [0:8388607];
    task run(input [13:0] m, input [22:0] p, input integer len, input to); begin
        set(0, m[7:0]); set(1, {1'b0, m[13], !m[13], m[12:8]});
        set(2, p[7:0]); set(3, p[15:8]); set(4, {1'b0, p[22:16]}); set(5, len[7:0]); set(6, {2'b00, len[13:8]});
        go(m, p, len, to); end endtask
    task go(input [13:0] m, input [22:0] p, input integer len, input to); reg [13:0] mm; reg [22:0] pp; begin
        set(7, {6'd0, to, 1'b1}); t0 = $realtime;
        get(7); while (q[7]) @(negedge clk);
        if (q !== {2'b00, 1'b1, 3'd0, to, 1'b0}) bad("wrong status");
        for (k = 0; k < len; k = k + 1) begin mm = m + k; pp = p + k;
            if (to) wp[pp] = wb[mm]; else wb[mm] = wp[pp]; end
        if (to) for (k = 0; k < len; k = k + 1) begin pp = p + k;      // at the right place in the right chip?
            if ((pp[22] ? c1.mem[pp[21:0]] : c0.mem[pp[21:0]]) !== wp[pp]) bad("PSRAM: wrong data"); end
        mm = m + len; pp = p + len;
        get(0); if (q !== mm[7:0]) bad("MADDR low"); get(1); if (q !== {1'b0, mm[13], !mm[13], mm[12:8]}) bad("MADDR high");
        get(2); if (q !== pp[7:0]) bad("PADDR low"); get(4); if (q !== {1'b0, pp[22:16]}) bad("PADDR high");
    end endtask
    task compare; begin
        for (k = 0; k < 16384; k = k + 1) if ((k[13] ? b2.mem[k[12:0]] : b1.mem[k[12:0]]) !== wb[k]) bad("block RAM: wrong data");
    end endtask
    reg [13:0] m; reg [22:0] p; reg [22:0] last [0:3]; integer lens [0:3];
    initial begin
        for (i = 0; i < 16384; i = i + 1) begin wb[i] = $random(seed); if (i[13]) b2.mem[i[12:0]] = wb[i]; else b1.mem[i[12:0]] = wb[i]; end
        if (DEAD) begin
            set(5, 128); set(6, 0); set(7, 1); get(7); while (q[7]) @(negedge clk);
            if (!q[6]) bad("no error without PSRAM"); set(7, 3); get(7); if (q[6]) bad("error not cleared");
        end else begin
            run(14'h0000, 23'h000000, 16384, 1);        // both blocks, as one piece
            $display("  16384 bytes to the PSRAM: %0.0f us", ($realtime - t0) / 1000);
            for (i = 0; i < 8192; i = i + 1) begin b1.mem[i] = 0; wb[i] = 0; end
            run(14'h0000, 23'h000000, 8192, 0); compare;
            $display("  8192 bytes back: %0.0f us", ($realtime - t0) / 1000);
            for (i = 0; i < RUNS && errors == 0; i = i + 1) begin
                m = $random(seed); m[0] = 0; p = $random(seed); p[0] = 0; n = 2 + 2 * ($random(seed) & 127);
                if (i % 8 == 1) p = 23'h400000 - (n & 14'h3FC) / 2;      // across both chips
                if (i % 8 == 2) p = 23'h7FFFFC;                         // over the end
                if (i % 8 == 3) m = 14'h1FFC;                           // block 1 to block 2
                if (i % 8 == 4) m = 14'h3FFC;                           // block 2 to block 1
                if (i % 8 == 5) n = 2;
                run(m, p, n, 1); go(m + n, p + n, n, 1);                // two pieces in a row
                m = $random(seed); m[0] = 0; run(m, p, n, 0); go(m + n, p + n, n, 0); compare;
            end
            // Registers cannot be changed while busy; reset of the CPU ends the transfer
            run(14'h0000, 23'h123456, 8192, 1);
            set(7, 1); set(2, 8'hAA); set(5, 2); set(7, 3); get(5); if (q !== 8'h00) bad("LEN changed while busy");
            #50000 res_n = 0; #5000 res_n = 1; #3000 get(7); if (q[7]) bad("reset does not end the transfer");
        end
        errors = errors + c0.errors + c1.errors;
        $display("%0s: %0d errors, %0d and %0d bytes read", errors ? "FAIL" : "PASS", errors, c0.reads, c1.reads); $finish;
    end
    initial #60000000 begin $display("FAIL: does not end"); $finish; end
endmodule
