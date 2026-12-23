// Simulation of the text display. Decodes the HDMI words like a monitor does,
// and writes the pictures as numbers. run_video.py checks them.
`timescale 1ns/1ps
module tb_video;
    reg clk = 0, pclk = 0;
    always #5.208 clk = ~clk;
    always #19.841 pclk = ~pclk;

    reg        res_n = 0, wr = 0; reg [2:0] a = 0; reg [7:0] d = 0; wire [7:0] q;
    wire [12:0] ram_a; wire [7:0] ram_q; wire [9:0] t0, t1, t2;
    text_display dut (.clk(clk), .res_n(res_n), .wr(wr), .a(a), .d(d), .q(q), .pclk(pclk),
        .ram_a(ram_a), .ram_q(ram_q), .tmds0(t0), .tmds1(t1), .tmds2(t2));
    block_ram ram (.clk_a(clk), .en_a(1'b0), .we_a(1'b0), .addr_a(13'd0), .d_a(8'd0), .q_a(),
        .clk_b(pclk), .en_b(1'b1), .we_b(1'b0), .addr_b(ram_a), .d_b(8'd0), .q_b(ram_q));

    task set(input [2:0] r, input [7:0] v); begin
        @(negedge clk) a = r; d = v; wr = 1; @(negedge clk) wr = 0; end endtask

    // ---- Monitor ----
    function [7:0] dec(input [9:0] w); reg [7:0] m; integer k; begin
        m = w[9] ? ~w[7:0] : w[7:0]; dec[0] = m[0];
        for (k = 1; k < 8; k = k + 1) dec[k] = w[8] ? m[k] ^ m[k - 1] : ~(m[k] ^ m[k - 1]);
    end endfunction
    function ctl(input [9:0] w); ctl = (w == 10'h354 || w == 10'h0AB || w == 10'h154 || w == 10'h2AB); endfunction
    integer errors = 0, f = 0, n = -1, px = 0, py = 0, hs_n = 0, line_n = 0, vs_n = 0, lines = 0, bal0 = 0, bal1 = 0, bal2 = 0, k;
    reg hs = 1, vs = 1, was = 0, h, v; reg [8*200:1] name; reg stop = 0;
    task bad(input [8*40:1] s); begin errors = errors + 1; if (errors < 10) $display("ERROR %0t %0s", $realtime, s); end endtask
    always @(negedge pclk) if (res_n && !stop) begin
        if (ctl(t0)) begin
            if (n >= 0 && (!ctl(t1) || !ctl(t2))) bad("channels do not agree");
            v = (t0 == 10'h154 || t0 == 10'h2AB); h = (t0 == 10'h0AB || t0 == 10'h2AB);
            if (was) begin if (n >= 0 && px != 640) bad("line is not 640 pixels"); px = 0; py = py + 1; end
            was = 0; bal0 = 0; bal1 = 0; bal2 = 0;
            if (!h) hs_n = hs_n + 1;
            if (h && !hs) begin if (n >= 0 && hs_n != 96) bad("hsync is not 96"); hs_n = 0; end
            if (!h && hs) begin
                if (n >= 0 && line_n != 800) bad("line is not 800 clocks");
                line_n = 0; lines = lines + 1; if (!v) vs_n = vs_n + 1;
            end
            if (v && !vs) begin if (n >= 0 && vs_n != 2) bad("vsync is not 2 lines"); vs_n = 0; end
            if (!v && vs) begin
                if (n >= 0 && lines != 525) bad("picture is not 525 lines");
                if (n >= 0 && py != 480) bad("picture is not 480 visible lines");
                lines = 0; py = 0; n = n + 1;
                if (f != 0) $fclose(f);
                $sformat(name, "picture%0d.txt", n); f = $fopen(name, "w");
            end
            hs = h; vs = v;
        end else begin
            was = 1; px = px + 1;
            if (n >= 0) $fwrite(f, "%h%h%h\n", dec(t2), dec(t1), dec(t0));
            for (k = 0; k < 10; k = k + 1) begin
                bal0 = bal0 + (t0[k] ? 1 : -1); bal1 = bal1 + (t1[k] ? 1 : -1); bal2 = bal2 + (t2[k] ? 1 : -1);
            end
            if (bal0 > 10 || bal0 < -10 || bal1 > 10 || bal1 < -10 || bal2 > 10 || bal2 < -10) bad("ones and zeros not balanced");
        end
        line_n = line_n + 1;
    end
    integer i, p; reg [5:0] c0;
    initial begin
        $readmemh("screen.hex", ram.mem);
        repeat (4) @(negedge clk); res_n = 1;
        a = 0; repeat (2) @(negedge clk); if (q !== 1) bad("VCTRL after reset");
        // Picture 0: as after a reset. Changes made just after vsync count for the next one
        wait (n == 1);
        // Picture 1: line cursor at 79,29, scrolled by 7, changed font
        set(0, 8'h03); set(1, 79); set(2, 29); set(3, 7);
        set(4, 8'h41); set(5, 0); for (i = 0; i < 18; i = i + 1) set(6, 8'h81 + i);
        a = 4; repeat (2) @(negedge clk); if (q !== 8'h42) bad("FCHAR does not count");
        a = 5; repeat (2) @(negedge clk); if (q !== 2) bad("FLINE does not count");
        a = 7; repeat (2) @(negedge clk); c0 = q[5:0];
        wait (n == 2);
        a = 7; repeat (2) @(negedge clk); if (q[5:0] !== c0 + 6'd1 || !q[7]) bad("VSTAT");
        // Picture 2: block cursor at 0,0, scrolled by 29
        set(0, 8'h0B); set(1, 0); set(2, 0); set(3, 29);
        wait (n == 3);
        // Picture 3: switched off
        set(0, 8'h00); wait (n == 4); stop = 1; $fclose(f);
        $display("%0d errors in the signal", errors); $finish;
    end
endmodule
