// Simulation of the whole 20K design with a model of its SDRAM. Run with ./run.sh
// The CPU here is only a source of bus cycles; nano9k/sim/tb.v has the real timing.
`timescale 1ns/1ps
module rPLL #(parameter FCLKIN = "", DEVICE = "", IDIV_SEL = 0, FBDIV_SEL = 0, ODIV_SEL = 0) (
    input CLKIN, CLKFB, RESET, RESET_P, input [5:0] FBDSEL, IDSEL, ODSEL, input [3:0] PSDA, DUTYDA, FDLY,
    output CLKOUT, CLKOUTP, CLKOUTD, CLKOUTD3, output reg LOCK);
    reg c = 0; realtime t = 0, p = 0; assign CLKOUT = c;    // unstable until locked
    always @(posedge CLKIN) begin p = $realtime - t; t = $realtime; end
    initial begin LOCK = 0; repeat (400) #3.1 c = ~c; #1 forever begin c = 1; LOCK = ($realtime > 3000);
        #(p * (IDIV_SEL + 1) / (FBDIV_SEL + 1) / 2) c = 0; #(p * (IDIV_SEL + 1) / (FBDIV_SEL + 1) / 2); end end
endmodule
module ELVDS_OBUF (input I, output O, OB); assign O = I, OB = !I; endmodule

module tb;
    // Pin delays: SDRAM clock, other SDRAM outputs, inputs. SAG: SDRAM slower than its datasheet
    parameter real D_CLK = 5.5, D_OUT = 5.5, D_IN = 3.5, SLOWER = 0;
    parameter WRITES = 6000, SEED = 1, LOAD = 75;  // LOAD: MB/s that the video reads
    parameter real CYCLE = 62.5;                   // 16 MHz
    integer errors = 0;
    task fail(input [8*48:1] what); begin errors = errors + 1; if (errors < 10) $display("  %0t %0s", $realtime, what); end endtask

    reg clk27 = 0; always #18.518 clk27 = ~clk27;
    reg [7:0] mux = 8'hFF, d = 0; reg hi_n = 1, rwb = 1, cs_n = 1, res_n = 0, d_on = 0;
    wire [7:0] cpu_d = d_on ? d : 8'bz;
    wire f_clk, f_cke, f_cs, f_ras, f_cas, f_we; wire [1:0] f_ba; wire [10:0] f_a; wire [3:0] f_dqm; wire [31:0] f_dq;
    nano20k_top dut (.clk27(clk27), .mux_a(mux), .mux_hi_oe_n(hi_n), .cpu_d(cpu_d), .cpu_rwb(rwb), .av_cs_n(cs_n),
        .cpu_res_n(res_n), .cpu_irq_n(), .usb_dp(), .usb_dm(), .tmds_clk_p(), .tmds_clk_n(), .tmds_d_p(), .tmds_d_n(),
        .i2s_bclk(), .i2s_lrck(), .i2s_din(), .amp_en(),
        .O_sdram_clk(f_clk), .O_sdram_cke(f_cke), .O_sdram_cs_n(f_cs), .O_sdram_ras_n(f_ras), .O_sdram_cas_n(f_cas),
        .O_sdram_wen_n(f_we), .O_sdram_ba(f_ba), .O_sdram_addr(f_a), .O_sdram_dqm(f_dqm), .IO_sdram_dq(f_dq));

    // ---- SDRAM behind the pin delays ----
    reg s_clk = 0, s_ras = 1, s_cas = 1, s_we = 1, s_oe = 0; reg [1:0] s_ba = 0; reg [10:0] s_a = 0; reg [3:0] s_dqm = 15; reg [31:0] s_d = 0;
    always @* s_clk <= #(D_CLK) f_clk;
    always @* {s_ras, s_cas, s_we, s_ba, s_a, s_dqm} <= #(D_OUT) {f_ras, f_cas, f_we, f_ba, f_a, f_dqm};
    always @* {s_oe, s_d} <= #(D_OUT) {dut.sd_d_oe, dut.sd_d_out};
    wire [31:0] s_dq = s_oe ? s_d : 32'bz;
    sdram_chip #(.TAC(6.0 + SLOWER), .DELAY(D_IN)) chip (s_clk, s_ras, s_cas, s_we, s_ba, s_a, s_dqm, s_dq);
    assign f_dq = chip.drive ? s_dq : 32'bz;
    always @(posedge chip.drive) if (s_oe) fail("both drive the SDRAM data lines");
    always @(posedge s_oe) if (chip.drive) fail("both drive the SDRAM data lines");

    // ---- CPU cycles, as they look at the pins of the 20K ----
    reg [30:0] want [0:65535]; integer put = 0, got = 0;    // the SDRAM must get all writes, in this order
    reg [7:0] shadow [0:8388607]; reg dropping = 0; reg [7:0] q; realtime tt;
    task cycle(input [23:0] a, input rd, input [7:0] v, input slow); begin
        tt = $realtime; hi_n = 0; #10 mux = a[15:8]; d = a[23:16]; d_on = 1; rwb = rd; #20 hi_n = 1;
        #10 mux = a[7:0]; if (rd) begin d_on = 0; d = 8'hxx; end else d <= #4 v;
        cs_n = !(a[23] ? !rd : a[23:8] == 16'h00DE); #(slow ? 125 : 20.8) q = cpu_d;
        if (a[23] && !rd) begin
            if (!dropping) begin want[put % 65536] = {a[22:0], v}; put = put + 1; shadow[a[22:0]] = v; end end
        cs_n = 1; d <= #2 8'hxx; mux <= #1 8'hFF; d_on <= #2 0;
        #0.01 #(slow ? 20 : CYCLE - ($realtime - tt)); end endtask
    task rd8(input [23:0] a); cycle(a, 1, 0, 1); endtask
    task wr8(input [23:0] a, input [7:0] v); cycle(a, 0, v, !a[23]); endtask
    always @(chip.wrote) begin
        if (!dropping && (got >= put || {chip.w_addr, chip.w_data} !== want[got % 65536])) fail("SDRAM: wrong write, or in the wrong order");
        got = got + 1; end

    // ---- The video side: reads 32 bytes at a time, at the wanted speed ----
    reg r_valid = 0; reg [22:5] r_addr = 0; integer load = LOAD, words = 0, w_n = 0, r_bad = 0; reg r_check = 0; reg [31:0] r_buf [0:7];
    initial begin force dut.memory.rd_valid = r_valid; force dut.memory.rd_addr = r_addr; end
    always @(posedge dut.clk) if (dut.memory.rd_ready) begin
        r_buf[w_n % 8] = dut.memory.rd_data; w_n = w_n + 1; words = words + 1;
        if (^dut.memory.rd_data === 1'bx && r_check) r_bad = r_bad + 1; end
    task burst(input [22:5] a); begin
        @(negedge dut.clk) r_addr = a; r_valid = 1; w_n = 0; @(posedge dut.memory.rd_taken) @(negedge dut.clk) r_valid = 0; end endtask
    reg video = 0; integer line = 0; realtime t_next = 0;
    always begin
        wait (video && load != 0); t_next = $realtime + 32000.0 / load;
        burst(line); line = (line + 1) % 262144; if ($realtime < t_next) #(t_next - $realtime); end

    integer i, j, k, seed, most = 0, s_max; reg [22:0] a; reg [7:0] v; realtime t0;
    always @(posedge dut.clk) begin s_max = (dut.memory.in - dut.memory.out) & 1023; if (s_max > most) most = s_max; end
    initial begin
        seed = SEED;
        #20000 res_n = 1;
        // Writes before the SDRAM is ready must wait
        rd8(24'h00DE00); if (q !== 8'h20) fail("wrong ID");
        for (i = 0; i < 300; i = i + 1) begin v = $random(seed); wr8(24'h800000 + i * 27961, v); end
        rd8(24'h00DE01); if (q !== 8'h80) fail("VMEM: does not say waiting");
        if (chip.writes != 0) fail("SDRAM written too early");
        while (q[7] === 1'b1) rd8(24'h00DE01);
        if (q !== 0 || got != 300) fail("writes before the start are lost");

        // Random writes at full speed next to the video: blocks, single bytes, both ends
        video = 1; most = 0; t0 = $realtime;
        for (i = 0; i < WRITES; i = i + 1) begin
            j = $random(seed); a = $random(seed); if (i % 50 == 0) a = 23'h7FFFFF; if (i % 50 == 1) a = 0;
            if (j[7:0] < 40) a[22:12] = 5;
            // The most a 65C816 can do: a 16-bit store, 2 writes in 5 cycles
            for (k = 0; k < 5; k = k + 1)
                if (k > 2) begin v = $random(seed); wr8({1'b1, a}, v); a = a + 1; end
                else if (j[10 + k]) cycle({12'h001, j[11:0]}, 0, 8'h55, 0); // other memory: must change nothing
                else cycle({12'h9AB, j[11:0]}, 1, 0, 0);                    // read from the window: neither
        end
        $display("  %0.1f million writes/s next to %0.0f MB/s of video, up to %0d in the FIFO",
            (put - 300) * 1000.0 / ($realtime - t0), words * 4000.0 / ($realtime - t0), most);
        rd8(24'h00DE01); while (q[7] === 1'b1) rd8(24'h00DE01);
        if (q !== 0) fail("writes were lost"); if (got != put) fail("SDRAM has not got all writes");
        video = 0; #2000;

        // Read back through the video side
        r_check = 1;
        for (i = 0; i < 400; i = i + 1) begin
            j = i * 97 % put; a = want[j][30:8]; a[4:0] = 0; burst(a[22:5]); wait (w_n == 8);
            for (k = 0; k < 32; k = k + 1) if (shadow[a + k] !== 8'hxx && r_buf[k / 4][8 * (k % 4) +: 8] !== shadow[a + k]) fail("wrong data read back");
        end
        r_check = 0;

        // Keep the SDRAM busy with reads until the FIFO overflows
        dropping = 1; load = 100000; video = 1;
        for (i = 0; i < 540; i = i + 1) wr8(24'hC00000 + i, i);
        rd8(24'h00DE01); if (q !== 8'hC0) fail("VMEM: does not say lost");
        load = 0; #1000 rd8(24'h00DE01); while (q[7] === 1'b1) rd8(24'h00DE01);
        if (q !== 8'h40) fail("VMEM: lost is gone too early");
        wr8(24'h00DE01, 0); rd8(24'h00DE01); if (q !== 0) fail("VMEM: lost not cleared");
        if (chip.m3[21'h100000 + 21'd100] !== 8'h93) fail("overflow damaged the first writes");
        wr8(24'hC01234, 8'h77); #500 if (chip.m0[(23'h401234) >> 2] !== 8'h77) fail("no writes after the overflow");

        errors = errors + chip.errors;
        $display("%0s: %0d errors, %0d writes, %0d words read, %0d refreshes", errors ? "FAIL" : "PASS", errors, chip.writes, chip.reads, chip.refreshes);
        $finish;
    end
    initial #20000000 begin $display("FAIL: simulation took too long"); $finish; end
endmodule
