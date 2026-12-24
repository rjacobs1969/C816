// C8161 system controller, top level for the Tang Nano 9K.
// Pins: ../nano9k_system.cst   Clock constraint: nano9k_system.sdc
//
// BOOT_MHZ is the CPU speed after a reset. First power-up: use 1. After that 6,
// the fastest that all datasheets allow. Programs change it in register $DF07.
module nano9k_top #(
    parameter BOOT_MHZ = 6
) (
    input  wire         clk27,
    input  wire         btn_reset_n,
    input  wire [7:0]   mux_a,
    output wire         mux_hi_oe_n,
    output wire         mux_lo_oe_n,
    inout  wire [7:0]   cpu_d,
    input  wire         cpu_rwb,
    input  wire         cpu_vda,
    input  wire         cpu_vp_n,
    inout  wire         cpu_irq_n,
    inout  wire         cpu_nmi_n,
    output wire         cpu_phi2,
    output wire         cpu_res_n,
    output wire [18:13] ram_a,
    output wire [1:0]   ram_ce_n,
    output wire         ram_oe_n,
    output wire         av_cs_n,
    output wire         via_cs_n,
    output wire         via_phi2,
    output wire [5:0]   led_n,
    output wire         flash_clk,
    output wire         flash_cs_n,
    output wire         flash_mosi,
    input  wire         flash_miso,
    output wire         hdmi_clk_p, hdmi_clk_n,
    output wire [2:0]   hdmi_d_p, hdmi_d_n,
    // PSRAM inside the FPGA's package. The tools know these names: no pin numbers
    output wire [1:0]   O_psram_ck,
    output wire [1:0]   O_psram_ck_n,
    output wire [1:0]   O_psram_cs_n,
    output wire [1:0]   O_psram_reset_n,
    inout  wire [15:0]  IO_psram_dq,
    inout  wire [1:0]   IO_psram_rwds
);
    // 27 MHz / 9 x 32 = 96 MHz
    wire clk, locked;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW1NR-9C"),
        .IDIV_SEL(8), .FBDIV_SEL(31), .ODIV_SEL(8)
    ) pll (
        .CLKIN(clk27), .CLKOUT(clk), .LOCK(locked),
        .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0)
    );

    wire [7:0] d_out;
    wire       d_oe;
    wire [5:0] led;
    assign cpu_d     = d_oe ? d_out : 8'bz;
    assign cpu_irq_n = 1'bz;            // only listens for now
    wire       nmi;
    assign cpu_nmi_n = nmi ? 1'b0 : 1'bz;   // open drain, 3.3K pull-up on the line
    assign led_n     = ~led;

    wire        text_wr, dma_wr;
    wire [2:0]  reg_a;
    wire [7:0]  reg_d, text_q, dma_q;
    wire [12:0] dma_a;                  // second ports of block RAM 1 and 2
    wire [7:0]  dma_d, dma_q1, dma_q2;
    wire        dma_we1, dma_we2;
    wire        pclk;                   // pixel clock, 25.2 MHz
    wire [12:0] screen_a;
    wire [7:0]  screen_q;
    wire [9:0]  tmds0, tmds1, tmds2;

    bus_controller #(
        .BOOT_MHZ(BOOT_MHZ)
    ) bus (
        .clk(clk), .reset_in_n(btn_reset_n & locked),
        .mux_a(mux_a), .mux_hi_oe_n(mux_hi_oe_n), .mux_lo_oe_n(mux_lo_oe_n),
        .d_in(cpu_d), .d_out(d_out), .d_oe(d_oe),
        .cpu_rwb(cpu_rwb), .cpu_vda(cpu_vda), .cpu_vp_n(cpu_vp_n), .nmi(nmi),
        .cpu_irq_n(cpu_irq_n), .cpu_phi2(cpu_phi2), .cpu_res_n(cpu_res_n),
        .ram_a(ram_a), .ram_ce_n(ram_ce_n), .ram_oe_n(ram_oe_n),
        .av_cs_n(av_cs_n), .via_cs_n(via_cs_n), .via_phi2(via_phi2), .led(led),
        .flash_clk(flash_clk), .flash_cs_n(flash_cs_n),
        .flash_mosi(flash_mosi), .flash_miso(flash_miso),
        .text_wr(text_wr), .dma_wr(dma_wr), .reg_a(reg_a), .reg_d(reg_d),
        .text_q(text_q), .dma_q(dma_q),
        .b1_clk(clk), .b1_en(1'b1), .b1_we(dma_we1), .b1_addr(dma_a), .b1_d(dma_d), .b1_q(dma_q1),
        .b2_clk(clk), .b2_en(1'b1), .b2_we(dma_we2), .b2_addr(dma_a), .b2_d(dma_d), .b2_q(dma_q2),
        .b3_clk(pclk), .b3_en(1'b1), .b3_we(1'b0), .b3_addr(screen_a), .b3_d(8'd0), .b3_q(screen_q)
    );

    text_display text (
        .clk(clk), .res_n(cpu_res_n), .wr(text_wr), .a(reg_a), .d(reg_d), .q(text_q),
        .pclk(pclk), .ram_a(screen_a), .ram_q(screen_q),
        .tmds0(tmds0), .tmds1(tmds1), .tmds2(tmds2)
    );
    hdmi_output hdmi (
        .clk27(clk27), .pclk(pclk), .tmds0(tmds0), .tmds1(tmds1), .tmds2(tmds2),
        .hdmi_clk_p(hdmi_clk_p), .hdmi_clk_n(hdmi_clk_n), .hdmi_d_p(hdmi_d_p), .hdmi_d_n(hdmi_d_n)
    );

    wire       ps_res_n, ps_ck, ps_ck_n, ps_dq_oe, ps_rwds_oe;
    wire [1:0] ps_cs_n;
    wire [7:0] ps_dq_o;
    psram_dma dma (
        .clk(clk), .res_n(cpu_res_n), .wr(dma_wr), .a(reg_a), .d(reg_d), .q(dma_q),
        .ram_a(dma_a), .ram_d(dma_d), .ram1_we(dma_we1), .ram2_we(dma_we2),
        .ram1_q(dma_q1), .ram2_q(dma_q2),
        .ps_res_n(ps_res_n), .ps_ck(ps_ck), .ps_ck_n(ps_ck_n), .ps_cs_n(ps_cs_n),
        .ps_dq_o(ps_dq_o), .ps_dq_oe(ps_dq_oe), .ps_rwds_oe(ps_rwds_oe),
        .ps_dq_i(IO_psram_dq), .ps_rwds_i(IO_psram_rwds)
    );
    assign O_psram_ck      = {2{ps_ck}};
    assign O_psram_ck_n    = {2{ps_ck_n}};
    assign O_psram_cs_n    = ps_cs_n;
    assign O_psram_reset_n = {2{ps_res_n}};
    assign IO_psram_dq     = ps_dq_oe ? {2{ps_dq_o}} : 16'bz;
    assign IO_psram_rwds   = ps_rwds_oe ? 2'b00 : 2'bz;
endmodule
