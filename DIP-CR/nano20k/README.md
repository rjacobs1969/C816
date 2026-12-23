# C8161 audio/video controller (Tang Nano 20K)

So far: the CPU bus and the 8 MB of video and audio memory. Pictures, sound and the keyboard
are still to come. Nothing here has run on real hardware yet.

| File | What it is |
|---|---|
| `nano20k_top.v` | Top level: clock, registers and pins |
| `cpu_bus.v` | The CPU bus, with the full 24-bit address |
| `video_memory.v` | FIFO for the writes of the CPU |
| `sdram.v` | Controller for the SDRAM inside the FPGA. Timing is explained at the top |
| `nano20k_av.sdc` | Clock constraint |
| `../nano20k_av.cst` | Pins |
| `sim/run.sh` | Simulation with a model of the SDRAM (needs Icarus Verilog) |

`../nano9k/sim/run.sh` tests the same files together with the 9K and the timing of the CPU.

## Video and audio memory
| Address | What |
|---|---|
| `$800000-FFFFFF` | 8 MB, write only |
| `$DE00` | ID, reads `$20` |
| `$DE01` | Bit 7: writes are still waiting. Bit 6: a write was lost, because the FIFO was full. Writing anything clears bit 6 |

- Writes go at the full speed of the CPU, without waiting. Up to 512 wait in the FIFO.
- Reading from `$800000` on gives meaningless data. So `INC`, `ASL`, `TSB` and the like do not
  work there. `MVN` from SRAM to video memory does.
- Registers can overtake writes that still wait. To be sure that everything is in the SDRAM:

      wait: bit $DE01     ; with 8-bit A, and the data bank register at 0
            bmi wait

- After power-up, wait until `$DE00` reads `$20`: the 20K may need longer to start than the 9K.

## How much fits
A write takes 74 ns of SDRAM time, a read of 32 bytes 204 ns, and the reads go first. In the
simulation, the most a CPU can write at 16 MHz (6.4 million bytes per second, 16-bit stores
without a pause) fits next to 75 MB/s of video. That is 640 x 480 or 1280 x 720 with 8 bits per
pixel. At 100 MB/s of video, such a CPU loses writes.

## Build in the Gowin IDE
1. New project for GW2AR-LV18QN88C8/I7, device version C.
2. Add the four `.v` files in this folder (not those in `sim`), the `.sdc` and the `.cst`.
   Top module: `nano20k_top`.
3. Project > Configuration > Dual-Purpose Pin: turn on "Use SSPI as regular IO".

The open-source tools (Yosys, nextpnr, Apicula) can place and route it, but Apicula refuses
`ELVDS_OBUF` on the HDMI pins of the 20K.

## What the simulation assumes
- The SDRAM has the times of the EtronTech EM638325-6. Gowin gives only a few numbers for the
  chip in the FPGA (166 MHz, 5.4 ns), and those match.
- FPGA pins: 2 to 7 ns out, 1 to 5 ns in. These are estimates. Reading works as long as both
  together are between about 2 and 17 ns.
