// Text display: 80 x 30 characters of 8 x 16 pixels, 640 x 480 at 60 Hz, HDMI
// (picture only, no sound).
//
// Block RAM 3, at $6000, holds two bytes per character, 160 per row:
//   even address  character (code page 437 until you change the font)
//   odd address   bits 0-3 = text colour, bits 4-7 = background colour
// Row 0 is at $6000, row 29 at $7220. $72C0-$7FFF is free for programs.
// Colours: 0 black, 1 blue, 2 green, 3 cyan, 4 red, 5 magenta, 6 brown,
//   7 light grey, 8 dark grey, 9-15 = bright 1-7 (14 yellow, 15 white)
//
// Registers (the last hex digit; the CPU sees them at $DF20-$DF27):
//   0 VCTRL   bit 0 = picture on, 1 = cursor on, 2 = cursor blinks,
//             3 = cursor is a block instead of a line. 1 after a reset
//   1 CURX    cursor column 0-79
//   2 CURY    cursor row 0-29, counted from the top of the screen
//   3 VTOP    row of the memory that is at the top of the screen, 0-29. After row
//             29 comes row 0: scroll by adding 1 and clearing one row
//   4 FCHAR   character to change in the font
//   5 FLINE   line of that character, 0-15
//   6 FDATA   write only: 8 pixels, bit 7 left. Then goes to the next line, and
//             after line 15 to the next character
//   7 VSTAT   read only: bit 7 = between two pictures (1.4 ms, 60 times per s),
//             bits 0-5 = picture counter
// VCTRL, CURX, CURY and VTOP take effect at the start of the next picture.
module text_display (
    // Registers, on the clock of the bus controller
    input  wire        clk,
    input  wire        res_n,
    input  wire        wr,
    input  wire [2:0]  a,
    input  wire [7:0]  d,
    output reg  [7:0]  q,
    // Everything else runs on the pixel clock, 25.2 MHz
    input  wire        pclk,
    output wire [12:0] ram_a,
    input  wire [7:0]  ram_q,
    // For the serializers, bit 0 goes first
    output wire [9:0]  tmds0, tmds1, tmds2      // blue, green, red
);
    // ---- Registers ----
    reg [3:0]  ctrl = 4'd1;
    reg [6:0]  curx = 7'd0;
    reg [4:0]  cury = 5'd0, top = 5'd0;
    reg [11:0] font_a = 12'd0, font_wa = 12'd0;
    reg [7:0]  font_d = 8'd0;
    reg        font_we = 1'b0;
    reg [1:0]  blank_s = 2'b00;
    reg [5:0]  pictures = 6'd0;
    reg        vblank = 1'b0;                   // pixel clock
    always @(posedge clk) begin
        blank_s <= {blank_s[0], vblank};
        if (blank_s == 2'b01)
            pictures <= pictures + 6'd1;
        font_we <= wr && a == 3'd6;
        font_wa <= font_a;
        font_d  <= d;
        if (!res_n) begin
            ctrl <= 4'd1;
            top  <= 5'd0;
        end else if (wr)
            case (a)
                3'd0: ctrl <= d[3:0];
                3'd1: curx <= d[6:0];
                3'd2: cury <= d[4:0];
                3'd3: top  <= (d > 8'd29) ? 5'd0 : d[4:0];
                3'd4: font_a[11:4] <= d;
                3'd5: font_a[3:0]  <= d[3:0];
                3'd6: font_a <= font_a + 12'd1;
                default: ;
            endcase
        case (a)
            3'd0:    q <= {4'd0, ctrl};
            3'd1:    q <= {1'b0, curx};
            3'd2:    q <= {3'd0, cury};
            3'd3:    q <= {3'd0, top};
            3'd4:    q <= font_a[11:4];
            3'd5:    q <= {4'd0, font_a[3:0]};
            3'd7:    q <= {blank_s[1], 1'b0, pictures};
            default: q <= 8'd0;
        endcase
    end

    // ---- Position. x 0-639 and y 0-479 are visible ----
    reg [9:0] x = 10'd0, y = 10'd480;
    always @(posedge pclk) begin
        x <= (x == 10'd799) ? 10'd0 : x + 10'd1;
        if (x == 10'd799)
            y <= (y == 10'd524) ? 10'd0 : y + 10'd1;
        vblank <= (y >= 10'd480);
    end

    // Copy of the registers, taken between two pictures. A value counts when it
    // is the same twice, because the CPU can change it at any moment
    reg [20:0] sync1 = 21'd0, sync2 = 21'd0;
    reg [3:0]  p_ctrl = 4'd0;
    reg [6:0]  p_curx = 7'd0;
    reg [4:0]  p_cury = 5'd0, p_top = 5'd0;
    reg [4:0]  blink = 5'd0;
    always @(posedge pclk) begin
        sync1 <= {ctrl, curx, cury, top};
        sync2 <= sync1;
        if (y == 10'd500 && sync1 == sync2)
            {p_ctrl, p_curx, p_cury, p_top} <= sync2;
        if (y == 10'd500 && x == 10'd0)
            blink <= blink + 5'd1;
    end

    // ---- Which line comes next. Worked out right of the picture ----
    reg [12:0] row_a = 13'd0;                   // address of the row
    reg [4:0]  row_m = 5'd0, row_s = 5'd0;      // row in memory, on the screen
    reg [3:0]  line  = 4'd0;
    always @(posedge pclk) if (x == 10'd700) begin
        if (y == 10'd524) begin
            row_a <= {1'b0, p_top, 7'd0} + {3'd0, p_top, 5'd0};     // x 160
            row_m <= p_top;
            row_s <= 5'd0;
            line  <= 4'd0;
        end else begin
            line <= line + 4'd1;
            if (line == 4'd15) begin
                row_s <= row_s + 5'd1;
                row_m <= (row_m == 5'd29) ? 5'd0  : row_m + 5'd1;
                row_a <= (row_m == 5'd29) ? 13'd0 : row_a + 13'd160;
            end
        end
    end

    // ---- Each character is fetched during the 8 pixels before it ----
    reg  [6:0]  col = 7'd0;                     // the character being fetched
    reg  [12:0] fetch_a = 13'd0;
    reg  [7:0]  char = 8'd0, attr = 8'd0, attr_now = 8'd0, pixels = 8'd0;
    reg         cur_next = 1'b0;
    wire [7:0]  font_q;
    wire        cur_line = p_ctrl[3] || line[3:1] == 3'b111;
    assign ram_a = fetch_a;
    always @(posedge pclk) begin
        if (x[2:0] == 3'd7)
            col <= (x == 10'd791) ? 7'd0 : col + 7'd1;
        case (x[2:0])
            3'd0: fetch_a <= row_a + {5'd0, col, 1'b0};
            3'd1: fetch_a[0] <= 1'b1;
            3'd2: char <= ram_q;
            3'd3: attr <= ram_q;
            3'd4: cur_next <= p_ctrl[1] && (blink[4] || !p_ctrl[2]) && cur_line
                              && col == p_curx && row_s == p_cury;
            default: ;
        endcase
        pixels <= {pixels[6:0], 1'b0};
        if (x[2:0] == 3'd7) begin
            pixels   <= cur_next ? 8'hFF : font_q;
            attr_now <= attr;
        end
    end

    font_ram font (
        .clk_w(clk), .we(font_we), .a_w(font_wa), .d_w(font_d),
        .clk_r(pclk), .a_r({char, line}), .q(font_q)
    );

    // ---- Colour. "pixels" belongs to position x, the outputs come one later ----
    wire [3:0] c = pixels[7] ? attr_now[3:0] : attr_now[7:4];
    reg        de = 1'b0, hsync = 1'b1, vsync = 1'b1;
    reg  [7:0] r = 8'd0, g = 8'd0, b = 8'd0;
    wire       show = p_ctrl[0];
    always @(posedge pclk) begin
        de    <= (x < 10'd640) && (y < 10'd480);
        hsync <= !(x >= 10'd656 && x < 10'd752);
        vsync <= !(y >= 10'd490 && y < 10'd492);
        r <= show ? {c[2], c[3], c[2], c[3], c[2], c[3], c[2], c[3]} : 8'd0;
        g <= show ? {c[1], c[3], c[1], c[3], c[1], c[3], c[1], c[3]} : 8'd0;
        b <= show ? {c[0], c[3], c[0], c[3], c[0], c[3], c[0], c[3]} : 8'd0;
        if (show && c == 4'd6)
            g <= 8'h55;                         // brown, not dark yellow
    end

    tmds_encoder enc0 (.clk(pclk), .de(de), .c({vsync, hsync}), .d(b), .q(tmds0));
    tmds_encoder enc1 (.clk(pclk), .de(de), .c(2'b00), .d(g), .q(tmds1));
    tmds_encoder enc2 (.clk(pclk), .de(de), .c(2'b00), .d(r), .q(tmds2));
endmodule


// 8 bits to 10 bits as in the DVI 1.0 standard, in two steps
module tmds_encoder (
    input  wire       clk,
    input  wire       de,
    input  wire [1:0] c,
    input  wire [7:0] d,
    output reg  [9:0] q
);
    function [3:0] ones(input [7:0] v);
        ones = {3'd0, v[0]} + v[1] + v[2] + v[3] + v[4] + v[5] + v[6] + v[7];
    endfunction

    // First step: as few changes between neighbours as possible
    wire       use_xnor = ones(d) > 4'd4 || (ones(d) == 4'd4 && !d[0]);
    wire [8:0] m;
    assign m[0] = d[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : chain
        assign m[i] = m[i - 1] ^ d[i] ^ use_xnor;
    end endgenerate
    assign m[8] = !use_xnor;

    reg [8:0] m1 = 9'd0;
    reg       de1 = 1'b0;
    reg [1:0] c1 = 2'b00;
    reg signed [4:0] diff = 5'sd0;              // ones minus zeros in m1[7:0]
    always @(posedge clk) begin
        m1   <= m;
        de1  <= de;
        c1   <= c;
        diff <= $signed({ones(m[7:0]), 1'b0}) - 5'sd8;
    end

    // Second step: invert when that brings ones and zeros closer to equal
    reg signed [4:0] sum = 5'sd0;
    wire balanced = (sum == 0) || (diff == 0);
    wire invert   = balanced ? !m1[8] : (sum[4] == diff[4]);
    always @(posedge clk) begin
        if (!de1) begin
            sum <= 5'sd0;
            case (c1)
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                2'b11: q <= 10'b1010101011;
            endcase
        end else begin
            q <= {invert, m1[8], m1[7:0] ^ {8{invert}}};
            if (balanced)
                sum <= invert ? sum - diff : sum + diff;
            else if (invert)
                sum <= sum + $signed({3'b000, m1[8], 1'b0}) - diff;
            else
                sum <= sum - $signed({3'b000, !m1[8], 1'b0}) + diff;
        end
    end
endmodule
