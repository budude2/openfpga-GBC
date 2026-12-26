#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Turn a Quartus report file into one GitHub annotation, so the figures are visible
on the run page without opening the log.  Usage: annotate.py notice|warning|error TITLE FILE [REGEX]"""
import re
import sys
from pathlib import Path

level, title, path = sys.argv[1], sys.argv[2], Path(sys.argv[3])
if not path.is_file():
    print(f"::warning title={title}::{path} not found")
    sys.exit(0)
lines = path.read_text(errors="replace").splitlines()
if len(sys.argv) > 4:
    lines = [l for l in lines if re.search(sys.argv[4], l)]
text = "\n".join(l.rstrip() for l in lines[:60])[:3800]
print(f"::{level} title={title}::" + text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A"))
