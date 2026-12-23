// Clocks and pins for the 9K's HDMI connector.
module hdmi_output (
    input  wire       clk27,
    output wire       pclk,             // 25.2 MHz
    input  wire [9:0] tmds0, tmds1, tmds2,
    output wire       hdmi_clk_p, hdmi_clk_n,
    output wire [2:0] hdmi_d_p, hdmi_d_n
);
    // 27 MHz / 3 x 14 = 126 MHz; two bits per cycle, ten bits per pixel
    wire fclk, locked;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW1NR-9C"),
        .IDIV_SEL(2), .FBDIV_SEL(13), .ODIV_SEL(4)
    ) pll (
        .CLKIN(clk27), .CLKOUT(fclk), .LOCK(locked),
        .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .PSDA(4'b0), .DUTYDA(4'b0), .FDLY(4'b0)
    );
    CLKDIV #(.DIV_MODE("5")) div (
        .HCLKIN(fclk), .RESETN(locked), .CALIB(1'b1), .CLKOUT(pclk)
    );

    wire [9:0] word [0:3];
    assign word[0] = tmds0;
    assign word[1] = tmds1;
    assign word[2] = tmds2;
    assign word[3] = 10'b0000011111;    // the pixel clock itself
    wire [3:0] bits;
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : lane
        OSER10 ser (
            .D0(word[i][0]), .D1(word[i][1]), .D2(word[i][2]), .D3(word[i][3]), .D4(word[i][4]),
            .D5(word[i][5]), .D6(word[i][6]), .D7(word[i][7]), .D8(word[i][8]), .D9(word[i][9]),
            .PCLK(pclk), .FCLK(fclk), .RESET(!locked), .Q(bits[i])
        );
    end endgenerate
    ELVDS_OBUF buf_d0 (.I(bits[0]), .O(hdmi_d_p[0]), .OB(hdmi_d_n[0]));
    ELVDS_OBUF buf_d1 (.I(bits[1]), .O(hdmi_d_p[1]), .OB(hdmi_d_n[1]));
    ELVDS_OBUF buf_d2 (.I(bits[2]), .O(hdmi_d_p[2]), .OB(hdmi_d_n[2]));
    ELVDS_OBUF buf_c  (.I(bits[3]), .O(hdmi_clk_p),  .OB(hdmi_clk_n));
endmodule
