// C8161 audio/video controller: Sipeed Tang Nano 20K, GW2AR-LV18QN88C8/I7
// So far: the CPU bus, two registers and the video memory. HDMI, sound and the
// keyboard are still to come; their pins are here already, and quiet.
//
// Memory as the CPU sees it:
//   $800000-FFFFFF  video and audio memory, write only
//   $00DE00         ID, reads $20
//   $00DE01         VMEM. Read: bit 7 = writes are still waiting for the SDRAM,
//                   bit 6 = a write was lost because the FIFO was full.
//                   Write anything: clears bit 6

module nano20k_top (
    input  wire         clk27,

    input  wire [7:0]   mux_a,
    input  wire         mux_hi_oe_n,
    inout  wire [7:0]   cpu_d,
    input  wire         cpu_rwb,
    input  wire         av_cs_n,
    input  wire         cpu_res_n,
    output wire         cpu_irq_n,

    inout  wire         usb_dp, usb_dm,
    output wire         tmds_clk_p, tmds_clk_n,
    output wire [2:0]   tmds_d_p, tmds_d_n,
    output wire         i2s_bclk, i2s_lrck, i2s_din, amp_en,

    // The SDRAM inside the FPGA. The tools connect it by these names
    output wire         O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n,
    output wire [1:0]   O_sdram_ba,
    output wire [10:0]  O_sdram_addr,
    output wire [3:0]   O_sdram_dqm,
    inout  wire [31:0]  IO_sdram_dq
);
    // ---- 27 MHz x 4 = 108 MHz ----
    wire clk, lock;
    rPLL #(.FCLKIN("27"), .IDIV_SEL(0), .FBDIV_SEL(3), .ODIV_SEL(8), .DEVICE("GW2AR-18C")) pll (
        .CLKIN(clk27), .CLKOUT(clk), .LOCK(lock), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
        .CLKOUTP(), .CLKOUTD(), .CLKOUTD3());

    reg [1:0] locked = 2'd0, res = 2'd0;
    always @(posedge clk) begin
        locked <= {locked[0], lock};
        res    <= {res[0], cpu_res_n};
    end

    // ---- CPU bus ----
    wire        start, done, write, d_oe;
    wire [23:0] addr;
    wire [7:0]  wdata, d_out;
    reg  [7:0]  rdata = 8'd0;
    cpu_bus bus (
        .clk(clk), .mux_a(mux_a), .mux_hi_oe_n(mux_hi_oe_n), .av_cs_n(av_cs_n), .cpu_rwb(cpu_rwb),
        .d_in(cpu_d), .d_out(d_out), .d_oe(d_oe),
        .start(start), .done(done), .write(write), .addr(addr), .wdata(wdata), .rdata(rdata));
    assign cpu_d     = d_oe ? d_out : 8'bz;
    assign cpu_irq_n = 1'bz;

    // ---- Registers ----
    wire waiting, lost;
    wire reg_write = done && write && !addr[23];
    always @(posedge clk)
        case (addr[7:0])
            8'h00:   rdata <= 8'h20;
            8'h01:   rdata <= {waiting, lost, 6'd0};
            default: rdata <= 8'h00;
        endcase

    // ---- Video and audio memory. Nobody reads it yet ----
    wire [31:0] sd_d_out;
    wire        sd_d_oe;
    wire        rd_valid = 1'b0;
    wire [22:5] rd_addr  = 18'd0;
    wire        rd_taken, rd_ready;
    wire [31:0] rd_data;
    video_memory memory (
        .clk(clk), .clk_ok(locked[1]),
        .push(done && write && addr[23]), .push_addr(addr[22:0]), .push_data(wdata),
        .waiting(waiting), .lost(lost), .clear_lost(!res[1] || (reg_write && addr[7:0] == 8'h01)),
        .rd_valid(rd_valid), .rd_addr(rd_addr), .rd_taken(rd_taken), .rd_ready(rd_ready), .rd_data(rd_data),
        .sd_clk(O_sdram_clk), .sd_ras_n(O_sdram_ras_n), .sd_cas_n(O_sdram_cas_n), .sd_we_n(O_sdram_wen_n),
        .sd_ba(O_sdram_ba), .sd_a(O_sdram_addr), .sd_dqm(O_sdram_dqm),
        .sd_d_out(sd_d_out), .sd_d_oe(sd_d_oe), .sd_d_in(IO_sdram_dq));
    assign O_sdram_cke  = 1'b1;
    assign O_sdram_cs_n = 1'b0;
    assign IO_sdram_dq  = sd_d_oe ? sd_d_out : 32'bz;

    // ---- Not used yet ----
    assign usb_dp = 1'bz;
    assign usb_dm = 1'bz;
    assign {i2s_bclk, i2s_lrck, i2s_din, amp_en} = 4'b0000;
    ELVDS_OBUF hdmi_c  (.I(1'b0), .O(tmds_clk_p),  .OB(tmds_clk_n));
    ELVDS_OBUF hdmi_d0 (.I(1'b0), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF hdmi_d1 (.I(1'b0), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF hdmi_d2 (.I(1'b0), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
endmodule
