# C8161 system controller (Tang Nano 9K)

Clock, address multiplexing, MMU, SRAM control, text display, DMA to the PSRAM and start-up for a W65C816S at 3.3 V.

| File | What it is |
|---|---|
| `nano9k_top.v` | Top level: clock generator and pins |
| `bus_controller.v` | The controller. Memory map, registers and timing are explained at the top |
| `block_ram.v` | One 8 KB block RAM with two ports |
| `text_display.v` | 80 x 30 text screen. Screen memory and registers are explained at the top |
| `font_ram.v` | The font. Made by `make_font.py` from unscii-16 (public domain) |
| `hdmi_output.v` | Pixel clock and HDMI pins |
| `psram_dma.v` | DMA engine for the 9K's 8 MB PSRAM. Registers are explained at the top |
| `make_rom.py` | Packs your ROM files into one image for the flash chip |
| `boot.s` | Boot program: loads the ROMs. `make_boot.sh` turns it into `boot_rom.v` (needs cc65) |
| `nano9k_system.sdc` | Clock constraint |
| `../nano9k_system.cst` | Pins |
| `../kicad/DIP-CR.pdf` | Schematic of the whole computer. The KiCad 10 project is next to it |
| `../DESIGN.md` | All design facts and decisions, and what is still open |
| `../nano20k/README.md` | The design for the 20K: CPU bus and video memory |
| `sim/run.sh` | Simulation of the bus, with the 20K's side (needs Icarus Verilog: `sudo pacman -S iverilog`) |
| `sim/run_psram.sh` | Simulation of the DMA engine with 80 combinations of delays |
| `sim/run_video.py` | Simulation of the text display, compares every pixel |

## Build in the Gowin IDE
1. New project for GW1NR-LV9QN88PC6/I5, device version C.
2. Add the eight `.v` files in this folder (not those in `sim`), the `.sdc` and the `.cst`. Top module: `nano9k_top`.
3. Project > Configuration > Dual-Purpose Pin: turn on "Use SSPI as regular IO"
   and "Use MSPI as regular IO".
4. Place & Route: keep "Place output register to IOB" on, so the bus signals change together.

## First power-up
1. Set `BOOT_MHZ = 1` in `nano9k_top.v`. The CPU then runs at 1 MHz.
2. Without a ROM image, the six LEDs should count, and the screen shows the
   result of the PSRAM and SRAM test, all characters and all colours. A PSRAM error is only on the screen. That means the CPU, the converters, the
   data bus, SRAM 0 and block RAM 0 and 4 work: the boot program has tested the SRAM and runs
   from block RAM. LEDs 1-2-3 and 4-5-6 in turn mean that SRAM 0 gives errors.
3. Set `BOOT_MHZ = 6`. The LEDs count about six times faster.

## Memory in bank 0
| Address | What | Second port |
|---|---|---|
| `$0000-1FFF` | Block RAM 0: zero page, stack | - |
| `$2000-3FFF` | Block RAM 1 | DMA engine |
| `$4000-5FFF` | Block RAM 2 | DMA engine |
| `$6000-7FFF` | Block RAM 3 | text display |
| `$8000-DCFF` | SRAM, through the MMU | |
| `$DD00-DFFF` | VIA, 20K, registers of the 9K | |
| `$E000-FFFF` | Block RAM 4: the ROM, write protected after loading | - |

- Writes to `$800000-$FFFFFF` go to the video memory in the 20K, at full speed. See `../nano20k/README.md`.
- `$DF09` switches each block on or off. A block that is off shows the SRAM below it.
- The blocks are at these addresses in every task. The MMU only maps the SRAM.
- Writes to a write protected ROM go to the SRAM below it.

## Text display
Connect a monitor to the 9K's own HDMI connector. It shows 80 x 30 characters in 16 colours
(640 x 480, 60 Hz, no sound). The boot program uses it to tell what it does, but nothing
depends on it: the LEDs show the same.

- The screen is at `$6000`, 160 bytes per row: a character, then its colours (text in bits 0-3,
  background in bits 4-7). `$72C0-$7FFF` is free for programs.
- `$DF20-$DF27`: picture on/off, cursor, scrolling, font and picture counter.
- The characters are those of code page 437 (old PCs). Programs can change each one; loading
  the FPGA again brings the original font back, a reset does not.
- If block RAM 3 is switched off in `$DF09`, the display still shows it, but the CPU sees SRAM.
- The boot program leaves its last text on the screen when it starts a ROM.

## DMA to the PSRAM
The FPGA on the 9K contains 8 MB of PSRAM. The CPU cannot address it directly, but the DMA engine
copies between it and block RAM 1 and 2 (`$2000-$5FFF`), while the CPU keeps running. Copying 8 KB
takes about 0.23 ms.

| Register | |
|---|---|
| `$DF28-29` | Block RAM address, `$2000-$5FFF` |
| `$DF2A-2C` | PSRAM address, `$000000-$7FFFFF` |
| `$DF2D-2E` | Number of bytes, 2 to 16382; 0 = 16384 |
| `$DF2F` | Write 1: PSRAM to block RAM. Write 3: block RAM to PSRAM. Read: bit 7 = busy, bit 6 = error |

- Addresses and lengths are even; bit 0 is ignored.
- Wait until bit 7 is 0 before you use the copied part of the block RAM.
- The addresses count on. For the next piece, only write `$DF2F` again.
- The DMA engine also works while the CPU sees SRAM there (block switched off in `$DF09`).
- With two blocks, the CPU can use one while the other is copied.

## Interrupts
- Writing anything to `$DF0C` gives the CPU an NMI. Programs cannot switch that off, unlike an IRQ.
- The CPU's VP pin tells the 9K when an interrupt vector is read. Normally the vectors come from memory at
  `$FFE0-FFFF`. With bit 0 of `$DF0B` set, they come from a table at `$DFE0-DFFF`, in the same order: NMI in
  emulation mode is at `$DFFA-DFFB` instead of `$FFFA-FFFB`, for example. So an interrupt program of your own
  also works under the ROM of another computer.
- Fill the table first: it has no useful contents after power-up. A reset switches it off and does not clear it.

## MMU
Bank 0 has 8 pages of 8 KB. `$DF10-DF17` hold the SRAM page (0-127) for each, for the map in `$DF03`; `$DF02`
chooses which of the 16 maps the CPU uses. Pages from 64 on are in SRAM 1. Only addresses that show SRAM are mapped.

## CPU speed
Write 1 to 16 (MHz) to `$DF07`; reading it gives the value back. The clock is 96 MHz divided
by a whole number, so 5, 7, 9, 10, 11, 13, 14 and 15 come out a little lower (see
`bus_controller.v`).

- Block RAM runs at the full speed. In SRAM cycles PHI2 stays high for at least 8 steps of
  10.4 ns (`$DF0A`, SRAMTIME), so above 6 MHz these cycles take longer. 8 is right for a 55 ns SRAM.
- 6 MHz is the highest speed at which every chip stays within its datasheet. Above that it
  depends on your chips, the wiring and the temperature.
- Simulated: the highest speed that works when the CPU, converters and SRAM all need only
  this part of their datasheet times. 80%: 7 MHz, 70%: 8, 60%: 11, 50%: 12, 40% and 30%: 14,
  20%: 16.
- Too fast? Press reset: the speed goes back to `BOOT_MHZ`, and the ROMs are loaded again.
- I/O and boot ROM cycles always give the chip at least 125 ns, at every speed.
- Do not leave `BOOT_MHZ` above the speed that you have tested: reset would not help then.

## VIA
The VIA has its own clock on pin 42. It is always 1 MHz, so its timers count microseconds at every
CPU speed. When the CPU uses the VIA, it waits for the next VIA cycle, and both clocks then rise
and fall together. One access takes about 1 to 2 microseconds.

Pin 42 was the CPU's VPA. Leave VPA open: the 9K uses only VDA, to tell I/O from other cycles.

## Speed test
Hold the reset button until all six LEDs light, about 1.5 s, and let go. It is the onboard button on
pin 3: S1 in the current schematic, but the labels S1 and S2 differ between board versions. The program raises the
speed from 6 to 16 MHz, and at each step fills and checks block RAM 1 and 2 and all SRAM except bank 0.
Then it looks for the lowest SRAMTIME that works at the highest good speed. No ROM image is needed.
The screen shows the progress and the results in words. Without a monitor, read the LEDs:

| LEDs | Meaning |
|---|---|
| LED 6 on, LEDs 1-5 a number | Testing at this speed. LED 1 = 1, 2 = 2, 3 = 4, 4 = 8, 5 = 16 MHz |
| LEDs 5 and 6 on, LEDs 1-4 a number | Testing with this SRAMTIME |
| A number blinks, LED 6 off | Result: the highest good speed |
| Then a number with LEDs 5 and 6 on | Result: the lowest good SRAMTIME at that speed |
| All LEDs blink | 6 MHz already fails, or no clear result |

- If the CPU crashes, the watchdog resets it after 0.7 s and the result still appears.
- Test with a warm computer, and use at least one step less speed and one more SRAMTIME than the result.
- A crashing CPU can write anywhere, so disconnect anything from the VIA that could do harm.
- The 20K is not tested yet. The result stays until the next reset; `$DF07` and `$DF0A` are not set to it.

## ROMs
The ROMs are in the 9K's own 4 MB flash chip. At power-up and after a reset, the boot
program copies them to block RAM and SRAM and starts them through the vector at $00FFFC, in emulation mode.

1. Pack the files, each with its address:
   `./make_rom.py -o roms.bin basic.bin@00A000 kernal.bin@00E000`
2. Write the image to the flash chip (`sudo pacman -S openfpgaloader`):
   `openFPGALoader -b tangnano9k --external-flash roms.bin`
3. Unplug the 9K and plug it in again.

| LEDs | Meaning |
|---|---|
| Only LED 1 on | Loading, about 0.3 s for each 64 KB at 6 MHz |
| Counting | No ROM image found |
| 1-2-3 and 4-5-6 in turn | No ROM image, and SRAM 0 gives errors |
| 1-3-5 and 2-4-6 in turn | Image damaged: write it again |
| Off | ROM started; from here the LEDs are the ROM's |

- A file can be anywhere from $000200 to $0FFFFF. The I/O area $00DD00-$00DFFF is skipped.
- Files for `$E000-FFFF` go to block RAM 4, which is write protected before the ROM starts.
  Files for other addresses go to block RAM or SRAM and are not protected.

## Not tested by the boot program
SRAM 1 (only by the speed test), bank 0 of the SRAM, block RAM 1 and 2 (only by the speed test), the VIA,
the 20K, the MMU, NMI and VP.

## What the simulation assumes
- Slowest datasheet delays for the CPU, the W65C22S, both SN74LVC245A and both AS6C4008-55.
- The flash chip answers within 10 ns. That is from a similar Puya chip, not the P25Q32U.
- NMI rises within 150 ns through its 3.3K resistor.
- FPGA pins: 4 to 7 ns, plus 6 ns for the MMU or the block RAM. These are estimates.
- The CPU stops driving the bank address within 20 ns. The datasheet gives no value.
- After a read, the wires hold the data for the CPU's 10 ns hold time.
- The CPU and the SRAM can both drive the bus for up to 13 ns after PHI2 falls.
  Put 100 nF next to every chip.
- The VIA starts to drive the bus 5 ns after PHI2 rises (no value in its datasheet).
  The CPU may still show the bank then, so both can drive for up to 15 ns.
- The flash model only knows the read command.
- The CPU model only knows the instructions in `boot.s`. A "crash" means that it stops. Interrupts are only tested as bus cycles, in the order of the datasheet. No WAI or RDY.
- The HDMI signal is checked up to the 10-bit words. The serializers, the second PLL and the pins are
  not simulated, only built.
- The PSRAM model follows the datasheet of a similar chip (ISSI IS66WVH8M8). Gowin does not publish
  one for the PSRAM in this FPGA. The DMA engine works with 3 to 24 ns of delay between the PSRAM
  clock and the data that comes back.
