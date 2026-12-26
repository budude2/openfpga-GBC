#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Make the SD card ZIP of one core: pkg/<variant> plus the bit-reversed bitstream. No ROMs.
Usage: package.py gb|gbc ap_core.rbf out.zip"""
import json
import sys
import zipfile
from pathlib import Path

variant, rbf, out = sys.argv[1:4]
REV = bytes(int(f"{n:08b}"[::-1], 2) for n in range(256))
pkg = Path(__file__).resolve().parent.parent / "pkg" / variant
core = next((pkg / "Cores").iterdir())
name = json.loads((core / "core.json").read_text())["core"]["cores"][0]["filename"]
for f in pkg.rglob("*.json"):
    json.loads(f.read_text())

bitstream = Path(rbf).read_bytes().translate(REV)
if not 256 * 1024 < len(bitstream) < 8 * 1024 * 1024:
    sys.exit("unexpected bitstream size %d" % len(bitstream))

with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(pkg.rglob("*")):
        if f.is_file() and f.name not in (".gitkeep", ".DS_Store", "FUNDING.yml"):
            if f.suffix.lower() in (".gb", ".gbc", ".zip", ".rbf", ".rbf_r"):
                sys.exit("forbidden file in pkg: %s" % f)
            z.write(f, f.relative_to(pkg).as_posix())
    z.writestr("Cores/%s/%s" % (core.name, name), bitstream)
    # Keep the empty folders where the user puts BIOS, ROMs and analogizer.bin
    for keep in sorted(pkg.rglob(".gitkeep")):
        z.writestr(keep.parent.relative_to(pkg).as_posix() + "/", b"")
print("wrote", out)
