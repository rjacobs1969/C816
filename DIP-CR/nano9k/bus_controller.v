// C8161 bus controller: CPU clock, address multiplexing, MMU, SRAM control and
// start-up without a ROM chip, for a W65C816S at 3.3 V.
//
// Runs at 96 MHz: 10.4 ns per step. A CPU cycle is N steps, N = 96 / MHz, with
// PHI2 low for the first L steps and high for the rest. L is half of N; above
// 8 MHz it is up to one step more, because the address path is then the limit.
//
//   L-1   sample bank, A8-A15, R/W, VDA, VP. SRAM A13-A18 follow.
//         The converters switch from A8-A15 (U_HI) to A0-A7 (U_LO)
//   L     PHI2 rises; SRAM select falls
//   L+2   SRAM OE falls on a read (L+1 above 8 MHz)
//   L+4   sample A0-A7 and read the block RAM (L+1 above 8 MHz)
//   N     PHI2 falls, SRAM select and OE rise, writes are taken over, U_LO off
//   N+2   U_HI on (N+1 above 8 MHz)
//
// Up to 8 MHz, one converter is off before the other goes on, by the datasheet.
// Above that they switch at the same moment, and may overlap for a few ns.
//
// SRAM WE is the CPU's own R/W. So the select may only be low while PHI2 is high:
// before that the address still changes, and a write would go to a wrong place.
//
// Only block RAM cycles always run at full speed. The others keep PHI2 high for
// at least: SRAM 8 steps (register SRAMTIME), I/O and boot ROM 12 steps (125 ns).
// In an I/O cycle, 20K select falls 4 steps after PHI2 rises and data comes out
// after 8.
//
// Writes to $800000-FFFFFF go to the 20K at full speed. Its select falls 3 steps after
// PHI2 rises (together with it above 8 MHz) and rises when PHI2 falls: that tells the
// 20K that the data is right.
//
// The VIA has its own clock that never changes: 1 MHz. When the CPU uses the VIA,
// its PHI2 stays low until the next VIA clock rises, and then both rise and fall
// together. The select falls while both are low, and rises one step after the end.
//
// VPA is not used. I/O reacts only when VDA is high. Without VPA, the internal
// cycles of the CPU look like reads of instructions, which do no harm in memory.
//
// Above 8 MHz, PHI2 stays low four steps longer after an I/O cycle, so the I/O
// chip is off the data bus in time.
//
// Memory as the CPU sees it:
//   bank $00       8 pages of 8 KB, translated by the MMU, one map per task
//   $00DD00-DDFF   W65C22 VIA, 16 registers
//   $00DE00-DEFF   audio/video controller (Tang Nano 20K), 256 registers
//   $00DF00-DFFF   registers of this controller, see below
//   $00F800-FFFF   reads come from the boot ROM while CTRL bit 0 is set
//   $800000-FFFFFF video and audio memory in the 20K, write only
//   $000000-1FFF   block RAM 0
//   $002000-3FFF   block RAM 1, second port for the DMA engine
//   $004000-5FFF   block RAM 2, second port for the DMA engine
//   $006000-7FFF   block RAM 3, second port for the text display
//   $00E000-FFFF   block RAM 4, the ROM. Writes go to the SRAM below it, unless
//                  BLOCKS bit 7 is set
//                  A block that is off shows the SRAM below it. The blocks are at
//                  these CPU addresses in all tasks: the MMU only maps the SRAM
//   banks $01-$0F  SRAM, not translated
//   banks $10-$7F  nothing
//
// Registers:
//   $DF00 CTRL    bit 0 = boot ROM on (1 after reset)
//   $DF01 LED     bits 0-5, 1 = on
//   $DF02 TASK    0-15, the map used for bank 0
//   $DF03 MAPSEL  0-15, the map that $DF10-DF17 shows
//   $DF04 STATUS  read only: bit 7 = level of the IRQ line,
//                 bit 0 = the reset button was held until all LEDs lit
//   $DF05 FCTRL   flash chip: bit 0 = select, bit 1 = each read of FDATA also
//                 fetches the next byte, bit 7 = busy (read only)
//   $DF06 FDATA   write: send a byte; read: the byte that came back
//                 A byte takes 0.7 us (12 MHz)
//   $DF07 SPEED   CPU clock in MHz, 1 to 16. Works a few cycles later.
//                 Every reset goes back to BOOT_MHZ. The clock is 96 MHz divided
//                 by a whole number, so some values come out a little lower:
//                 5: 4.8   7: 6.9   9: 8.7   10: 9.6   11: 10.7
//                 13: 12   14 and 15: 13.7
//   $DF08 WDOG    write 1-255: reset the CPU unless this is written again within
//                 that many units of 11 ms; 0 = off
//                 read: 0, or after such a reset the SPEED at that moment
//   $DF09 BLOCKS  bits 0-4 = block RAM 0-4 on, bit 7 = block 4 can be written
//                 $9F after a reset
//   $DF0A SRAMTIME  2-31: PHI2 is high for at least this many steps of 10.4 ns in
//                 SRAM cycles. 8 after a reset: right for 55 ns at any speed
//   $DF0B VECTOR  bit 0 = interrupts use the table at $DFE0-DFFF; 0 after a reset
//   $DF0C NMI     write anything: NMI for the CPU, which programs cannot switch off
//   $DF0F ID      $87 (read only)
//   $DF10-DF17    SRAM page of 8 KB (0-127, from 64 on in SRAM 1) for CPU page 0-7
//                 of map MAPSEL. After reset every map is page n -> SRAM page n
//   $DF20-DF27    text display, see text_display.v
//   $DF28-DF2F    DMA engine, see psram_dma.v
//   $DFE0-DFFF    own interrupt vectors, in the order of $FFE0-FFFF. The CPU's VP pin
//                 tells when it reads a vector, so they work whatever is in memory at
//                 $FFE0-FFFF. Fill the table before you set VECTOR: a reset does not

module bus_controller #(
    parameter BOOT_MHZ     = 6,         // CPU speed after a reset, 1 to 16
    parameter RESET_CLOCKS = 1920000,   // reset length, 20 ms; at least 1000
    parameter VIA_CLOCKS   = 96,        // one cycle of the VIA clock: 1 MHz
    parameter WDOG_CLOCKS  = 1048576,   // one unit of the watchdog, 11 ms
    parameter HOLD_BIT     = 27         // long press: 2^27 clocks, 1.4 s
) (
    input  wire         clk,            // 96 MHz
    input  wire         reset_in_n,     // may change at any time

    input  wire [7:0]   mux_a,
    output reg          mux_hi_oe_n,
    output reg          mux_lo_oe_n,

    input  wire [7:0]   d_in,
    output wire [7:0]   d_out,
    output reg          d_oe,
    input  wire         cpu_rwb,
    input  wire         cpu_vda,
    input  wire         cpu_vp_n,
    input  wire         cpu_irq_n,
    output wire         nmi,            // 1 = pull the NMI line low
    (* syn_preserve = 1, keep *)
    output reg          cpu_phi2,
    output reg          cpu_res_n,

    output wire [18:13] ram_a,
    output reg  [1:0]   ram_ce_n,
    output reg          ram_oe_n,
    output reg          av_cs_n,
    output reg          via_cs_n,
    output reg          via_phi2,

    output reg  [5:0]   led,

    output reg          flash_cs_n,
    output reg          flash_clk,
    output wire         flash_mosi,
    input  wire         flash_miso,

    // Registers of the text display, $DF20-$DF27, and the DMA engine, $DF28-$DF2F
    output wire         text_wr,
    output wire         dma_wr,
    output wire [2:0]   reg_a,
    output wire [7:0]   reg_d,
    input  wire [7:0]   text_q,         // one step after reg_a
    input  wire [7:0]   dma_q,

    // Second ports of block RAM 1 and 2 (DMA) and 3 (text display)
    input  wire         b1_clk, b1_en, b1_we,
    input  wire [12:0]  b1_addr,
    input  wire [7:0]   b1_d,
    output wire [7:0]   b1_q,
    input  wire         b2_clk, b2_en, b2_we,
    input  wire [12:0]  b2_addr,
    input  wire [7:0]   b2_d,
    output wire [7:0]   b2_q,
    input  wire         b3_clk, b3_en, b3_we,
    input  wire [12:0]  b3_addr,
    input  wire [7:0]   b3_d,
    output wire [7:0]   b3_q
);
    // ---- Reset: keep the CPU in reset while the clock runs ----
    reg [1:0]  rst_sync = 2'b00;
    reg [20:0] rst_cnt  = 21'd0;
    reg        rst_end  = 1'b0;
    reg        run      = 1'b0;
    reg        wdog_hit = 1'b0;
    reg        long_press = 1'b0;
    reg [HOLD_BIT:0] held = 0;
    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], reset_in_n};
        rst_end  <= (rst_cnt == RESET_CLOCKS);
        if (rst_sync[1])
            held <= 0;
        else if (!held[HOLD_BIT])
            held <= held + 1'b1;
        if (held[HOLD_BIT])
            long_press <= 1'b1;
        else if (!rst_sync[1] || wdog_hit)
            long_press <= 1'b0;
        if (!rst_sync[1] || wdog_hit) begin
            rst_cnt <= 21'd0;
            run     <= 1'b0;
        end else if (rst_end)
            run <= 1'b1;
        else
            rst_cnt <= rst_cnt + 21'd1;
    end

    // ---- What the CPU wants in this cycle ----
    reg [7:0] bank = 8'd0, page = 8'd0, low = 8'd0;
    reg       read = 1'b1, valid = 1'b0, data = 1'b0;

    reg       rom_on = 1'b1;
    reg [3:0] task_id = 4'd0, mapsel = 4'd0;
    reg [4:0] blocks = 5'h1F;
    reg       rom_write = 1'b1;
    reg [4:0] sram_time = 5'd8;
    reg       vec_on = 1'b0;
    reg [2:0] nmi_cnt = 3'd0;

    wire bank0  = (bank == 8'h00);
    wire is_via = data && bank0 && (page == 8'hDD);
    wire is_av  = data && bank0 && (page == 8'hDE);
    wire is_reg = data && bank0 && (page == 8'hDF);
    wire is_rom = valid && bank0 && (page[7:3] == 5'b11111) && rom_on && read;
    wire is_vid = data && bank[7] && !read;
    wire is_io  = is_via || is_av || is_reg || is_rom;
    wire in_block = !page[7] ? blocks[page[6:5]]
                             : (page[6:5] == 2'b11) && blocks[4] && (read || rom_write);
    wire is_block = valid && bank0 && in_block && !is_rom;
    wire is_ram = valid && (bank[7:4] == 4'h0) && !is_io && !is_block;

    // ---- MMU: 16 maps of 8 pages, in LUT RAM so it answers at once ----
    reg [6:0] map_a [0:127];            // for the SRAM address
    reg [6:0] map_b [0:127];            // same contents, for reading back
    reg       map_we = 1'b0;
    reg [6:0] map_wa = 7'd0, map_wd = 7'd0;
    always @(posedge clk) if (map_we) begin
        map_a[map_wa] <= map_wd;
        map_b[map_wa] <= map_wd;
    end
    wire [6:0] mapped   = map_a[{task_id, page[7:5]}];
    wire [6:0] ram_page = bank0 ? mapped : {bank[3:0], page[7:5]};

    assign ram_a    = ram_page[5:0];

    // ---- CPU speed ----
    function [6:0] steps(input [4:0] mhz);      // 96 / MHz, rounded up
        case (mhz)
            5'd0, 5'd1:   steps = 7'd96;
            5'd2:         steps = 7'd48;
            5'd3:         steps = 7'd32;
            5'd4:         steps = 7'd24;
            5'd5:         steps = 7'd20;
            5'd6:         steps = 7'd16;
            5'd7:         steps = 7'd14;
            5'd8:         steps = 7'd12;
            5'd9:         steps = 7'd11;
            5'd10:        steps = 7'd10;
            5'd11:        steps = 7'd9;
            5'd12, 5'd13: steps = 7'd8;
            5'd14, 5'd15: steps = 7'd7;
            default:      steps = 7'd6;
        endcase
    endfunction

    function [5:0] low_steps(input [6:0] n);    // of those, with PHI2 low
        low_steps = (n < 7'd12) ? (n + 7'd2) >> 1 : (n + 7'd1) >> 1;
    endfunction

    localparam [6:0] BOOT_STEPS = steps(BOOT_MHZ);
    localparam [5:0] BOOT_LOW   = low_steps(BOOT_STEPS);
    localparam [5:0] BOOT_HIGH  = BOOT_STEPS - BOOT_LOW;
    localparam [5:0] IO_LAST    = 6'd11;        // PHI2 high for I/O: 12 steps

    reg  [4:0] speed     = BOOT_MHZ;
    reg  [6:0] new_steps = BOOT_STEPS;
    reg  [5:0] rise_at   = BOOT_LOW - 1;     // last step with PHI2 low
    reg  [5:0] sample_at = BOOT_LOW - 2;
    reg  [5:0] high_last = BOOT_HIGH - 1;              // last step with PHI2 high
    reg  [5:0] io_last   = (BOOT_HIGH <= IO_LAST) ? IO_LAST : BOOT_HIGH - 1;
    reg  [5:0] ram_last  = (BOOT_HIGH <= 8) ? 6'd7 : BOOT_HIGH - 1;
    reg        fast      = (BOOT_STEPS < 7'd12);
    reg        fastest   = (BOOT_STEPS < 7'd7);
    reg  [5:0] new_low   = BOOT_LOW, new_high = BOOT_HIGH;
    always @(posedge clk) begin
        new_steps <= steps(speed);
        new_low   <= low_steps(new_steps);
        new_high  <= new_steps - low_steps(new_steps);
    end

    // ---- Cycle timing ----
    // cpu_phi2 is a copy of "high" that only feeds the pin. All bus outputs can
    // then sit in the pin's own register and change at the same moment. In the
    // Gowin IDE keep Place & Route > "Place output register to IOB" on.
    reg  [5:0] step = 6'd0;
    reg  [2:0] pause = 3'd0;            // extra steps before the next cycle
    reg        via = 1'b0, io = 1'b0, vid = 1'b0, ram = 1'b0, block = 1'b0;
    reg  [5:0] last = 6'd63;            // known one step after PHI2 rises, never 0
    reg        cycle_end = 1'b0;        // this is the last step of the cycle
    (* syn_preserve = 1, keep *) reg high = 1'b0;
    wire       take      = high && (step == (fast ? 6'd0 : 6'd3));   // A0-A7 are there
    // VIA clock
    reg  [7:0] via_cnt  = 8'd0;
    reg        via_rise = 1'b0, via_fall = 1'b0;    // via_phi2 changes at the next step
    reg        via_open = 1'b0;                     // time to select the VIA
    reg        via_sel  = 1'b0;
    always @(posedge clk) begin
        via_cnt  <= via_fall ? 8'd0 : via_cnt + 8'd1;
        via_rise <= (via_cnt == VIA_CLOCKS / 2 - 2);
        via_fall <= (via_cnt == VIA_CLOCKS - 2);
        via_open <= (via_cnt >= 2 && via_cnt < VIA_CLOCKS / 2 - 6);
        if (via_rise) via_phi2 <= 1'b1;
        if (via_fall) via_phi2 <= 1'b0;
    end

    wire       rise      = !high && (step == rise_at);

    initial begin
        cpu_phi2 = 1'b0;    cpu_res_n = 1'b0;
        mux_hi_oe_n = 1'b1; mux_lo_oe_n = 1'b1;
        ram_ce_n = 2'b11;   ram_oe_n = 1'b1;    av_cs_n = 1'b1;
        via_cs_n = 1'b1;    via_phi2 = 1'b0;
        d_oe = 1'b0;        led = 6'd0;
    end

    // cycle_end is worked out one step ahead. After step 0 only a cycle with two
    // steps can end; after that, "last" is known.
    wire [5:0] next_step = step + 6'd1;
    always @(posedge clk)
        if (!high || cycle_end)
            cycle_end <= 1'b0;
        else if (via)
            cycle_end <= via_sel && cpu_phi2 && (via_cnt == VIA_CLOCKS - 2);
        else if (step == 6'd0)
            cycle_end <= !io && (ram ? (ram_last == 6'd1) : (high_last == 6'd1));
        else
            cycle_end <= (next_step == last);

    always @(posedge clk) begin
        if (pause != 3'd0)
            pause <= pause - 3'd1;
        else if (!(via && step == 6'd20))       // a VIA cycle can take long
            step <= next_step;
        if (!high) begin
            if (step == 6'd0)
                via_cs_n    <= 1'b1;    // kept low until after PHI2 fell
            if (step == (fast ? 6'd0 : 6'd1))
                mux_hi_oe_n <= 1'b0;
            if (step == sample_at) begin
                bank  <= d_in;
                page  <= mux_a;
                if (!cpu_vp_n && vec_on)
                    page[5] <= 1'b0;        // own vectors: $FFE0-FFFF becomes $DFE0-DFFF
                read  <= cpu_rwb;
                valid <= cpu_res_n;
                data  <= cpu_vda && cpu_res_n;
                mux_hi_oe_n <= 1'b1;
                mux_lo_oe_n <= !fast;
            end
            if (rise) begin
                step        <= 6'd0;
                high        <= 1'b1;
                av_cs_n     <= !(is_vid && fast);
                vid         <= is_vid;
                cpu_phi2    <= !is_via;     // the VIA case is below
                via         <= is_via;
                io          <= is_io;
                ram         <= is_ram;
                block       <= is_block;
                ram_ce_n    <= !(is_ram && (read || run)) ? 2'b11 : ram_page[6] ? 2'b01 : 2'b10;
                cpu_res_n   <= run;
            end
        end else begin
            if (step == 6'd0) begin
                last        <= via ? 6'd63 : io ? io_last : ram ? ram_last : high_last;
                mux_lo_oe_n <= 1'b0;
            end
            if (via && via_open && !via_sel) begin
                via_cs_n <= 1'b0;
                via_sel  <= 1'b1;
            end
            if (via_sel && via_rise)
                cpu_phi2 <= 1'b1;
            if (step == (fast ? 6'd0 : 6'd1))
                ram_oe_n <= !(ram && read);
            if (take)
                low <= mux_a;
            if (step == (fastest ? 6'd0 : fast ? 6'd1 : 6'd2) && block && read)
                d_oe <= 1'b1;
            if (step == 6'd2 && vid)
                av_cs_n <= 1'b0;
            if (step == 6'd3 && io)
                av_cs_n <= !is_av;
            if (step == 6'd7 && io)
                d_oe <= (is_reg || is_rom) && read;
            if (cycle_end) begin
                step     <= 6'd0;
                high     <= 1'b0;
                cpu_phi2 <= 1'b0;
                ram_oe_n <= 1'b1;
                ram_ce_n <= 2'b11;
                av_cs_n  <= 1'b1;
                d_oe     <= 1'b0;
                mux_lo_oe_n <= 1'b1;
                last     <= 6'd63;
                via      <= 1'b0;
                via_sel  <= 1'b0;
                // A new speed starts with a whole cycle
                rise_at   <= new_low - 6'd1;
                sample_at <= new_low - 6'd2;
                high_last <= new_high - 6'd1;
                pause     <= (io && fast) ? 3'd4 : 3'd0;
                io_last   <= (new_high <= IO_LAST) ? IO_LAST : new_high - 6'd1;
                ram_last  <= (new_high <= sram_time) ? sram_time - 6'd1 : new_high - 6'd1;
                fast      <= (new_steps < 7'd12);
                fastest   <= (new_steps < 7'd7);
            end
        end
    end

    // ---- Registers: act one step after the CPU cycle ----
    reg       wr = 1'b0, rd = 1'b0;
    reg [7:0] wd = 8'd0;
    always @(posedge clk) begin
        wr <= cycle_end && is_reg && !read;
        rd <= cycle_end && is_reg && read;
        wd <= d_in;
    end

    // While the CPU is in reset, fill all maps with page n -> page n
    always @(posedge clk) begin
        map_we <= !cpu_res_n || (wr && low[7:3] == 5'b00010);
        map_wa <= !cpu_res_n ? rst_cnt[6:0] : {mapsel, low[2:0]};
        map_wd <= !cpu_res_n ? {4'h0, rst_cnt[2:0]} : wd[6:0];
    end

    always @(posedge clk) begin
        if (!cpu_res_n) begin
            rom_on  <= 1'b1;
            led     <= {6{long_press}};
            task_id <= 4'd0;
            mapsel  <= 4'd0;
            speed   <= BOOT_MHZ;
            blocks  <= 5'h1F;
            rom_write <= 1'b1;
            sram_time <= 5'd8;
            vec_on    <= 1'b0;
            nmi_cnt   <= 3'd0;
        end else begin
            if (cycle_end && nmi_cnt != 3'd0)
                nmi_cnt <= nmi_cnt - 3'd1;
            if (wr) case (low)
                8'h00: rom_on  <= wd[0];
                8'h01: led     <= wd[5:0];
                8'h02: task_id <= wd[3:0];
                8'h03: mapsel  <= wd[3:0];
                8'h07: speed   <= (wd == 8'd0) ? 5'd1 : (wd > 8'd16) ? 5'd16 : wd[4:0];
                8'h09: {rom_write, blocks} <= {wd[7], wd[4:0]};
                8'h0A: sram_time <= (wd < 8'd2) ? 5'd2 : (wd > 8'd31) ? 5'd31 : wd[4:0];
                8'h0B: vec_on  <= wd[0];
                8'h0C: nmi_cnt <= 3'd4;         // low for 4 CPU cycles
                default: ;
            endcase
        end
    end
    assign nmi = (nmi_cnt != 3'd0);

    // Own interrupt vectors
    reg [7:0] vec_ram [0:31];
    reg [7:0] vec_q = 8'h00;
    always @(posedge clk) begin
        if (wr && low[7:5] == 3'b111) vec_ram[low[4:0]] <= wd;
        vec_q <= vec_ram[low[4:0]];
    end

    assign text_wr = wr && low[7:3] == 5'b00100;
    assign dma_wr  = wr && low[7:3] == 5'b00101;
    assign reg_a   = low[2:0];
    assign reg_d   = wd;

    // ---- Watchdog ----
    reg [7:0]  wdog_left  = 8'd0;
    reg [20:0] wdog_div   = 21'd0;
    reg        wdog_tick  = 1'b0;
    reg [4:0]  wdog_speed = 5'd0;
    always @(posedge clk) begin
        wdog_hit  <= 1'b0;
        wdog_tick <= (wdog_div == WDOG_CLOCKS - 2);
        wdog_div  <= wdog_tick ? 21'd0 : wdog_div + 21'd1;
        if (!cpu_res_n)
            wdog_left <= 8'd0;
        else if (wr && low == 8'h08) begin
            wdog_left <= wd;
            wdog_div  <= 21'd0;
        end else if (wdog_tick && wdog_left != 8'd0) begin
            wdog_left <= wdog_left - 8'd1;
            if (wdog_left == 8'd1) begin
                wdog_hit   <= 1'b1;
                wdog_speed <= speed;
            end
        end
        if (!rst_sync[1])
            wdog_speed <= 5'd0;
    end

    // ---- Flash chip: SPI mode 0, eight steps per bit ----
    reg  [6:0] spi_left = 7'd0;         // steps to go
    reg  [7:0] spi_data = 8'd0;
    reg        spi_next = 1'b0, spi_bit = 1'b0;
    wire       spi_busy = (spi_left != 0);
    assign     flash_mosi = spi_data[7];
    initial begin flash_cs_n = 1'b1; flash_clk = 1'b0; end

    always @(posedge clk) begin
        if (!cpu_res_n) begin
            flash_cs_n <= 1'b1;
            flash_clk  <= 1'b0;
            spi_left   <= 7'd0;
            spi_next   <= 1'b0;
        end else begin
            if (spi_busy) begin
                spi_left <= spi_left - 7'd1;
                if (spi_left[2:0] == 3'd5) begin
                    flash_clk <= 1'b1;
                    spi_bit   <= flash_miso;
                end
                if (spi_left[2:0] == 3'd1) begin
                    flash_clk <= 1'b0;
                    spi_data  <= {spi_data[6:0], spi_bit};
                end
            end else if ((wr || (rd && spi_next)) && low == 8'h06) begin
                spi_left <= 7'd64;
                if (wr) spi_data <= wd;
            end
            if (wr && low == 8'h05) begin
                flash_cs_n <= !wd[0];
                spi_next   <= wd[1];
            end
        end
    end

    // ---- Reading: two steps for the registers, one for the ROM, one to choose ----
    reg [1:0] irq_sync = 2'b11;
    always @(posedge clk) irq_sync <= {irq_sync[0], cpu_irq_n};

    // Two halves, so that the choice is fast enough: $DF00-DF0F and the rest
    reg [6:0] map_q  = 7'h00;
    reg [7:0] reg_lo = 8'h00, reg_hi = 8'h00;
    reg       is_lo  = 1'b0;
    always @(posedge clk) begin
        map_q <= map_b[{mapsel, low[2:0]}];
        is_lo <= (low[7:4] == 4'h0);
        case (low[3:0])
            4'h0:    reg_lo <= {7'd0, rom_on};
            4'h1:    reg_lo <= {2'd0, led};
            4'h2:    reg_lo <= {4'd0, task_id};
            4'h3:    reg_lo <= {4'd0, mapsel};
            4'h4:    reg_lo <= {irq_sync[1], 6'd0, long_press};
            4'h5:    reg_lo <= {spi_busy, 5'd0, spi_next, !flash_cs_n};
            4'h6:    reg_lo <= spi_data;
            4'h7:    reg_lo <= {3'd0, speed};
            4'h8:    reg_lo <= {3'd0, wdog_speed};
            4'h9:    reg_lo <= {rom_write, 2'd0, blocks};
            4'hA:    reg_lo <= {3'd0, sram_time};
            4'hB:    reg_lo <= {7'd0, vec_on};
            4'hF:    reg_lo <= 8'h87;
            default: reg_lo <= 8'h00;
        endcase
        casez (low[7:3])
            5'b00010: reg_hi <= {1'b0, map_q};
            5'b00100: reg_hi <= text_q;
            5'b00101: reg_hi <= dma_q;
            5'b111??: reg_hi <= vec_q;
            default:  reg_hi <= 8'h00;
        endcase
    end

    wire [7:0] rom_q;
    boot_rom rom (.clk(clk), .a({page[2:0], low}), .q(rom_q));

    reg [7:0] d_slow = 8'd0;
    always @(posedge clk) d_slow <= is_rom ? rom_q : is_lo ? reg_lo : reg_hi;

    // ---- Block RAM: read when A0-A7 arrive, written one step after the cycle ----
    reg         block_wr = 1'b0;
    always @(posedge clk) block_wr <= cycle_end && block && !read;
    wire [12:0] block_a = {page[4:0], block_wr ? low : mux_a};
    wire [4:0]  sel     = page[7] ? 5'b10000 : 5'b00001 << page[6:5];
    wire [4:0]  block_en = sel & {5{take || block_wr}};
    wire [7:0]  q0, q1, q2, q3, q4;

    block_ram block0 (.clk_a(clk), .en_a(block_en[0]), .we_a(block_wr), .addr_a(block_a), .d_a(wd), .q_a(q0),
        .clk_b(clk), .en_b(1'b0), .we_b(1'b0), .addr_b(13'd0), .d_b(8'd0), .q_b());
    block_ram block1 (.clk_a(clk), .en_a(block_en[1]), .we_a(block_wr), .addr_a(block_a), .d_a(wd), .q_a(q1),
        .clk_b(b1_clk), .en_b(b1_en), .we_b(b1_we), .addr_b(b1_addr), .d_b(b1_d), .q_b(b1_q));
    block_ram block2 (.clk_a(clk), .en_a(block_en[2]), .we_a(block_wr), .addr_a(block_a), .d_a(wd), .q_a(q2),
        .clk_b(b2_clk), .en_b(b2_en), .we_b(b2_we), .addr_b(b2_addr), .d_b(b2_d), .q_b(b2_q));
    block_ram block3 (.clk_a(clk), .en_a(block_en[3]), .we_a(block_wr), .addr_a(block_a), .d_a(wd), .q_a(q3),
        .clk_b(b3_clk), .en_b(b3_en), .we_b(b3_we), .addr_b(b3_addr), .d_b(b3_d), .q_b(b3_q));
    block_ram block4 (.clk_a(clk), .en_a(block_en[4]), .we_a(block_wr), .addr_a(block_a), .d_a(wd), .q_a(q4),
        .clk_b(clk), .en_b(1'b0), .we_b(1'b0), .addr_b(13'd0), .d_b(8'd0), .q_b());

    assign d_out = io ? d_slow : page[7] ? q4
                 : page[6] ? (page[5] ? q3 : q2) : (page[5] ? q1 : q0);
endmodule
