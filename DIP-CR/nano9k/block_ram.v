// 8 KB of block RAM with two independent ports (4 of the 26 blocks).
// Data comes out one clock after the address. Do not write an address on one port
// while the other port reads or writes it: the result is undefined (no_rw_check).
module block_ram (
    input  wire        clk_a,
    input  wire        en_a,
    input  wire        we_a,
    input  wire [12:0] addr_a,
    input  wire [7:0]  d_a,
    output reg  [7:0]  q_a,

    input  wire        clk_b,
    input  wire        en_b,
    input  wire        we_b,
    input  wire [12:0] addr_b,
    input  wire [7:0]  d_b,
    output reg  [7:0]  q_b
);
    (* no_rw_check, ram_style = "block", syn_ramstyle = "block_ram" *) reg [7:0] mem [0:8191];
    always @(posedge clk_a) if (en_a) begin
        if (we_a) mem[addr_a] <= d_a;
        else      q_a <= mem[addr_a];
    end
    always @(posedge clk_b) if (en_b) begin
        if (we_b) mem[addr_b] <= d_b;
        else      q_b <= mem[addr_b];
    end
endmodule
