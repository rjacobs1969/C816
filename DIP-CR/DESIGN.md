# C816 DIP-CR: design facts and decisions

Everything that was decided or found out about this computer, with the reasons, so that anyone
can go on from here without the history. State: 24 December 2026.

**Status: everything is simulated and built with the open-source tools. Nothing has run on real
hardware, and nothing has been built in the Gowin IDE yet.**

Where the details are:

| Subject | File |
|---|---|
| Wiring | `kicad/DIP-CR.pdf`, and the KiCad 10 project next to it |
| Check of the wiring, script that drew the schematic | `kicad/tools/` |
| Pins of the 9K and the 20K | `nano9k_system.cst`, `nano20k_av.cst` |
| Building, first power-up, speed test, ROMs | `nano9k/README.md` |
| Memory map and registers of the 9K | top of `nano9k/bus_controller.v`, `text_display.v`, `psram_dma.v` |
| Video memory, registers of the 20K | `nano20k/README.md`, top of `nano20k/nano20k_top.v` and `sdram.v` |

If this file and the code differ, the code is right.

## Goals
- A computer around a real W65C816S (DIP), at 3.3 V.
- **A novice can build it:** only DIP and other through-hole parts, and no changes to the Tang Nano
  boards (so no removing of capacitors).
- The CPU speed can be set from 1 to 16 MHz, on purpose beyond the datasheets, to find out how fast
  real chips go. A later version is to get faster logic and SRAM.

## Main parts
| Part | Job |
|---|---|
| U1 W65C816S6TPG-14 | CPU |
| A1 Tang Nano 9K | System controller: clocks, reset, MMU, SRAM control, 40 KB block RAM, ROM loader, text display on its HDMI, DMA to its 8 MB PSRAM |
| A2 Tang Nano 20K | Audio and video on its HDMI and amplifier, 8 MB SDRAM as video and audio memory, USB keyboard, SD card |
| U2, U3 SN74LVC245AN on 1.8 V | CPU address, multiplexed, to the 9K |
| U8, U9 SN74LVC245AN on 3.3 V | The same for the 20K |
| U4, U5 AS6C4008-55 | SRAM, 512 KB each, only for the CPU. U5 is optional |
| U6 W65C22S6TPG-14 | VIA, 20 I/O lines on J1 |
| U7 MCP1700-1802E/TO | 1.8 V for U2 and U3 |

All chips run on the 3.3 V of the 9K. Nothing accepts 5 V, except the USB socket and the 5V pins.
The 3.3 V pins of the two Nanos are not connected to each other; their grounds are.

## Memory as the CPU sees it
| Address | What |
|---|---|
| `$000000-1FFF` | Block RAM 0: zero page and stack |
| `$002000-3FFF`, `$004000-5FFF` | Block RAM 1 and 2, second port for the DMA engine |
| `$006000-7FFF` | Block RAM 3, second port for the text display |
| `$008000-DCFF` | SRAM, through the MMU |
| `$00DD00-DDFF` | VIA |
| `$00DE00-DEFF` | 20K: `$DE00` ID (`$20`), `$DE01` state of the FIFO |
| `$00DF00-DFFF` | Registers of the 9K |
| `$00E000-FFFF` | Block RAM 4: the ROM, write protected by the loader |
| `$010000-0FFFFF` | SRAM, not translated |
| `$100000-7FFFFF` | Nothing |
| `$800000-FFFFFF` | Video and audio memory (SDRAM of the 20K), **write only** |

- MMU: 16 maps ("tasks") of 8 pages of 8 KB, for bank 0 only. The block RAMs and the I/O are at the
  same address in every task. A block that is switched off (`$DF09`) shows the SRAM below it.

Registers of the 9K: `$DF00` CTRL, `01` LED, `02` TASK, `03` MAPSEL, `04` STATUS, `05` FCTRL,
`06` FDATA, `07` SPEED, `08` WDOG, `09` BLOCKS, `0A` SRAMTIME, `0B` VECTOR, `0C` NMI,
`0F` ID (`$87`), `10-17` map, `20-27` text display, `28-2F` DMA, `E0-FF` own interrupt vectors.

## The CPU bus
- **Two phases.** While PHI2 is low, the CPU shows the bank (A16-A23) on D0-D7. The converters
  then pass A8-A15 (`MUX_HI_OE` low). While PHI2 is high, D0-D7 are data, and the converters pass
  A0-A7 (`MUX_LO_OE` low). So 8 FPGA pins are enough for the whole address.
- **Why 1.8 V for the 9K:** its only 8 free fast pins (79-86) are on a 1.8 V bank. The LVC245 on 1.8 V
  accepts 3.3 V at its inputs. HC or HCT types do not work here.
- **The edge counts, not the level:** both FPGAs store A8-A23 at the rising edge of `MUX_HI_OE`, one
  step (10.4 ns) before PHI2 rises. Earlier in the low phase the lines still change.
- **The 20K stores A8-A23 in every cycle.** The 9K can only decide about `AV_CS` after it has seen
  those lines, so the 20K cannot wait for `AV_CS`.
- The address that the 20K sees is the CPU's own, before the MMU.
- Up to 8 MHz one converter is off before the other goes on. Above that they can overlap for a few ns.
- VDA is used, so that I/O does not react to internal cycles of the CPU. VPA is not used: leave it open.
- **SRAM WE is the CPU's R/W**, not a pin of the 9K. So the SRAM select does the timing: it is only low
  while PHI2 is high. Before that the address still changes and D0-D7 carry the bank, and a write would
  go to a wrong place. This wiring and an older 9K design do not work together.
- **SRAM OE stays on a pin of the 9K.** With OE on the select or on ground, the SRAM and the CPU drive
  D0-D7 at the same time for about 15 ns in every read. Avoiding that without OE makes SRAM cycles 11% slower.
- A12 of the SRAM comes from the CPU, so the MMU has pages of 8 KB, like the block RAMs. That made a pin free.
- The 9K does not drive SRAM A0-A12; they come straight from the CPU. So only the CPU can copy to the
  SRAM, and the DMA engine works with block RAM.

One cycle at 6 MHz, after the falling edge of PHI2:

| Time | What |
|---|---|
| 0 ns | PHI2 falls, A0-A7 off |
| 21 ns | A8-A15 on |
| 40 ns at the latest | Address and bank of the CPU are right |
| 73 ns | Both FPGAs store A8-A23 |
| 83 ns | PHI2 rises |
| 94 ns | A0-A7 on |
| 125 ns | `AV_CS` falls, if the cycle is for registers of the 20K (115 ns for video memory) |

## Speed
- The 9K runs at 96 MHz. PHI2 is that divided by a whole number, so some speeds are a little lower.
- 6 MHz is the highest speed at which all chips stay within their datasheets. The CPU itself is
  specified for 8 MHz at 3.3 V.
- Above 8 MHz the address path through the 1.8 V converters is the limit, more than the SRAM. A faster
  version should give the FPGA the address without multiplexing, or use faster logic there.
- Block RAM always runs at full speed. SRAM cycles are made longer when needed (`$DF0A`), I/O cycles are
  always at least 125 ns.
- Holding the reset button for 1.5 s starts a speed test. A watchdog (`$DF08`) brings the computer back
  when the CPU crashes.

## Clocks, VIA and interrupts
- The VIA has its own clock of always 1 MHz (9K pin 42), so its timers do not depend on the CPU speed.
  When the CPU uses the VIA it waits for that clock, and both clocks then rise and fall together.
- IRQ is one line with 4.7K to 3.3 V, open drain. The W65C22**S** also drives its IRQ pin high, so it
  needs a Schottky diode (D1, BAT85, cathode to the VIA). The two FPGAs only pull low and need none.
- **NMI** comes from the 9K (`$DF0C`), open drain. It is for interrupts that programs cannot switch off.
- **VP** goes to the 9K, so it knows when the CPU reads an interrupt vector. With `$DF0B` on, the vector then
  comes from a table in the 9K (`$DFE0-DFFF`), whatever is in memory at `$FFE0-FFFF`. That is for running the
  ROMs of other computers. A program that reads these addresses still gets the memory.
- **RDY is not used:** when something needs more time, the 9K keeps PHI2 low or high for longer. The CPU allows
  that without a limit. ABORT is not used either, because no pin is left.
- A latch (74LVC573) for RES, NMI, ABORT and more, loaded over the SRAM address lines, worked in the simulation
  and would make the SD pins of the 9K free. Not used, to keep the computer simple.
- NMI, ABORT, RDY and BE have 3.3K to 3.3 V each. RES has 10K to ground: the CPU stays in reset until the
  9K is ready.

## ROMs
There is no ROM chip. The files are in the 9K's own 4 MB flash chip. After a reset, a small boot program in
the FPGA copies them to block RAM and SRAM, locks block RAM 4 and starts them through `$00FFFC`. The FPGA
starts from its internal flash, so the flash chip is free for this.

## Display and DMA of the 9K
- 80 x 30 characters, 640 x 480, 16 text and 16 background colours, changeable font (unscii-16, public
  domain, order of code page 437). No sound. The boot program shows its messages there.
- DMA between block RAM 1/2 and the PSRAM: 8 KB in about 0.23 ms. The PSRAM clock is 24 MHz on purpose: wide
  margins, and no third PLL.
- 23 of the 26 block RAMs of the 9K are in use, and about 25% of its logic.

## Video memory in the 20K
- The CPU can only write. The delay of the SDRAM would stop the CPU on every read, while writes wait in a
  FIFO of 512 and cost the CPU nothing.
- `AV_CS` is also the write strobe: for a write with A23 = 1 it goes low, and high again when PHI2 falls.
  The 20K could recognise A23 by itself, but not when the data is right, because it has no PHI2.
- The 20K runs at 108 MHz and the SDRAM at 54 MHz. Commands change half an SDRAM clock before the SDRAM takes
  them, so no clock phase has to be tuned. Read data is taken at the falling edge of the 108 MHz clock, in the
  middle of the time when it is valid.
- SDRAM: 2048 rows x 256 columns x 4 banks x 32 bits. Address: row = A12-A22, bank = A10-A11, column = A2-A9,
  byte = A0-A1. One refresh every 14.8 us.
- A write takes 74 ns, a read of 32 bytes 204 ns. Reads go first. The most a CPU can write at 16 MHz
  (6.4 MB/s) fits next to 75 MB/s of video; at 100 MB/s writes get lost.
- Video and audio have to read through `rd_valid`, `rd_addr`, `rd_taken`, `rd_ready` and `rd_data` in
  `video_memory.v`. Nothing uses them yet.

## Facts about the Tang Nano 9K
- FPGA GW1NR-LV9QN88PC6/I5. Take pins from Sipeed's schematics, not from the pictures in the wiki.
- Pins 79-86 are 1.8 V. All other pins used on the headers are 3.3 V.
- Pins 68-75 (HDMI) have capacitors and 50 ohm on them: no use for bus signals.
- Pins 36-39 are also the SD slot: leave it empty. Leave both LCD connectors empty.
- Pins 53-56 and 59-62 need "Use SSPI / MSPI as regular IO" in the Gowin IDE.

## Facts about the Tang Nano 20K
- FPGA GW2AR-LV18QN88C8/I7. J5 and J6 are on the other side than on the 9K.
- **Pins 25 and 26 are not usable:** HDMI CEC (27K pull-up) and hot-plug (resistors).
- **Pins 75, 76 and 86 go to the USB debugger chip**, which may drive them. They are the only free header pins.
- Pins 15-20 have an LED with 510 ohm to 3.3 V: about 2 mA when low. An FPGA or an LVC245 drives that
  easily; the CPU, with 1.6 mA, does not.
- Pins 80 and 85 have 10K pull-ups. They are contacts of the SD card that SPI mode does not use, so the SD
  card works in SPI mode only.
- Pin 49 also switches the backlight of an LCD (27K pull-up). It carries IRQ here. Leave the LCD connector empty.
- Pin 79 has a 5.1K pull-down and an LED chip (WS2812). It is only an input here (reset).
- HDMI needs `ELVDS_OBUF` with `LVCMOS33D`: real LVDS needs a 2.5 V bank, and this bank has 3.3 V.
- Address lines: pins 73, 74, 85, 80, 17, 20, 19, 18. `MUX_HI_OE`: 16. `AV_CS`: 15. R/W: 77.
- The LEDs flicker with the bus. That is normal.

## Building with the open-source tools
Used for all checks: Yosys, nextpnr-himbaechel and Apicula (`gowin_pack`).

9K, all `.v` files in `nano9k`:

    yosys -p "read_verilog nano9k/*.v; synth_gowin -top nano9k_top -family gw1n -json t.json"
    nextpnr-himbaechel --json t.json --write p.json --device GW1NR-LV9QN88PC6/I5 --vopt family=GW1N-9C \
      --vopt cst=t.cst --vopt sspi_as_gpio --vopt oreg_in_iob --freq 96
    gowin_pack -d GW1N-9C --sspi_as_gpio --mspi_as_gpio -o t.fs p.json

20K, all `.v` files in `nano20k`: the same with `-top nano20k_top -family gw2a`, device
`GW2AR-LV18QN88C8/I7`, family `GW2A-18C`, `--freq 108`, without `oreg_in_iob` and `mspi`.

- The `.cst` files are in the form of the Gowin IDE. For nextpnr, make a copy (`t.cst`) in which each HDMI pair
  is two pins: `IO_LOC "hdmi_clk_p" 69,68;` becomes one line for `hdmi_clk_p` (69) and one for `hdmi_clk_n`
  (68), and `LVCMOS33D` becomes `LVCMOS33`.
- Apicula refuses `ELVDS_OBUF` on the HDMI pins of the 20K ("it is a true lvds pin"), so it cannot make a file
  for the 20K with HDMI. Without HDMI it works. The Gowin IDE should accept it: the NESTang project uses the same.
- The tools connect the PSRAM and the SDRAM inside the FPGAs by fixed port names (`O_psram_*`, `O_sdram_*`, ...).
- Lowest results: 9K 98 MHz in six builds, up to 117 (needs 96; the pixel clock only 25.2), 20K 127 MHz with the read side in use (needs 108).

## What has been checked
| Check | Result |
|---|---|
| `nano9k/sim/run.sh`: bus, CPU, SRAM, VIA, flash, DMA, 20K, NMI and vectors, 1 to 16 MHz | 22 of 22 as expected |
| `nano9k/sim/run_psram.sh`: DMA with different delays | 82 of 82 |
| `nano9k/sim/run_video.py`: text display | every pixel right |
| `nano20k/sim/run.sh`: 20K with its SDRAM | 8 of 8 as expected |
| KiCad electrical rules | no errors |
| `kicad/tools/check_wiring.py`: schematic against both pin files and the datasheets | no errors |

The simulation needs Icarus Verilog. What it assumes is at the end of both READMEs. Most important: the delays
of the FPGA pins are estimates, and Gowin publishes almost no timing for the PSRAM and the SDRAM, so datasheets
of similar chips were used (ISSI IS66WVH8M8, EtronTech EM638325-6).

After every change of the schematic or of a `.cst` file, run `kicad/tools/check_wiring.py` (needs KiCad 10).
Change the schematic in KiCad: `draw_schematic.py` made the first version, and only starts again from zero.

## Still open
**First, on hardware**
1. Build both designs in the Gowin IDE.
2. 9K alone, then with CPU, U2-U4 and U7, at 1 MHz. Steps are in `nano9k/README.md`.

**To design**
- 20K: picture, sound, USB keyboard, SD card. Only the pins are fixed.
- A way to read the SDRAM back from the CPU, for testing before there is a picture (for example address and data
  registers at `$DE02` and up).
- Ideas, not decided: loading programs over USB serial (9K pins 17 and 18 are free for it), a write-protect bit
  for each page of the MMU.

**Circuit board**
- The Nanos have no footprint yet. Measure the distance between the header rows on the real boards first.
- Check the footprint of the USB socket.
- Chosen without much thought, easy to change: the pin order of J1, jumper JP1 between the 5 V pins of the Nanos,
  and the two 47 uF capacitors.

## Sources
- Sipeed schematics: 9K v3674, 20K v3921/3922 and v3923
- Gowin DS117 (9K FPGA) and DS226 (20K FPGA)
- Datasheets of the W65C816S, W65C22S, SN74LVC245A, AS6C4008, MCP1700, IS66WVH8M8 and EM638325
- NESTang by nand2mario, for HDMI on the 20K

74ae602a-3509-4441-8cbe-f0d19808c950

