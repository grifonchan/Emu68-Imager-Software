**Emu68 Imager for Linux (x86-64) - experimental**

## Install and run

1. Download `Emu68Imager-…-linux-x64.tar.gz` below.
2. Extract it and start the launcher:
   ```sh
   tar xzf Emu68Imager-*-linux-x64.tar.gz
   cd Emu68Imager-*-linux-x64
   ./emu68imager.sh
   ```
3. Start it as your normal user (not with `sudo`); it asks for the sudo password once, used only to write to SD cards.

Included: PowerShell 7.4, 7-Zip, unadf and the user interface files. HST Imager and HST Amiga are downloaded on first start.
Optional: install `unar` (all distributions) for packages distributed as `.lzx` archives.

## Notes

- Experimental: try creating an image file (`.img`) first, and check which disk you select before writing to an SD card.
- Only removable disks are offered; the system disk and the disk the imager runs from are never listed.
- Details: [Linux/README.md](https://github.com/grifonchan/Emu68-Imager-Software/blob/linux-avalonia/Linux/README.md)
