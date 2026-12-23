// C8161, Tang Nano 20K: controller for the 8 MB SDRAM inside the FPGA
//
// clk is 108 MHz. The SDRAM runs at half of that, 54 MHz: every command is on the
// pins for two clocks, and the SDRAM takes it in the middle. That leaves 9 ns on
// both sides, so no clock phase has to be tuned.
//
// Two users. Each keeps its request up until it is taken:
//   write: one byte. Takes 74 ns
//   read:  32 bytes from an address that is a multiple of 32, as 8 words of 32 bits
//          (lowest address in bits 0-7). Takes 204 ns, the first word comes after
//          about 80 ns. For video and audio. Reads go before writes
//
// Times of the datasheet (Gowin DS226: 166 MHz grade, like the EtronTech EM638325-6):
//   tRCD 18 ns, tRP 18 ns, tRC 60 ns, tWR 2 clocks, 4096 refreshes in 64 ms

module sdram #(
    parameter INIT_CLOCKS    = 22000,   // 200 us after power-up
    parameter REFRESH_CLOCKS = 1600     // 14.8 us. The SDRAM needs one every 15.6 us
) (
    input  wire         clk,
    input  wire         clk_ok,         // low: clk is not stable yet

    input  wire         wr_valid,
    input  wire [22:0]  wr_addr,
    input  wire [7:0]   wr_data,
    output reg          wr_taken = 1'b0,

    input  wire         rd_valid,
    input  wire [22:5]  rd_addr,
    output reg          rd_taken = 1'b0,
    output reg          rd_ready = 1'b0,    // high for one clock per word
    output reg  [31:0]  rd_data  = 32'd0,

    output reg          sd_clk   = 1'b0,
    output reg          sd_ras_n = 1'b1,
    output reg          sd_cas_n = 1'b1,
    output reg          sd_we_n  = 1'b1,
    output reg  [1:0]   sd_ba    = 2'd0,
    output reg  [10:0]  sd_a     = 11'd0,
    output reg  [3:0]   sd_dqm   = 4'hF,
    output reg  [31:0]  sd_d_out = 32'd0,
    output reg          sd_d_oe  = 1'b0,
    input  wire [31:0]  sd_d_in
);
    localparam [2:0] NOP = 3'b111, ACTIVATE = 3'b011, READ = 3'b101, WRITE = 3'b100,
                     PRECHARGE = 3'b010, REFRESH = 3'b001, SET_MODE = 3'b000;
    // Single writes, CAS latency 2, reads of 8 words in a row
    localparam [10:0] MODE = 11'b0_1_00_010_0_011;

    localparam [2:0] S_POWER = 3'd0, S_REFRESH = 3'd1, S_MODE = 3'd2,
                     S_IDLE = 3'd3, S_READ = 3'd4, S_WRITE = 3'd5;

    // A slot is one SDRAM clock. Commands change when it begins, together with the
    // falling edge of sd_clk
    reg half = 1'b0;
    always @(posedge clk) begin
        half   <= !half;
        sd_clk <= !half;
    end

    reg [14:0] init_left = INIT_CLOCKS;
    reg        init_done = 1'b0;
    always @(posedge clk) begin
        if (!clk_ok)
            init_left <= INIT_CLOCKS;
        else if (init_left != 15'd0)
            init_left <= init_left - 15'd1;
        init_done <= clk_ok && (init_left == 15'd0);
    end

    reg [2:0]  state = S_POWER;
    reg [3:0]  left  = 4'd0;            // slots to wait before the next command
    reg [2:0]  first = 3'd7;            // 8 refreshes at the start
    reg [10:0] timer = 11'd0;
    reg        due   = 1'b0;            // time for a refresh
    reg [7:0]  column = 8'd0, data = 8'd0;
    reg [1:0]  lane = 2'd0;
    reg [19:0] catch_at = 20'd0;        // bit n: take a word n + 1 clocks from now

    always @(posedge clk) begin
        wr_taken <= 1'b0;
        rd_taken <= 1'b0;
        catch_at <= catch_at >> 1;
        if (timer == REFRESH_CLOCKS - 1) begin
            timer <= 11'd0;
            due   <= 1'b1;
        end else
            timer <= timer + 11'd1;

        if (half) begin
            {sd_ras_n, sd_cas_n, sd_we_n} <= NOP;
            sd_dqm  <= 4'h0;
            sd_d_oe <= 1'b0;
            if (left != 4'd0)
                left <= left - 4'd1;
            else case (state)
                S_POWER: if (init_done) begin
                    {sd_ras_n, sd_cas_n, sd_we_n} <= PRECHARGE;
                    sd_a[10] <= 1'b1;                       // all banks
                    left     <= 4'd1;
                    state    <= S_REFRESH;
                end
                S_REFRESH: begin
                    {sd_ras_n, sd_cas_n, sd_we_n} <= REFRESH;
                    left  <= 4'd3;                          // tRC
                    first <= first - 3'd1;
                    if (first == 3'd0) state <= S_MODE;
                end
                S_MODE: begin
                    {sd_ras_n, sd_cas_n, sd_we_n} <= SET_MODE;
                    sd_ba <= 2'd0;
                    sd_a  <= MODE;
                    left  <= 4'd2;
                    state <= S_IDLE;
                end
                S_IDLE:
                    if (due) begin
                        {sd_ras_n, sd_cas_n, sd_we_n} <= REFRESH;
                        due  <= 1'b0;
                        left <= 4'd3;                       // tRC
                    end else if (rd_valid) begin
                        {sd_ras_n, sd_cas_n, sd_we_n} <= ACTIVATE;
                        {sd_a, sd_ba, column} <= {rd_addr, 3'd0};
                        rd_taken <= 1'b1;
                        state    <= S_READ;
                    end else if (wr_valid) begin
                        {sd_ras_n, sd_cas_n, sd_we_n} <= ACTIVATE;
                        {sd_a, sd_ba, column, lane} <= wr_addr;
                        data     <= wr_data;
                        wr_taken <= 1'b1;
                        state    <= S_WRITE;
                    end
                S_READ: begin
                    {sd_ras_n, sd_cas_n, sd_we_n} <= READ;
                    sd_a     <= {3'b100, column};           // A10: precharge afterwards
                    catch_at <= 20'hAAAA0;
                    left     <= 4'd9;                       // 8 words and tRP, and one to
                    state    <= S_IDLE;                     // free the data lines
                end
                S_WRITE: begin
                    {sd_ras_n, sd_cas_n, sd_we_n} <= WRITE;
                    sd_a     <= {3'b100, column};
                    sd_dqm   <= ~(4'b0001 << lane);
                    sd_d_out <= {4{data}};
                    sd_d_oe  <= 1'b1;
                    left     <= 4'd2;                       // tWR and tRP
                    state    <= S_IDLE;
                end
                default: state <= S_POWER;
            endcase
        end
    end

    // Each word is valid for about one slot. The falling edge of clk is in its middle
    reg [31:0] caught = 32'd0;
    always @(negedge clk) caught <= sd_d_in;
    always @(posedge clk) begin
        rd_ready <= catch_at[0];
        if (catch_at[0]) rd_data <= caught;
    end
endmodule
