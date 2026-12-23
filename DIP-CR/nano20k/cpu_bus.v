// C8161, Tang Nano 20K: the CPU bus. Active when the 9K selects the 20K.
//
// Two SN74LVC245AN on 3.3 V bring the address in on 8 pins, just like on the 9K:
//   mux_hi_oe_n low:  mux_a = A8-A15, and the data bus carries the bank (A16-A23)
//   mux_hi_oe_n high: mux_a = A0-A7, data bus = data
// The 9K can only decide about av_cs_n after it has seen bank and A8-A15. So the 20K
// stores those in every cycle, also when the cycle turns out to be for another chip.
//
//   start: a cycle for the 20K begins. addr and write are right from here on.
//          For a read, rdata must be right within 20 ns: enough for a block RAM
//   done:  the cycle is over. For a write, wdata is right now
//
// clk needs no relation to the CPU clock, but must be 100 MHz or more. It is 108 MHz.
// The address is the CPU's own, before the MMU of the 9K. The 9K selects the 20K for
// $00DE00-$00DEFF, and for writes to $800000-$FFFFFF. Those run at full speed: use
// addr and wdata at done.

module cpu_bus (
    input  wire         clk,
    input  wire [7:0]   mux_a,
    input  wire         mux_hi_oe_n,
    input  wire         av_cs_n,
    input  wire         cpu_rwb,
    input  wire [7:0]   d_in,
    output wire [7:0]   d_out,
    output wire         d_oe,

    output reg          start = 1'b0,
    output reg          done  = 1'b0,
    output reg          write = 1'b0,
    output wire [23:0]  addr,
    output reg  [7:0]   wdata = 8'd0,
    input  wire [7:0]   rdata
);
    // Straight from the pins, so that the data bus is free in time
    assign d_oe  = !av_cs_n && cpu_rwb;
    assign d_out = rdata;

    // The last samples of all pins; s0 can be undecided. s1 is safe to use
    reg [18:0] s0 = {19{1'b1}}, s1 = {19{1'b1}}, s2 = {19{1'b1}}, s3 = {19{1'b1}};
    always @(posedge clk) begin
        s0 <= {av_cs_n, mux_hi_oe_n, cpu_rwb, d_in, mux_a};
        s1 <= s0;
        s2 <= s1;
        s3 <= s2;
    end

    reg [15:0] high = 16'd0;            // bank and A8-A15
    reg [7:0]  low  = 8'd0;
    reg        got_high = 1'b0;         // only for the simulation
    assign addr = {high, low};
    always @(posedge clk) begin
        got_high <= s2[17] && !s3[17];
        start    <= !s1[18] && s2[18];
        done     <= s2[18] && !s3[18];
        if (s2[17] && !s3[17])          // the 9K reads them at this same edge
            high <= s3[15:0];
        if (s2[18] && s3[18]) begin     // follow until av_cs_n is low, keep until after done
            low   <= s1[7:0];
            write <= !s1[16];
        end
        if (s2[18] && !s3[18])          // the last sample with av_cs_n low
            wdata <= s3[15:8];
    end
endmodule
