# Game Boy / Game Boy Color with Analogizer

This version adds [Analogizer](https://github.com/RndMnkIII/Analogizer) support to budude2's Game Boy and Game Boy Color cores for the Analogue Pocket: analog video for CRT TVs, PVMs and VGA monitors, and SNAC controllers. The Pocket screen, the Dock, the link port, saves, save states and sleep work as in the original cores.

* Cores: `RndMnkIII.GB_Analogizer` and `RndMnkIII.GBC_Analogizer`. They are separate cores that install next to `budude2.GB` / `budude2.GBC`, and share with them the BIOS files and ROMs in `Assets/gb/common` and `Assets/gbc/common`. Saves follow the ROM, so they are shared too.
* Version 1.4.3 is based on budude2's 1.4.0.

## 1. Requirements
* An Analogizer adapter in the cartridge port.
* **No game cartridge support.** The cartridge port belongs to the Analogizer: games are loaded from the SD card only. **Never run these cores with a game cartridge inserted.** To play your cartridges, use the original budude2 cores.
* `analogizer.bin` in `Assets/analogizer/common/`. Make it with [Analogizer Toolbox](https://github.com/RndMnkIII/AnalogizerToolbox). Without it the output is RGBS and there is no SNAC controller.

`analogizer.bin` is shared by every Analogizer core. It sets the video mode, the SNAC controller type and assignment, and whether the Pocket screen is turned off.

## 2. Choosing the picture
Two settings, in two places:

1. **The signal** depends on your cable and screen. Set it once, as the video mode of `analogizer.bin`.
2. **The size** is **CRT picture** in the core menu. Every value works with every video mode; what you get is in this table.

| Video mode in `analogizer.bin` | 240p 1x | 240p 1.5x | 240p 5:3 full | 480i 3x | 480p 3x YPbPr |
|---|---|---|---|---|---|
| RGBS, RGsB, Y/C NTSC, Y/C PAL | 240p 1x | 240p 1.5x | 240p 5:3 | 480i | 480i |
| YPbPr | 240p 1x | 240p 1.5x | 240p 5:3 | 480i | **480p** |
| SVGA (all five) | 480p 3x | 480p 3x | 480p 3x | 480p 3x | 480p 3x |

A 31 kHz signal is only sent on the SVGA modes, or on YPbPr when you choose **480p 3x YPbPr**. A 15 kHz screen on any other mode never receives it.

| Size | Lines of the picture | Height of the screen | Notes |
|---|---|---|---|
| 1x | 144 of 240 | 60 % | Every LCD row is one scan line. |
| 1.5x | 216 of 240 | 90 % | Default. Rows are uneven; see **CRT rows**. |
| 5:3 full | 240 of 240 | 100 % | TVs with overscan may cut the top and bottom. |
| 480i 3x | 432 of 480 | 90 % | Whole-number scale; thin horizontal edges flicker, as any interlaced picture. |
| 480p 3x | 432 of 480 | 90 % | Needs a 31 kHz screen. |

The picture keeps the 10:9 shape of the Game Boy screen on a 4:3 display.

### With the SGB border
With **Enable SGB** and **Enable Border** the picture is 256x224. The 240p sizes all show it at 1x (93 % of the height), and 480i / 480p at 2x.

### Other menu options
| Option | What it does |
|---|---|
| **CRT rows** | Sharp: each output line is one LCD row (rows look 1 or 2 lines tall at 1.5x and 5:3). Smooth: lines that cover two rows are blended. No effect on whole-number sizes. |
| **CRT sync** | **Stable** (default): fixed video timing and a triple frame buffer in PSRAM; no shaking or broken frames when the game restarts the LCD, up to one frame of delay. **Low latency**: 3 LCD lines of delay, the output follows the LCD; after a restart of the LCD the picture may be broken for a moment. |
| **CRT palette** (GB only) | For monochrome games. **As core**: greys, or the custom / automatic palette of the original core. **DMG green**, **Pocket grey** and **GB Light** are approximations made for the analog output; they are not read from the Pocket. |
| **SNAC pads** | Replaces the player assignment of `analogizer.bin`. |
| **SNAC PSX rumble** | Rumble games drive the motors of a PSX pad on SNAC. |

The Pocket's display modes (LCD filters and colors) are applied by the Pocket to its own screen and do not reach the analog output.

## 3. Signals
| Format | Lines | Line rate | Frame / field rate |
|---|---|---|---|
| 240p | 264 | 15.77 kHz | 59.73 Hz |
| 480i | 525 (two fields) | 15.68 kHz | 59.73 fields/s |
| 480p (YPbPr) | 528 | 31.54 kHz | 59.73 Hz |
| VGA (SVGA modes) | 528, 480 active | 31.54 kHz | 59.73 Hz |

The frame rate is the one of the Game Boy, so no frame is dropped or repeated. The 31 kHz formats are **not** exact VESA or CEA timings: most CRT monitors accept them, some LCD monitors and capture devices may not. On SVGA the scanline setting of modes 6 to 8 applies; HQ2x (mode 9) looks like mode 5.

## 4. Latency
It depends on **CRT sync**. **Stable** (default) keeps whole frames in PSRAM and delays the picture by up to one frame. **Low latency** has no frame buffer and runs a few LCD lines behind the console (3 lines of delay).

## 5. SNAC controllers
DB15, NES, SNES, PSX (digital or analog) and N64, for up to two players (more only with a PC Engine multitap, for SGB games). A player with a SNAC controller keeps the Pocket layout: **R1** is fast forward. The keyboard and light gun SNAC types are not used by these cores.

## 6. Link port

The link port is not used by the Analogizer and works between two Pockets with a link cable, each with or without its own Analogizer. This version changes two things compared with the original cores:

* **CGB high speed clock** (SC bit 1) in Game Boy Color games: 262144 Hz, or 524288 Hz in double speed mode. The original cores always use 8192 Hz (16384 Hz in double speed). Both Pockets should run this version for games that use it.
* **Synchronizers** on the clock and data inputs.

`sim/link/run.sh` tests two ports crossed with independent clocks and cable delay, at all speeds. It has not been tested between two real Pockets.

## 7. How it works
`src/gb/gb_crt.sv` takes the picture that `lcd.v` draws (after palettes, color correction and SGB border), 15 bits per pixel, and shows it with its own sync generator. Both run from the same PLL, so the output frame is exactly as long as the LCD frame. **CRT sync** selects how the two are joined:

* **Stable:** complete frames go through a triple buffer in the two PSRAM chips (even pixels in one, odd in the other). The video timing never changes; the delay is up to one frame.
* **Low latency:** a ring of rows in block RAM (128 rows of 160 pixels, or 8 of 256 with the SGB border) and an output that stays a fixed distance behind the LCD. When the phase is wrong (start up, a change of format, the LCD restarted) up to 4 whole lines a frame are added to or removed from the vertical blanking (the rest, below one line, is stretched by at most 0.1 %), so the line frequency stays put; locking takes about a second at most.

Tests: `sim/crt/run.sh` (Verilator).
