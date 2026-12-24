// Simulation of the 9K bus controller with the CPU, two converters, two SRAMs
// and a small stand-in for the 20K. Run with ./run.sh
`timescale 1ns/1ps
`define ROM dut.block4.mem
module tb;
    parameter MHZ = 6;                  // CPU speed after a reset
    parameter MAX = 6;                  // highest speed the random test may set
    parameter real STEP = 10.417;       // 96 MHz
    parameter real K = 1;               // CPU, converter and SRAM times: 1 = datasheet
    parameter real TAA = 55;                 // SRAM speed
    parameter real D_PHI = 6, D_OUT = 6, D_IN = 4;  // FPGA pin delays
    parameter CYCLES = 12000, SEED = 1;
    parameter IMAGE = 0;                // flash: 0 = empty, 1 = good image, 2 = damaged

    // Speed test: 1 = the chips decide, 2 = wrong block RAM data from speed FLIP on
    parameter SPEEDTEST = 0, FLIP = 99;
    parameter WANT = 16, WANTTIME = 2;  // the results it must show: MHz, SRAMTIME

    integer errors = 0; reg [8*200:1] file;
    reg may_crash = 0, crashed = 0;     // in the speed test, a fault stops the CPU
    task fail(input [8*40:1] what); if (may_crash) crashed = 1; else begin
        errors = errors + 1;
        if (errors < 12) $display("  %0t %0s", $realtime, what);
    end endtask

    // ---- Controller, with pin delays ----
    reg clk = 0; always #(STEP/2) clk = ~clk;
    reg button_n = 1;
    wire f_hi, f_lo, f_phi, f_res, f_oe, f_av, f_via, f_vclk, f_doe;
    wire [7:0] f_dout; wire [5:0] f_a; wire f_nmi; wire [1:0] f_ce; wire [5:0] led;
    reg p_hi = 1, p_lo = 1, phi2 = 0, res_n = 0, oe_n = 1, av_n = 1, via_n = 1, vclk = 0, doe = 0;
    reg [7:0] dout = 0; reg [5:0] ra = 0; reg nmi_n = 1; reg [1:0] ce_n = 3;
    always @* phi2 <= #(D_PHI) f_phi;
    always @* p_hi <= #(D_OUT) f_hi;   always @* p_lo <= #(D_OUT) f_lo;
    always @* res_n <= #(D_OUT) f_res; always @* oe_n <= #(D_OUT) f_oe;
    always @* av_n <= #(D_OUT) f_av;
    always @* via_n <= #(D_OUT) f_via;
    always @* vclk <= #(D_PHI) f_vclk;
    always @* doe <= #(D_OUT) f_doe;   always @* dout <= #(D_OUT + 6) f_dout;   // block RAM and choice
    always @* ce_n <= #(D_OUT) f_ce;
    // MMU lookup, from register to pin (nextpnr: see README)
    always @* ra <= #(D_OUT + 6) f_a;
    // NMI is open drain: down at once, up with a 3.3K resistor
    always @(f_nmi) if (f_nmi) nmi_n <= #(D_OUT) 1'b0; else nmi_n <= #(D_OUT + 150) 1'b1;

    wire [7:0] d, mux;
    reg [7:0] d_i, mux_i; reg rwb_i, vda_i, vp_i;
    reg [15:0] a = 0; reg rwb = 1, vda = 0, vpa = 0, vp_n = 1;
    // An FPGA pin always reads 0 or 1. In the speed test, unknown becomes random;
    // in the other tests it stays unknown, so that it is noticed
    function [7:0] pin(input [7:0] v); integer b;
        for (b = 0; b < 8; b = b + 1) pin[b] = (SPEEDTEST != 0 && v[b] === 1'bx) ? $random : v[b];
    endfunction
    always @* d_i <= #(D_IN) pin(d);  always @* mux_i <= #(D_IN) pin(mux);
    always @* rwb_i <= #(D_IN) pin(rwb);  always @* vda_i <= #(D_IN) pin(vda);
    always @* vp_i <= #(D_IN) pin(vp_n);

    // ---- Text display: only its registers. tb_video.v tests the picture ----
    wire text_wr, dma_wr; wire [2:0] reg_a; wire [7:0] reg_d, text_q, dma_q;
    text_display text (.clk(clk), .res_n(f_res), .wr(text_wr), .a(reg_a), .d(reg_d), .q(text_q),
        .pclk(1'b0), .ram_a(), .ram_q(8'h00), .tmds0(), .tmds1(), .tmds2());

    // ---- DMA engine and PSRAM. tb_psram.v tests them with many delays ----
    parameter NOPSRAM = 0;
    wire [12:0] dma_a; wire [7:0] dma_d, dma_q1, dma_q2; wire dma_we1, dma_we2;
    wire f_pres, f_ck, f_ckn, f_poe, f_rwoe; wire [1:0] f_pcs; wire [7:0] f_pdq;
    reg p_res = 0, p_ck = 0, p_ckn = 1, p_oe = 0, p_rwoe = 0; reg [1:0] p_cs = 3; reg [7:0] p_dq = 0;
    always @* p_res <= #(D_OUT) f_pres; always @* p_ck <= #(D_OUT) f_ck;   always @* p_ckn <= #(D_OUT) f_ckn;
    always @* p_oe <= #(D_OUT) f_poe;   always @* p_rwoe <= #(D_OUT) f_rwoe; always @* p_cs <= #(D_OUT) f_pcs;
    always @* p_dq <= #(D_OUT) f_pdq;
    wire [15:0] pdq = p_oe ? {p_dq, p_dq} : 16'bz; wire [1:0] prw = p_rwoe ? 2'b00 : 2'bz;
    reg [15:0] pdq_i; reg [1:0] prw_i; always @* pdq_i <= #(D_IN) pdq; always @* prw_i <= #(D_IN) prw;
    psram_dma #(.INIT_CLOCKS(2000)) dma (.clk(clk), .res_n(f_res), .wr(dma_wr), .a(reg_a), .d(reg_d), .q(dma_q),
        .ram_a(dma_a), .ram_d(dma_d), .ram1_we(dma_we1), .ram2_we(dma_we2), .ram1_q(dma_q1), .ram2_q(dma_q2),
        .ps_res_n(f_pres), .ps_ck(f_ck), .ps_ck_n(f_ckn), .ps_cs_n(f_pcs), .ps_dq_o(f_pdq), .ps_dq_oe(f_poe),
        .ps_rwds_oe(f_rwoe), .ps_dq_i(pdq_i), .ps_rwds_i(prw_i));
    psram #(.TVCS(15000), .DEAD(NOPSRAM)) ps0 (.res_n(p_res), .ck(p_ck), .ck_n(p_ckn), .cs_n(p_cs[0]), .dq(pdq[7:0]), .rwds(prw[0]));
    psram #(.TVCS(15000), .DEAD(NOPSRAM)) ps1 (.res_n(p_res), .ck(p_ck), .ck_n(p_ckn), .cs_n(p_cs[1]), .dq(pdq[15:8]), .rwds(prw[1]));

    // ---- Second port of block RAM 3, on a clock of its own (25.2 MHz) ----
    reg pclk = 0; always #19.84 pclk = ~pclk;
    reg p_we = 0; reg [12:0] p_a = 0; reg [7:0] p_d = 0; wire [7:0] p_q3;
    reg pdone = 0;
    task port_write(input [12:0] ad, input [7:0] v); begin
        @(negedge pclk) p_a = ad; p_d = v; p_we = 1; @(negedge pclk) p_we = 0; end endtask
    task port_check(input [12:0] ad, input [7:0] v); begin
        @(negedge pclk) p_a = ad; @(negedge pclk)
        if (p_q3 !== v) fail("second port: wrong data"); end endtask

    // ---- Flash chip ----
    wire f_fcs, f_fck, f_mosi, miso;
    reg fcs = 1, fck = 0, mosi = 0, miso_i = 0;
    always @* fcs <= #(D_OUT) f_fcs;   always @* fck <= #(D_OUT) f_fck;
    always @* mosi <= #(D_OUT) f_mosi; always @* miso_i <= #(D_IN) miso;
    spi_flash flash (fcs, fck, mosi, miso);

    bus_controller #(.BOOT_MHZ(MHZ), .RESET_CLOCKS(1000), .WDOG_CLOCKS(4000), .HOLD_BIT(12)) dut (
        .clk(clk), .reset_in_n(button_n), .mux_a(mux_i), .mux_hi_oe_n(f_hi), .mux_lo_oe_n(f_lo),
        .d_in(d_i), .d_out(f_dout), .d_oe(f_doe), .cpu_rwb(rwb_i), .cpu_vda(vda_i), .cpu_vp_n(vp_i), .nmi(f_nmi),
        .cpu_irq_n(1'b1), .cpu_phi2(f_phi), .cpu_res_n(f_res), .ram_a(f_a), .ram_ce_n(f_ce),
        .ram_oe_n(f_oe), .av_cs_n(f_av), .via_cs_n(f_via), .via_phi2(f_vclk), .led(led),
        .text_wr(text_wr), .dma_wr(dma_wr), .reg_a(reg_a), .reg_d(reg_d), .text_q(text_q), .dma_q(dma_q),
        .b1_clk(clk), .b1_en(1'b1), .b1_we(dma_we1), .b1_addr(dma_a), .b1_d(dma_d), .b1_q(dma_q1),
        .b2_clk(clk), .b2_en(1'b1), .b2_we(dma_we2), .b2_addr(dma_a), .b2_d(dma_d), .b2_q(dma_q2),
        .b3_clk(pclk), .b3_en(1'b1), .b3_we(p_we), .b3_addr(p_a), .b3_d(p_d), .b3_q(p_q3),
        .flash_cs_n(f_fcs), .flash_clk(f_fck), .flash_mosi(f_mosi), .flash_miso(miso_i));


    // ---- Address converters ----
    wire dr_hi, dr_lo;
    lvc245 #(K) u_hi (a[15:8], p_hi, mux, dr_hi);
    lvc245 #(K) u_lo (a[7:0],  p_lo, mux, dr_lo);
    assign (weak1, weak0) mux = 8'hFF;
    always @(dr_hi or dr_lo) if (dr_hi && dr_lo && !dut.fast) fail("both converters on");

    // ---- SRAM ----
    wire dr_0, dr_1;
    as6c4008 #(TAA, "SRAM 0", K) ram0 ({ra, a[12:0]}, ce_n[0], oe_n, rwb, d, dr_0);
    as6c4008 #(TAA, "SRAM 1", K) ram1 ({ra, a[12:0]}, ce_n[1], oe_n, rwb, d, dr_1);

    // ---- Address converters for the 20K, on 3.3 V ----
    // The LEDs (510 ohm) and pull-ups on the 20K pull the lines up when both are off
    wire [7:0] mux33; wire dr_hi33, dr_lo33;
    lvc245 #(K, 6.3, 8.5, 7.5) v_hi (a[15:8], p_hi, mux33, dr_hi33);
    lvc245 #(K, 6.3, 8.5, 7.5) v_lo (a[7:0],  p_lo, mux33, dr_lo33);
    assign (weak1, weak0) mux33 = 8'hFF;
    always @(dr_hi33 or dr_lo33) if (dr_hi33 && dr_lo33 && !dut.fast) fail("both 20K converters on");

    // ---- 20K: 256 registers behind cpu_bus.v, which is the real design ----
    parameter real AV_CLK = 9.259;      // 108 MHz, no relation to the 9K's clock
    reg vclk20 = 0; always #(AV_CLK / 2) vclk20 = ~vclk20;
    reg [18:0] v_i; always @* v_i <= #(D_IN) {av_n, p_hi, rwb, d, mux33};
    wire l_start, l_done, l_write, f_vdoe; wire [23:0] l_addr; wire [7:0] l_wdata, f_vdout;
    reg [7:0] av [0:255]; reg [7:0] av_q = 0; reg dr_av = 0; reg [7:0] v_dout = 0;
    cpu_bus av_bus (.clk(vclk20), .mux_a(v_i[7:0]), .mux_hi_oe_n(v_i[17]), .av_cs_n(v_i[18]), .cpu_rwb(v_i[16]),
        .d_in(v_i[15:8]), .d_out(f_vdout), .d_oe(f_vdoe), .start(l_start), .done(l_done), .write(l_write),
        .addr(l_addr), .wdata(l_wdata), .rdata(av_q));
    always @* dr_av <= #(D_OUT) (f_vdoe === 1'b1);  always @* v_dout <= #(D_OUT) f_vdout;
    assign d = dr_av ? v_dout : 8'bz;
    integer av_uses = 0;
    always @(posedge vclk20) begin
        av_q <= av[l_addr[7:0]];
        if (l_done && l_write && !l_addr[23]) av[l_addr[7:0]] <= l_wdata;
        if (l_start) begin
            av_uses = av_uses + 1;
            if (l_addr[23:8] !== 16'h00DE && !(l_addr[23] === 1'b1 && l_write) && !may_crash) fail("20K: wrong address");
        end
    end
    // The video memory, also the real design. Every write of the CPU to $800000-FFFFFF
    // must reach the SDRAM, once and in order. Nothing else may
    wire f_sc, f_sras, f_scas, f_swe, f_soe, v_waiting, v_lost; wire [1:0] f_sba; wire [10:0] f_sa; wire [3:0] f_sdqm; wire [31:0] f_sd;
    reg s_clk = 0, s_ras = 1, s_cas = 1, s_we = 1, s_oe = 0; reg [1:0] s_ba = 0; reg [10:0] s_a = 0; reg [3:0] s_dqm = 15; reg [31:0] s_d = 0;
    video_memory #(.INIT_CLOCKS(2000)) vmem (.clk(vclk20), .clk_ok(1'b1),
        .push(l_done && l_write && l_addr[23]), .push_addr(l_addr[22:0]), .push_data(l_wdata),
        .waiting(v_waiting), .lost(v_lost), .clear_lost(1'b0),
        .rd_valid(1'b0), .rd_addr(18'd0), .rd_taken(), .rd_ready(), .rd_data(),
        .sd_clk(f_sc), .sd_ras_n(f_sras), .sd_cas_n(f_scas), .sd_we_n(f_swe), .sd_ba(f_sba), .sd_a(f_sa),
        .sd_dqm(f_sdqm), .sd_d_out(f_sd), .sd_d_oe(f_soe), .sd_d_in(32'd0));
    always @* s_clk <= #(D_PHI) f_sc;
    always @* {s_ras, s_cas, s_we, s_ba, s_a, s_dqm} <= #(D_OUT) {f_sras, f_scas, f_swe, f_sba, f_sa, f_sdqm};
    always @* {s_oe, s_d} <= #(D_OUT) {f_soe, f_sd};
    wire [31:0] s_dq = s_oe ? s_d : 32'bz;
    sdram_chip #(.TINIT(2000 * AV_CLK), .STORE(0)) sdram (s_clk, s_ras, s_cas, s_we, s_ba, s_a, s_dqm, s_dq);
    reg [30:0] vq [0:1023]; integer v_put = 0, v_got = 0; reg v_off = 0;    // off: the CPU has crashed on purpose
    always @(posedge may_crash) v_off = 1;
    always @(sdram.wrote) begin
        if (!v_off && (v_got >= v_put || {sdram.w_addr, sdram.w_data} !== vq[v_got % 1024])) fail("video memory: wrong write");
        v_got = v_got + 1;
    end

    // Bank and A8-A15 must be right in every cycle, also in those for other chips
    // The reference is what the CPU shows when the converter is switched off
    reg [16:0] highs [0:15]; integer put = 0, got = 0; wire [16:0] cpu_high;
    always @(posedge p_hi) begin highs[put % 16] = cpu_high; put = put + 1; end
    always @(posedge vclk20) if (av_bus.got_high) begin
        if (highs[got % 16][16] === 1'b1 && av_bus.high !== highs[got % 16][15:0]) fail("20K: wrong bank or A8-A15");
        got = got + 1;
        if (put - got > 2 || got > put) fail("20K: lost count of the cycles");
    end

    realtime t_rise = 0, t_fall = 0, t_dchg = 0;
    // ---- VIA: selected 10 ns before PHI2 rises, answers 25 ns after it ----
    // How soon it starts to drive is not in the datasheet. Assumed: 5 ns.
    wire dr_via;
    w65c22 via (a[3:0], rwb, vclk, via_n, d, dr_via);

    integer vclk_bad = 0, vclk_n = 0; realtime t_v = 0;
    always @(vclk) begin
        if (vclk_n > 2 && ($realtime - t_v > 48 * STEP + 0.1 || $realtime - t_v < 48 * STEP - 0.1)) vclk_bad = vclk_bad + 1;
        t_v = $realtime; vclk_n = vclk_n + 1;
    end
    // While the CPU uses the VIA, both clocks must rise and fall together
    realtime t_edge = 0; always @(phi2) t_edge = $realtime;
    integer via_edges = 0;
    always @(vclk) if (!via_n && res_n && !crashed && !may_crash) begin
        via_edges = via_edges + 1;
        #0.01 if (phi2 !== vclk || $realtime - t_edge > 0.02) fail("VIA clock and PHI2 not together");
    end

    // ---- Data bus: keeps its last value when nobody drives it ----
    assign d = doe ? dout : 8'bz;
    reg [7:0] keep = 0; always @(d) keep = d;
    assign (weak1, weak0) d = keep;
    reg cpu_on = 0; reg [7:0] cpu_d = 0;
    assign d = cpu_on ? cpu_d : 8'bz;
    integer drivers; realtime t_clash = 0, worst_clash = 0; reg clash_high = 0, clash_via = 0;
    realtime worst_via = 0;
    always @(cpu_on or dr_0 or dr_1 or dr_av or dr_via or doe) begin
        drivers = cpu_on + dr_0 + dr_1 + dr_av + dr_via + doe;
        if (drivers > 1 && t_clash == 0) begin t_clash = $realtime; clash_high = phi2; clash_via = cpu_on && dr_via; end
        if (drivers < 2 && t_clash > 0) begin
            // The VIA answers while the CPU may still show the bank: cannot be avoided
            if (clash_high && clash_via) begin
                if ($realtime - t_clash > worst_via) worst_via = $realtime - t_clash;
            end else if ($realtime - t_clash > worst_clash) worst_clash = $realtime - t_clash;
            if (clash_high && !clash_via) fail("two chips drive the data bus");
            t_clash = 0;
        end
    end

    // ---- 65C816 bus timing, 3.3 V ----
    // tADS 40, tAH 10, tBAS 40, tBH 10, tMDS 40, tDHW 10, tDSR 15, tPWL 63, tPWH 62
    // Not in the datasheet: when the CPU stops driving the bank. Assumed: 20 ns.
    always @(d) t_dchg = $realtime;
    always @(posedge phi2) begin
        if (t_fall > 0 && $realtime - t_fall < 62.4 * K) fail("tPWL violated");
        t_rise = $realtime;
    end
    always @(negedge phi2) begin
        if (t_rise > 0 && $realtime - t_rise < 62 * K) fail("tPWH violated");
        t_fall = $realtime;
    end
    reg [7:0] hold_q; event hold_check;
    always @(hold_check) #(9.9 * K) if (d !== hold_q) fail("tDHR violated");
    realtime t_last = 0, period = 0; real fastest = 0;
    always @(negedge phi2) begin
        period = $realtime - t_last; t_last = $realtime;
        if (1000.0 / period > fastest) fastest = 1000.0 / period;
    end
    integer beats = 0, seen = 0;
    always @(phi2) beats = beats + 1;
    always #20000 begin
        if (beats == seen) begin $display("FAIL: CPU clock stopped"); $finish; end
        seen = beats;
    end
    // NMI: 15 ns before PHI2 falls. The CPU reacts to the falling edge of the line
    integer nmis = 0; reg nmi_was = 1; realtime t_nmi = 0;
    always @(nmi_n) t_nmi = $realtime;
    always @(negedge phi2) begin
        if (res_n && !may_crash) begin
            if (!nmi_n && $realtime - t_nmi < 15 * K) fail("NMI: setup");
            if (!nmi_n && nmi_was) nmis = nmis + 1;
        end
        nmi_was = nmi_n;
    end
    reg vp = 0;                         // 1 = the next cycle reads an interrupt vector
    initial begin rwb = 0; vda = 1; vp_n = 0; #1 rwb = 1; vda = 0; vp_n = 1; end    // in reset: defined outputs
    // One bus cycle. Starts and ends at a falling edge of PHI2.
    task bus(input [23:0] ad, input rd, input [7:0] wd, input da, input pa, output [7:0] q); begin
        a <= #(10*K) 16'bx;  rwb <= #(10*K) 1'bx; vda <= #(10*K) 1'bx; vpa <= #(10*K) 1'bx;
        a <= #(40*K) ad[15:0]; rwb <= #(40*K) rd; vda <= #(40*K) da; vpa <= #(40*K) pa;
        vp_n <= #(10*K) 1'bx; vp_n <= #(40*K) !vp;
        cpu_on <= #(10*K) 1; cpu_d <= #(10*K) 8'bx; cpu_d <= #(40*K) ad[23:16];
        @(posedge phi2);
        cpu_d <= #(10*K) 8'bx;
        if (rd) cpu_on <= #(20*K) 0; else cpu_d <= #(40*K) wd;
        @(negedge phi2);
        q = d;
        if (ad[23] && !rd && da && res_n) begin vq[v_put % 1024] = {ad[22:0], wd}; v_put = v_put + 1; end
        if (SPEEDTEST != 0 && rd && ad[23:16] != 0) begin
            // SRAM data in the speed test: too late = random, and the CPU goes on
            if ($realtime - t_dchg < 15 * K || ^q === 1'bx) q = $random;
        end else if (rd && (da || pa) && !ad[23]) begin     // nobody answers from $800000 on
            if ($realtime - t_dchg < 15 * K) fail("tDSR violated");
            if (^q === 1'bx) fail("CPU reads unknown data");
            hold_q = q; -> hold_check;
        end
        if (SPEEDTEST == 2 && may_crash && rd && da && !pa && ad >= 24'h002000 && ad < 24'h006000 && dut.speed >= FLIP) q = q ^ 8'h10;
    end endtask
    assign cpu_high = {cpu_on && res_n && !may_crash, cpu_d, a[15:8]};
    reg [7:0] q, q2;
    task rd8(input [23:0] ad); bus(ad, 1, 0, 1, 0, q); endtask
    task wr8(input [23:0] ad, input [7:0] v); bus(ad, 0, v, 1, 0, q2); endtask
    task idle; bus($random, 1, 0, 0, 0, q2); endtask

    // ---- Just enough of a 65C816 to run boot.s: A 8 bits, X and Y 16 bits ----
    reg [15:0] pc, x, y, ea, sp; reg [23:0] ptr; reg [7:0] op, lo, acc, acch; reg m16 = 0;
    reg n, z, c, vf = 0, e = 1; reg [7:0] tmp; reg [15:0] t16; integer led_writes = 0;
    integer top = 0, k2, crashes = 0; reg [5:0] shown [0:3];     // for the speed test
    integer n_shown = 4;
    always @(led) if (n_shown < 4) begin shown[n_shown] = led; n_shown = n_shown + 1; end
    task fetch(output [7:0] v); begin bus({8'h00, pc}, 1, 0, 0, 1, v); pc = pc + 1; end endtask
    task abs16; begin fetch(lo); fetch(ea[15:8]); ea[7:0] = lo; end endtask
    task dp; begin fetch(lo); ea = lo; end endtask
    task nz8(input [7:0] v); begin n = v[7]; z = (v == 0); end endtask
    task nz16(input [15:0] v); begin n = v[15]; z = (v == 0); end endtask
    task branch(input take); begin fetch(lo); if (take) begin idle; pc = pc + {{8{lo[7]}}, lo}; end end endtask
    task push(input [7:0] v); begin wr8({8'h00, sp}, v); sp = sp - 1; end endtask
    task pull(output [7:0] v); begin sp = sp + 1; rd8({8'h00, sp}); v = q; end endtask
    task compare(input [15:0] a1, input [15:0] b1, input wide); begin
        c = (a1 >= b1); t16 = a1 - b1; if (wide) nz16(t16); else nz8(t16[7:0]); end endtask
    task step_cpu; begin
        bus({8'h00, pc}, 1, 0, 1, 1, op); pc = pc + 1;
        case (op)
            8'h78, 8'hD8: idle;                                                 // sei cld
            8'h18: begin idle; c = 0; end
            8'h38: begin idle; c = 1; end
            8'hFB: begin idle; {c, e} = {e, c}; end
            8'hC2: begin fetch(lo); idle; if (lo[5]) m16 = 1; end
            8'hA2: begin fetch(lo); fetch(x[15:8]); x[7:0] = lo; nz16(x); end
            8'hA0: begin fetch(lo); fetch(y[15:8]); y[7:0] = lo; nz16(y); end
            8'hE0: begin fetch(lo); fetch(tmp); compare(x, {tmp, lo}, 1); end
            8'h9A: begin idle; sp = x; end
            8'hA9: begin fetch(acc); nz8(acc); if (m16) begin fetch(acch); nz16({acch, acc}); end end
            8'h49: begin fetch(lo); acc = acc ^ lo; nz8(acc); end
            8'h1A: begin idle; acc = acc + 1; nz8(acc); end
            8'hCA: begin idle; x = x - 1; nz16(x); end
            8'h3A: begin idle; acc = acc - 1; nz8(acc); end
            8'hC0: begin fetch(lo); fetch(tmp); compare(y, {tmp, lo}, 1); end
            8'h99: begin abs16; idle; wr8({8'h00, ea + y}, acc); if (m16) wr8({8'h00, ea + y + 16'd1}, acch); end
            8'hD9: begin abs16; idle; rd8({8'h00, ea + y}); lo = q; if (!m16) fail("boot: cmp y with 8 bits");
                         rd8({8'h00, ea + y + 16'd1}); compare({acch, acc}, {q, lo}, 1); end
            8'hE8: begin idle; x = x + 1; nz16(x); end
            8'hC8: begin idle; y = y + 1; nz16(y); end
            8'hAD: begin abs16; rd8({8'h00, ea}); acc = q; nz8(acc);
                if (m16) begin rd8({8'h00, ea + 16'd1}); acch = q; nz16({acch, acc}); end end
            8'hAA: begin idle; x = {acch, acc}; nz16(x); end
            8'h8E: begin abs16; wr8({8'h00, ea}, x[7:0]); wr8({8'h00, ea + 16'd1}, x[15:8]); end
            8'h8C: begin abs16; wr8({8'h00, ea}, y[7:0]); wr8({8'h00, ea + 16'd1}, y[15:8]); end
            8'h2C: begin abs16; rd8({8'h00, ea}); n = q[7]; vf = q[6]; z = ((q & acc) == 0); end
            8'hAE: begin abs16; rd8({8'h00, ea}); x[7:0] = q; rd8({8'h00, ea + 16'd1}); x[15:8] = q; nz16(x); end
            8'hAC: begin abs16; rd8({8'h00, ea}); y[7:0] = q; rd8({8'h00, ea + 16'd1}); y[15:8] = q; nz16(y); end
            8'hCD: begin abs16; rd8({8'h00, ea}); compare(acc, q, 0); end
            8'hAF: begin abs16; fetch(tmp); rd8({tmp, ea}); acc = q; nz8(acc); end
            8'h8F: begin abs16; fetch(tmp); wr8({tmp, ea}, acc); end
            8'h8A: begin idle; acc = x[7:0]; nz8(acc); end
            8'h4A: begin idle; c = acc[0]; acc = acc >> 1; nz8(acc); end
            8'h09: begin fetch(lo); acc = acc | lo; nz8(acc); end
            8'hC9: begin fetch(lo); compare(acc, lo, 0); end
            8'hA5: begin dp; rd8(ea); acc = q; nz8(acc); if (m16) begin rd8(ea + 1); acch = q; nz16({acch, acc}); end end
            8'hC6: begin dp; rd8(ea); tmp = q - 1; idle; wr8(ea, tmp); nz8(tmp); end
            8'hE2: begin fetch(lo); idle; if (lo[5]) m16 = 0; end
            8'h0A: begin idle; if (!m16) fail("boot: asl with 8 bits"); {c, acch, acc} = {acch, acc, 1'b0}; nz16({acch, acc}); end
            8'h69: begin fetch(lo);
                if (m16) begin fetch(tmp); {c, acch, acc} = {acch, acc} + {tmp, lo} + c; nz16({acch, acc}); end
                else begin {c, acc} = acc + lo + c; nz8(acc); end end
            8'hE9: begin fetch(lo); if (m16) fail("boot: sbc # with 16 bits"); lo = ~lo;
                         {c, acc} = acc + lo + c; nz8(acc); end
            8'hD7: begin dp; rd8(ea); ptr[7:0] = q; rd8(ea + 1); ptr[15:8] = q; rd8(ea + 2); ptr[23:16] = q;
                         rd8(ptr + y); lo = q; if (!m16) fail("boot: cmp [] with 8 bits");
                         rd8(ptr + y + 1); compare({acch, acc}, {q, lo}, 1); end
            8'hBD: begin abs16; idle; rd8({8'h00, ea + x}); acc = q; nz8(acc); end
            8'hDD: begin abs16; idle; rd8({8'h00, ea + x}); compare(acc, q, 0); end
            8'h9D: begin abs16; idle; wr8({8'h00, ea + x}, acc); if (m16) wr8({8'h00, ea + x + 16'd1}, acch); end
            8'h9C: begin abs16; wr8({8'h00, ea}, 0); end
            8'h8D: begin abs16; wr8({8'h00, ea}, acc); if (ea == 16'hDF01) led_writes = led_writes + 1;
                         if (ea == 16'hDF07 && !crashed && acc > top) top = acc; end
            8'h05: begin dp; rd8(ea); acc = acc | q; nz8(acc); end
            8'h65: begin dp; rd8(ea);
                if (m16) begin tmp = q; rd8(ea + 1); {c, acch, acc} = {acch, acc} + {q, tmp} + c; nz16({acch, acc}); end
                else begin {c, acc} = acc + q + c; nz8(acc); end end
            8'hC5: begin dp; rd8(ea); compare(acc, q, 0); end
            8'h85: begin dp; wr8(ea, acc); if (m16) wr8(ea + 1, acch); end
            8'h64: begin dp; wr8(ea, 0); end
            8'h95: begin dp; idle; wr8(ea + x, acc); end
            8'hE6: begin dp; rd8(ea); tmp = q + 1; idle; wr8(ea, tmp); nz8(tmp); end
            8'hA6: begin dp; rd8(ea); x[7:0] = q; rd8(ea + 1); x[15:8] = q; nz16(x); end
            8'h86: begin dp; wr8(ea, x[7:0]); wr8(ea + 1, x[15:8]); end
            8'hC4: begin dp; rd8(ea); tmp = q; rd8(ea + 1); compare(y, {q, tmp}, 1); end
            8'h97: begin dp; rd8(ea); ptr[7:0] = q; rd8(ea + 1); ptr[15:8] = q; rd8(ea + 2); ptr[23:16] = q;
                         wr8(ptr + y, acc); if (m16) wr8(ptr + y + 1, acch); end
            8'h48: begin idle; push(acc); end
            8'h68: begin idle; idle; pull(acc); nz8(acc); end
            8'h20: begin abs16; idle; t16 = pc - 1; push(t16[15:8]); push(t16[7:0]); pc = ea; end
            8'h60: begin idle; idle; pull(t16[7:0]); pull(t16[15:8]); idle; pc = t16 + 1; end
            8'h4C: begin abs16; pc = ea; end
            8'h6C: begin abs16; rd8({8'h00, ea}); pc[7:0] = q; rd8({8'h00, ea + 16'd1}); pc[15:8] = q; end
            8'h70: branch(vf);
            8'h10: branch(!n);  8'h30: branch(n);
            8'h90: branch(!c);  8'hB0: branch(c);  8'hD0: branch(!z);
            8'hF0: branch(z);   8'h80: branch(1);
            default: begin fail("boot: unexpected opcode"); $display("  %h at %h", op, pc - 16'd1); end
        endcase
    end endtask

    // The boot ROM as made by make_boot.sh, read once by a second copy
    reg romclk = 0; reg [10:0] rom_a; wire [7:0] rom_v; reg [7:0] rom_copy [0:2047]; integer m;
    boot_rom rom2 (.clk(romclk), .a(rom_a), .q(rom_v));
    initial for (m = 0; m < 2048; m = m + 1) begin rom_a = m; #1 romclk = 1; #1 rom_copy[m] = rom_v; romclk = 0; end
    function [7:0] dut_rom(input integer i); dut_rom = rom_copy[i]; endfunction

    // Shorter delays and tests for the simulation, in the copy of the program in block RAM 4
    always @(negedge dut.rom_on) if (IMAGE != 1) begin
        {`ROM[13'h1FD1], `ROM[13'h1FD0]} = 16'hFFFE;    // wait
        {`ROM[13'h1FD3], `ROM[13'h1FD2]} = 16'hFFFC;    // 4 bytes in each bank
        {`ROM[13'h1FD5], `ROM[13'h1FD4]} = 16'h5FF0;    // 16 bytes of block RAM
        {`ROM[13'h1FD9], `ROM[13'h1FD8]} = 16'h3F80;    // 128 bytes for the PSRAM
        {`ROM[13'h1FDB], `ROM[13'h1FDA]} = 16'h0080;
    end
    // Does row y of the screen show this text from column x on?
    task screen(input integer col, row, input [8*32:1] text); integer j, len; begin
        len = 0; for (j = 0; j < 32; j = j + 1) if (text[8*j+1 +: 8] != 0) len = j + 1;
        for (j = 0; j < len; j = j + 1)
            if (dut.block3.mem[row * 160 + 2 * (col + j)] !== text[8*(len-1-j)+1 +: 8]) begin
                fail("screen: wrong text"); j = len; end
    end endtask
    task dma_start(input [15:0] m, input [23:0] p, input integer len, input [7:0] ctl); begin
        wr8(24'h00DF28, m[7:0]); wr8(24'h00DF29, m[15:8]);
        wr8(24'h00DF2A, p[7:0]); wr8(24'h00DF2B, p[15:8]); wr8(24'h00DF2C, p[23:16]);
        wr8(24'h00DF2D, len[7:0]); wr8(24'h00DF2E, len[15:8]); wr8(24'h00DF2F, ctl); end endtask
    task dma_wait; begin rd8(24'h00DF2F); while (q[7] === 1'b1) rd8(24'h00DF2F); if (q[6] !== 0) fail("DMA: error"); end endtask
    task dump; if ($value$plusargs("screen=%s", file)) $writememh(file, dut.block3.mem); endtask
    task start_cpu; begin
        @(posedge res_n); @(negedge phi2);
        e = 1; m16 = 0; repeat (5) idle;
        rd8(24'h00FFFC); lo = q; rd8(24'h00FFFD); pc = {q, lo};
        if (pc !== 16'hF800) fail("wrong reset vector");
    end endtask
    task speed_test; begin
        // long press of the button
        button_n = 0; repeat (400) idle;
        if (led !== 6'h3F) fail("long press: LEDs not on");
        button_n = 1; start_cpu;
        while (!(top > 0) && errors == 0) step_cpu;
        if (led !== 6'h26) fail("speed test: LEDs do not show 6 MHz");
        ram0.quiet = 1; ram1.quiet = 1; crashes = 0;
        // WDOG off = finished. The CPU may crash twice: finding the speed, and the SRAM time
        while (dut.wdog_left != 0 && errors == 0) begin
            may_crash = 1;
            while (!crashed && res_n && dut.wdog_left != 0) step_cpu;
            if (!crashed) repeat (3) idle;
            if (dut.wdog_speed != 0 || !res_n) crashed = 1;
            if (crashed) begin
                // The CPU does nothing sensible any more. The watchdog must take over
                crashes = crashes + 1;
                k2 = res_n ? dut.speed : dut.wdog_speed; a = 0; rwb = 1; vda = 0; vpa = 0; cpu_on = 0;
                if (res_n) @(negedge res_n);
                a = 0; rwb = 1; vda = 0; vpa = 0; cpu_on = 0;
                repeat (4) @(negedge phi2);     // held in reset; the clock slows down
                crashed = 0; may_crash = 0;
                start_cpu;
                rd8(24'h00DF08); if (q !== k2) fail("watchdog: wrong speed");
                if (dut.speed !== MHZ) fail("watchdog: speed not reset");
                // until the program has shown a result or started the watchdog again
                n_shown = 0;
                while (dut.wdog_left == 0 && n_shown == 0 && errors == 0) step_cpu;
            end
            may_crash = 0;
        end
        // Result: speed, dark, SRAMTIME with LEDs 5 and 6, dark
        while (led !== 0 && errors == 0) step_cpu;
        while (led[5:4] !== 2'b11 && errors == 0) step_cpu;     // the SRAMTIME, or all on
        while (led !== 0 && errors == 0) step_cpu;
        n_shown = 0;
        while (n_shown < 4 && errors == 0) step_cpu;
        @(negedge phi2);
        ram0.errors = 0; ram1.errors = 0; ram0.quiet = 0; ram1.quiet = 0;
        dump; screen(1, 2, "Speed test");
        if (WANT == 63) screen(1, 4, "The lowest speed already fails");
        else begin
            screen(1, 4, "Highest good speed:"); screen(24, 4, {WANT > 9 ? "1" : " ", 8'h30 + 8'(WANT % 10), " MHz"});
            screen(1, 5, "Lowest good SRAMTIME:"); screen(24, 5, {" ", 8'h30 + 8'(WANTTIME)});
        end
        $display("  speed test: %0s at %0d MHz, shows %0d MHz, SRAMTIME %0d", crashes != 0 ? "crash" : "end", top, shown[0], shown[2][3:0]);
        if (shown[0] !== WANT || shown[1] !== 0) fail("speed test: wrong result");
        if (WANT != 63 && (shown[2] !== (WANTTIME | 48) || shown[3] !== 0)) fail("speed test: wrong SRAM time");
        crashed = 0;
    end endtask

    // ---- Random test: compare with an independent picture of the memory ----
    // Cells 0-FFFFF are SRAM, from 100000 on block RAM (at its CPU address)
    reg [7:0]  shadow [0:1179647]; reg known [0:1179647];
    reg [6:0]  smap [0:127]; reg [3:0] stask, ssel; reg [7:0] sav [0:255]; reg [7:0] svia [0:15];
    reg [7:0]  sblk;
    reg [23:0] pool [0:255];
    reg [23:0] ad; reg [20:0] ph; integer i, k, reads = 0, seed, sum; reg [7:0] v;
    function [20:0] cell_of(input [23:0] l, input rd);
        if (l[23:16] == 0 && (l[15] ? l[14:13] == 3 && sblk[4] && (rd || sblk[7]) : sblk[l[14:13]]))
            cell_of = {5'b10000, l[15:0]};
        else
            cell_of = (l[23:16] == 0) ? {1'b0, smap[{stask, l[15:13]}], l[12:0]} : {1'b0, l[19:0]};
    endfunction
    function [7:0] cell_now(input [20:0] c);
        if (!c[20]) cell_now = c[19] ? ram1.mem[c[18:0]] : ram0.mem[c[18:0]];
        else case (c[15:13])
            0: cell_now = dut.block0.mem[c[12:0]];  1: cell_now = dut.block1.mem[c[12:0]];
            2: cell_now = dut.block2.mem[c[12:0]];  3: cell_now = dut.block3.mem[c[12:0]];
            default: cell_now = dut.block4.mem[c[12:0]];
        endcase
    endfunction

    // ---- Interrupts ----
    reg [7:0] vtab [0:31]; reg svec = 0; integer want_nmi = 0, vecs = 0, sj, sn; reg [15:0] va; reg [20:0] sc; reg [7:0] sv;
    // As the CPU does it: 2 internal cycles, 3 (emulation mode) or 4 writes, 2 vector reads
    task interrupt(input [3:0] kind, input emu); begin
        va = {11'h7FF, emu, kind};          // nothing known in memory there: use the table
        if (!svec && ^{cell_now(cell_of(va, 1)), cell_now(cell_of(va + 1, 1))} === 1'bx) begin wr8(24'h00DF0B, 1); svec = 1; end
        idle; idle; sn = $random(seed) & 127;
        for (sj = 0; sj < (emu ? 3 : 4); sj = sj + 1) begin
            sv = $random(seed); sc = cell_of(24'h000180 + sn - sj, 0);
            wr8(24'h000180 + sn - sj, sv); shadow[sc] = sv; known[sc] = 1; end
        for (sj = 0; sj < 2; sj = sj + 1) begin
            sv = svec ? vtab[{emu, kind} + sj] : cell_now(cell_of(va + sj, 1));
            vp = 1; rd8(va + sj); vp = 0; vecs = vecs + 1;
            if (q !== sv) fail(svec ? "vector: not from the table" : "vector: not from memory");
        end
    end endtask
    task interrupts(input integer w); case (w)
        185, 186, 187: interrupt({1'b1, 3'($random(seed))} & 4'hE, v[0]);
        188: begin                              // a program may read the same addresses: never from the table
            sv = cell_now(cell_of({16'h00FF, 3'b111, v[4:0]}, 1));
            if (^sv !== 1'bx) begin rd8({16'h00FF, 3'b111, v[4:0]}); if (q !== sv) fail("read of $FFE0-FFFF taken for a vector"); end
        end
        189, 190: begin wr8(24'h00DF0B, v); svec = v[0]; rd8(24'h00DF0B); if (q !== v[0]) fail("VECTOR: wrong value"); end
        191: begin wr8(24'h00DFE0 + v[4:0], ~v); vtab[v[4:0]] = ~v; rd8(24'h00DFE0 + v[4:0]); if (q !== ~v) fail("vector table: wrong data"); end
        default: begin
            wr8(24'h00DF0C, v); want_nmi = want_nmi + 1;
            repeat (3) idle; if (nmi_n !== 0) fail("NMI: not low"); repeat (6) idle; if (nmi_n !== 1) fail("NMI: not high again");
            interrupt(4'hA, v[1]);
        end
    endcase endtask

    // Flash contents and what must be in memory afterwards, made by run.sh
    reg [7:0] target [0:1048575]; integer loaded = 0;
    initial begin
        if ($value$plusargs("flash=%s", file)) $readmemh(file, flash.mem);
        if ($value$plusargs("expect=%s", file)) $readmemh(file, target);
        seed = SEED; sum = 0;
        for (i = 0; i < 1179648; i = i + 1) known[i] = 0;
        sblk = 8'h9F;
        for (i = 0; i < 128; i = i + 1) smap[i] = i % 8;
        stask = 0; ssel = 0;

        // 1. Power-up and boot program
        @(posedge res_n); @(negedge phi2);
        repeat (5) idle;
        rd8(24'h00FFFC); lo = q; rd8(24'h00FFFD); pc = {q, lo};
        if (pc !== 16'hF800) fail("wrong reset vector");
        while (dut.rom_on && !(led_writes > 1) && errors == 0) step_cpu;
        if (IMAGE == 1) begin
            if (led !== 0) fail("loader: LEDs not off");
            for (i = 0; i < 1048576; i = i + 1) if (target[i] !== 8'hxx) begin
                loaded = loaded + 1;
                if (cell_now(cell_of(i, 1)) !== target[i]) fail("loader: wrong byte in memory");
            end
            sblk = 8'h1F;                           // the loader must have locked the ROM
            led_writes = 0;
            while (led_writes < 1 && errors == 0) step_cpu;     // the loaded ROM sets the LEDs
            if (!e) fail("loader: not in emulation mode");
            #(3 * STEP) if (led !== 6'h2A || loaded == 0) fail("loader: ROM did not start");
            if (errors == 0) $display("  boot: %0d bytes loaded from flash, ROM started", loaded);
        end else if (IMAGE == 2) begin
            #(3 * STEP) if (led !== 6'h15 || !dut.rom_on) fail("damaged image not noticed");
            dump; screen(1, 2, "The ROM image is damaged.");
            if (errors == 0) $display("  boot: damaged image noticed");
            @(negedge phi2); wr8(24'h00DF00, 0);
        end else begin
            for (i = 0; i < 2048; i = i + 1)
                if ((i < 2000 || i > 2011) && `ROM[13'h1800 + i] !== dut_rom(i)) fail("boot: bad copy");
            led_writes = 0;
            while (led_writes < 4 && errors == 0) step_cpu;
            #(3 * STEP) if (led !== 6'd3) fail("boot: LEDs do not count");
            dump; screen(1, 2, "No ROM image in the flash chip."); screen(1, 4, "SRAM 0:     good");
            screen(1, 5, NOPSRAM ? "PSRAM:      ERRORS" : "PSRAM:      good      "); screen(0, 11, 8'hF0);
            if (errors == 0) $display("  boot: no image, runs from block RAM, SRAM good, LEDs count (%0d)", led);
        end
        @(negedge phi2);

        // 2. Registers. SPEED: every value must give the promised clock
        for (i = 0; i < 18; i = i + 1) if (i <= MAX || MAX == 16) begin
            wr8(24'h00DF07, i); rd8(24'h00DF07);
            if (q !== (i == 0 ? 1 : i > 16 ? 16 : i)) fail("SPEED: wrong value");
            repeat (3) bus(24'h000300, 1, 0, 0, 0, q2);         // block RAM: full speed
            m = (i == 0) ? 96 : (i > 16) ? 6 : (95 + i) / i;    // 96 / MHz, rounded up
            if (period < m * STEP - 0.1 || period > m * STEP + 0.1) begin
                fail("SPEED: wrong clock"); $display("  %0d: %0.1f ns", i, period); end
        end
        if (MAX == 16) begin wr8(24'h00DF07, 200); rd8(24'h00DF07); if (q !== 16) fail("SPEED: not limited"); end
        wr8(24'h00DF07, MHZ);
        rd8(24'h00DF0F); if (q !== 8'h87) fail("wrong ID");
        rd8(24'h00DF00); if (q !== 8'h00) fail("ROM still on");
        for (i = 0; i < 256; i = i + 1) begin sav[i] = $random(seed); wr8(24'h00DE00 + i, sav[i]); end
        for (i = 0; i < 32; i = i + 1) begin vtab[i] = $random(seed); wr8(24'h00DFE0 + i, vtab[i]); end
        for (i = 0; i < 16; i = i + 1) begin svia[i] = $random(seed); wr8(24'h00DD00 + i, svia[i]); end

        // 3. Random reads and writes
        for (i = 0; i < 256; i = i + 1) begin
            // a third in block RAM, a third in the rest of bank 0, a third in other banks
            pool[i] = {8'h00, 16'($random(seed))};
            if (i % 3 == 0) pool[i][23:16] = 1 + ($random(seed) & 255) % 15;
            if (i % 3 == 1) pool[i][15] = (i % 5 == 0);
            if (pool[i][15:13] == 7 || i % 15 == 1) pool[i][14:13] = 3;
            if (pool[i][23:16] == 0 && (pool[i][15:8] == 8'hDD || pool[i][15:8] == 8'hDE || pool[i][15:8] == 8'hDF)) pool[i][15:8] = 8'hDC;
        end
        for (k = 0; k < CYCLES && errors < 12; k = k + 1) begin
            i = $random(seed) & 255; ad = pool[$random(seed) & 255]; v = $random(seed);
            ph = cell_of(ad, i >= 100);
            if (i < 100) begin wr8(ad, v); shadow[ph] = v; known[ph] = 1; end
            else if (i < 185) begin
                if (known[ph]) begin rd8(ad); reads = reads + 1; if (q !== shadow[ph]) fail("SRAM: wrong data"); end
                else idle;
            end
            else if (i < 194) interrupts(i);
            else if (i < 196) idle;
            else if (i < 203) begin                 // video memory: 1 to 4 writes, and cycles that must do nothing
                for (m = 0; m <= v[1:0]; m = m + 1) wr8({1'b1, ad[22:0]} + {v, 15'd0} + m, v ^ (m * 85));
                bus({1'b1, ad[22:0]}, 1, 0, 1, 0, q2);          // a read
                if (v[2]) bus({1'b1, ad[22:0]}, 0, v, 0, 0, q2);    // internal cycle of INC in emulation mode
                if (v[3]) wr8(24'h7F0000 + ad[15:0], v);
            end
            else if (i < 207) begin rd8(24'h00DD00 + v[3:0]); if (q !== svia[v[3:0]]) fail("VIA: wrong data"); end
            else if (i < 210) begin wr8(24'h00DD00 + v[3:0], ~v); svia[v[3:0]] = ~v; end
            else if (i < 220) begin rd8(24'h00DE00 + v); if (q !== sav[v]) fail("20K: wrong data"); end
            else if (i < 226) begin wr8(24'h00DE00 + v, ~v); sav[v] = ~v; end
            else if (i < 229) begin sblk = v & 8'h9F; wr8(24'h00DF09, v); rd8(24'h00DF09); if (q !== sblk) fail("BLOCKS: wrong value"); end
            else if (i < 230) wr8(24'h00DF0A, (K < 0.5 ? 2 : 8) + v[1:0]);
            else if (i < 234) begin wr8(24'h00DF02, v); stask = v[3:0]; end
            else if (i < 240) begin wr8(24'h00DF03, v); ssel = v[3:0]; end
            else if (i < 246) begin wr8(24'h00DF10 + v[2:0], ad[15:8]); smap[{ssel, v[2:0]}] = ad[14:8]; end
            else if (i < 254) begin rd8(24'h00DF10 + v[2:0]); if (q !== smap[{ssel, v[2:0]}]) fail("map: wrong data"); end
            else if (i < 255) begin           // mostly the higher speeds: slow cycles take long to simulate
                m = (v[7:6] == 0) ? 1 + v[5:0] % MAX : (MAX > 3) ? MAX - v[5:0] % 3 : MAX;
                wr8(24'h00DF07, m); rd8(24'h00DF07); if (q !== m) fail("SPEED: wrong value");
            end
            else wr8(24'h100000 + ad[15:0], v);     // empty bank: must change nothing
        end
        idle;                                   // let the last write finish
        for (i = 0; i < 1179648; i = i + 1) if (known[i] && cell_now(i) !== shadow[i]) fail("memory contents differ at the end");

        if (nmis != want_nmi) fail("NMI: wrong number");
        // Second port of block RAM 3: both sides must see what the other one writes
        if (errors == 0) begin
            wr8(24'h00DF09, 8'h9F); sblk = 8'h9F;
            for (k = 0; k < 8; k = k + 1) begin
                ph = $random(seed); v = $random(seed);
                wr8({11'h003, ph[12:0]}, v); idle; pdone = 0;
                fork                        // the CPU keeps running meanwhile
                    begin port_check(ph[12:0], v); port_write(ph[12:0], ~v); pdone = 1; end
                    while (!pdone) idle;
                join
                rd8({11'h003, ph[12:0]}); if (q !== ~v) fail("CPU does not see the second port");
            end
        end

        // DMA: 200 bytes from block RAM 1 and 2 to both PSRAM chips and back to another place,
        // while the CPU uses other memory
        if (errors == 0 && !NOPSRAM) begin
            for (i = 0; i < 200; i = i + 1) wr8(24'h003F9C + i, 8'h5A ^ (i * 7));
            dma_start(16'h3F9C, 24'h3FFFA0, 200, 8'h03);
            for (i = 0; i < 40; i = i + 1) begin wr8(24'h010000 + i, i); wr8(24'h002000 + i, ~i); end
            dma_wait;
            dma_start(16'h2100, 24'h3FFFA0, 200, 8'h01);
            for (i = 0; i < 40; i = i + 1) begin
                rd8(24'h010000 + i); if (q !== i) fail("SRAM: wrong data during DMA");
                rd8(24'h002000 + i); if (q !== ~i[7:0]) fail("block RAM: wrong data during DMA");
            end
            dma_wait;
            for (i = 0; i < 200; i = i + 1) begin rd8(24'h002100 + i); if (q !== (8'h5A ^ 8'(i * 7))) fail("DMA: wrong data"); end
            rd8(24'h00DF28); if (q !== 8'hC8) fail("MADDR");
            rd8(24'h00DF2B); if (q !== 8'h00) fail("PADDR"); rd8(24'h00DF2C); if (q !== 8'h40) fail("PADDR");
        end

        // Registers of the text display
        if (errors == 0) begin
            wr8(24'h00DF21, 8'd77); wr8(24'h00DF22, 8'd21); wr8(24'h00DF23, 8'd29); wr8(24'h00DF20, 8'h07);
            rd8(24'h00DF21); if (q !== 77) fail("CURX"); rd8(24'h00DF22); if (q !== 21) fail("CURY");
            rd8(24'h00DF23); if (q !== 29) fail("VTOP"); rd8(24'h00DF20); if (q !== 7) fail("VCTRL");
            wr8(24'h00DF24, 8'hC7); wr8(24'h00DF25, 8'h0E);
            for (i = 0; i < 4; i = i + 1) wr8(24'h00DF26, 8'h31 + i);   // C7 line 14 to C8 line 1
            rd8(24'h00DF24); if (q !== 8'hC8) fail("FCHAR"); rd8(24'h00DF25); if (q !== 2) fail("FLINE");
            for (i = 0; i < 4; i = i + 1) if (text.font.half1.mem[11'h47E + i] !== 8'h31 + i) fail("font: wrong data");
            if (text.font.half1.mem[11'h47D] === 8'h30 || text.font.half0.mem[11'h47E] === 8'h31) fail("font: wrong place");
        end

        // Internal cycles (VDA low) at I/O addresses: nothing may react
        wr8(24'h00DF05, 8'h02);
        for (i = 0; i < 16; i = i + 1) begin
            k = via.uses; bus(24'h00DD00 + i, 1, 0, 0, 0, q2); idle; if (via.uses != k) fail("VIA reacts without VDA");
        end
        bus(24'h00DF06, 1, 0, 0, 0, q2); idle; if (dut.spi_left != 0) fail("flash reacts without VDA");
        wr8(24'h00DF05, 8'h00);

        // The VIA clock never changed
        if (vclk_bad != 0 || vclk_n < 100) fail("VIA clock is not constant");
        if (via_edges < 30) fail("VIA hardly used");

        if (SPEEDTEST != 0) speed_test;

        // 4. Reset button: maps and ROM must come back
        wr8(24'h00DF0B, 1);
        button_n = 0; repeat (3) idle; button_n = 1;
        @(posedge res_n); @(negedge phi2);
        vp = 1; rd8(24'h00FFFC); rd8(24'h00FFFD); vp = 0; if (q !== 8'hF8 || !dut.rom_on || !fcs) fail("reset: ROM or flash not back");
        rd8(24'h00DF0B); if (q !== 0) fail("reset: VECTOR still on");
        rd8(24'h00DF07); if (q !== MHZ) fail("reset: speed not back");
        if (ps0.errors != 0 || ps1.errors != 0) fail("PSRAM: timing");
        rd8(24'h00DF09); if (q !== 8'h9F) fail("reset: blocks not back");
        rd8(24'h00DF0A); if (q !== 8) fail("reset: SRAM time not back");
        for (i = 0; i < 128; i = i + 1) if (dut.map_a[i] !== i % 8) fail("reset: map not cleared");

        #2000 if (!v_off && (v_put != v_got || v_waiting)) fail("video memory: writes are missing");
        if (v_lost || (CYCLES > 400 && v_put < 10)) fail("video memory: lost or hardly used");
        errors = errors + sdram.errors;
        errors = errors + flash.errors + via.errors + ram0.errors + ram1.errors;
        if (SPEEDTEST == 0 && av_uses < 256) fail("20K: hardly used");
        $display("  20K: %0d cycles for it, A8-A23 checked in %0d cycles, %0d writes to video memory", av_uses, got, v_got);
        $display("  interrupts: %0d vector reads, %0d NMI", vecs, nmis);
        $display("%0s: %0d errors, %0d SRAM reads checked, %0.2f MHz, bus overlap: %0.1f ns, VIA %0.1f ns",
            errors ? "FAIL" : "PASS", errors, reads, fastest, worst_clash, worst_via);
        $finish;
    end
    initial #400000000 begin $display("FAIL: simulation took too long"); $finish; end
endmodule
