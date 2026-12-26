# Gameboy/Game Boy Color for Analogue Pocket, with Analogizer
> **Analogizer version** by [RndMnkIII](https://github.com/RndMnkIII): analog video (240p, 480i, 480p / VGA) and SNAC controllers through the [Analogizer](https://github.com/RndMnkIII/Analogizer) adapter. The link port also supports the CGB high speed clock. **Game cartridges are not supported**: the cartridge port is used by the Analogizer. Setup and options in **[Analogizer.md](Analogizer.md)**.

## Credits
This Analogizer adaptation is based on **[budude2's Game Boy / Game Boy Color core for the Analogue Pocket](https://github.com/budude2/openfgpa-GBC)** (version 1.4.0), not directly on the MiSTer core. The Pocket port and its features are the work of budude2 and the contributors to that repository, among them Eric Lewis (cartridge support), DEFENSE MECHANISM (audio filters), vanfanel (HDMA fix) and David Gillies (display modes).

budude2's core is in turn a port of the MiSTer Game Boy core: https://github.com/MiSTer-devel/Gameboy_MiSTer

Analogizer support (CRT / VGA output, SNAC controllers) added by [RndMnkIII](https://github.com/RndMnkIII). Please report problems with the Analogizer version to this repo, not to budude2.

## Installation
Copy the `Assets`, `Cores` and `Platforms` folders of the ZIP of each core to the root of your SD card. On macOS merge the folders by hand: Finder replaces them.

Place the GBC bios in `/Assets/gbc/common` named "gbc_bios.bin", the GB bios in `/Assets/gb/common` named "gb_bios.bin", and the SGB bios in `/Assets/gb/common` named "sgb_boot.bin". For the Analogizer, `analogizer.bin` goes in `/Assets/analogizer/common`.


## Usage
ROMs should be placed in `/Assets/gbc/common`, and `/Assets/gb/common`

## Features

### Supported
* Real-Time Clock
* Fastforward
* Original Gameboy display modes
* Super Gameboy Emulation
* Custom Borders (SGB)
* Custom Palettes (SGB)
* Enhance GBA features
* Save States and Sleep
* Analogizer video: 240p 1x, 1.5x and 5:3, 480i 3x, 480p / VGA 3x
* SNAC controllers

### Not supported in this version
* External cartridges (use the original cores)

## Building
GitHub Actions compiles both cores (Quartus 21.1) and packages them; see `.github/workflows/build.yml`. After a successful build on `master`, CI publishes the release named in `.github/release-tag` if it does not exist yet.

### In Progress
¯\\_(ツ)_/¯
