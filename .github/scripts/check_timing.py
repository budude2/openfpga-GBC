#!/usr/bin/env python3
"""Fail if any slack in a TimeQuest .sta.summary (all corners) is below -TOLERANCE."""
import os
import re
import sys

TOLERANCE = 0.010  # ns, accepted by the author

text = open(sys.argv[1], errors="replace").read()
rows = re.findall(r"^Type\s*:\s*(.+?)\s*\nSlack\s*:\s*(-?[\d.]+)\s*\nTNS\s*:\s*(-?[\d.]+)",
                  text, re.M)
if not rows:
    print("::error title=Timing::no slack entries found in " + sys.argv[1])
    sys.exit(1)

# Worst slack per analysis kind (setup, hold, ...) over all corners and clocks.
worst = {}
for kind, slack, _ in rows:
    m = re.search(r"Model (.+?) '", kind)
    key = m.group(1) if m else kind
    if key not in worst or float(slack) < worst[key][0]:
        worst[key] = (float(slack), kind)

bad = sorted((float(s), k, float(t)) for k, s, t in rows if float(s) < -TOLERANCE)
table = [f"{k}: {s:+.3f} ns  ({kind})" for k, (s, kind) in sorted(worst.items())]
print("\n".join(table))
print(f"::notice title=Worst slack ({len(rows)} entries)::" + "%0A".join(table))

if "GITHUB_STEP_SUMMARY" in os.environ:
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
        f.write("## Timing\n\n```\n" + "\n".join(table) + "\n```\n")

if bad:
    lines = [f"{s:+.3f} ns TNS {t:.3f}  {k}" for s, k, t in bad[:20]]
    print(f"::error title=Timing violations ({len(bad)})::" + "%0A".join(lines))
    sys.exit(1)
print(f"Timing accepted: no slack below -{TOLERANCE} ns.")
