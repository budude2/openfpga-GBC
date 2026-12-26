Game Boy and Game Boy Color cores 1.4.3: budude2's 1.4.0 with Analogizer support.

* New option **CRT sync**:
  * **Stable** (default): fixed video timing and a triple frame buffer in PSRAM. No shaking or broken frames when the game turns the LCD off and on. Up to one frame of delay.
  * **Low latency**: the previous method, a few LCD lines of delay. The picture may be broken for a moment after the game restarts the LCD.

**The CRT sync option has been tested in simulation only, not yet on a CRT.**

No game cartridge support: remove any cartridge before using these cores. Setup: see Analogizer.md.
