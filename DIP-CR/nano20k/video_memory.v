// C8161, Tang Nano 20K: the 8 MB of video and audio memory
//
// The CPU can only write, at full speed. Its writes wait in a FIFO of 512 until the
// SDRAM has time. If the FIFO is full, a write is lost and "lost" goes high.
// Video and audio read through the other side, see sdram.v.

module video_memory #(
    parameter INIT_CLOCKS = 22000
) (
    input  wire         clk,            // 108 MHz
    input  wire         clk_ok,

    input  wire         push,           // one clock per write
    input  wire [22:0]  push_addr,
    input  wire [7:0]   push_data,
    output wire         waiting,        // some writes are not in the SDRAM yet
    output reg          lost = 1'b0,
    input  wire         clear_lost,

    input  wire         rd_valid,
    input  wire [22:5]  rd_addr,
    output wire         rd_taken,
    output wire         rd_ready,
    output wire [31:0]  rd_data,

    output wire         sd_clk, sd_ras_n, sd_cas_n, sd_we_n,
    output wire [1:0]   sd_ba,
    output wire [10:0]  sd_a,
    output wire [3:0]   sd_dqm,
    output wire [31:0]  sd_d_out,
    output wire         sd_d_oe,
    input  wire [31:0]  sd_d_in
);
    (* no_rw_check, ram_style = "block", syn_ramstyle = "block_ram" *) reg [30:0] fifo [0:511];
    reg  [9:0]  in = 10'd0, out = 10'd0;
    reg  [30:0] next = 31'd0;
    reg         next_ok = 1'b0;
    wire        taken;
    wire        full = (in == {!out[9], out[8:0]});
    assign waiting = (in != out);

    always @(posedge clk) begin
        if (push && !full) begin
            fifo[in[8:0]] <= {push_addr, push_data};
            in <= in + 10'd1;
        end
        if (push && full)
            lost <= 1'b1;
        else if (clear_lost)
            lost <= 1'b0;

        next    <= fifo[out[8:0]];
        next_ok <= waiting && !taken;
        if (taken) out <= out + 10'd1;
    end

    sdram #(.INIT_CLOCKS(INIT_CLOCKS)) sdram (
        .clk(clk), .clk_ok(clk_ok),
        .wr_valid(next_ok), .wr_addr(next[30:8]), .wr_data(next[7:0]), .wr_taken(taken),
        .rd_valid(rd_valid), .rd_addr(rd_addr), .rd_taken(rd_taken), .rd_ready(rd_ready), .rd_data(rd_data),
        .sd_clk(sd_clk), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a),
        .sd_dqm(sd_dqm), .sd_d_out(sd_d_out), .sd_d_oe(sd_d_oe), .sd_d_in(sd_d_in));
endmodule
