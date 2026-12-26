#!/usr/bin/env python3
"""Annotate the largest RAMs of the design (Analysis & Synthesis RAM Summary of ap_core.map.rpt)."""
import re
import sys

title, path = sys.argv[1], sys.argv[2]
rows, inside, size_col = [], False, None
for line in open(path, errors="replace"):
    if "Analysis & Synthesis RAM Summary" in line:
        inside = True
        continue
    if not inside:
        continue
    cells = [c.strip() for c in line.split(";")[1:-1]]
    if "Name" in cells and "Size" in cells:
        size_col = cells.index("Size")
    elif size_col is not None and len(cells) > size_col and cells[size_col].isdigit():
        name = re.sub(r"\|altsyncram.*|altsyncram_\w+:|auto_generated", "", cells[0])
        name = re.sub(r"\b\w+:", "", name).replace("ic|", "")
        rows.append((int(cells[size_col]), name.strip("|")))
    elif size_col is not None and not line.strip():
        break
rows.sort(reverse=True)
total = sum(s for s, _ in rows)
out = ["total %d bits in %d memories" % (total, len(rows))]
out += ["%7d %s" % r for r in rows[:45]]
print("\n".join(out))
print("::notice title=%s::%s" % (title, "%0A".join(out)))
