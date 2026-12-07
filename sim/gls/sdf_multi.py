#!/usr/bin/env python3
"""sdf_multi.py - one SDF file that annotates several copies of the same netlist (two-chip GLS, tb/chip_tb.sv).

Vivado xsim 2026.1 limits found on 5 Dec 2026 (real chip netlist, count of SDF timing-check violations per instance
as the test: an instance without annotation keeps the models' 1 ns default hold limits and fails them at once):
  - each of -sdfmin / -sdftyp / -sdfmax may be given once; with two of them (e.g. -sdfmax for one chip, -sdftyp for
    the other) only one is applied, although both report "SDF backannotation was successful";
  - a root through a generate scope, or below a top whose parameter is set with -generic_top, is not annotated
    either (same "successful" message);
  - one SDF at the top root whose CELL instance paths carry the chip instance as a prefix, with DIVIDER '/',
    annotates every copy (DIVIDER '.' does not).
This script writes such a file: the CELL entries of <in.sdf> (one chip, (INSTANCE) relative to the chip top) once per
prefix, prefix + '/' + instance, header with DIVIDER /. The delay triples are kept, so the corner is still chosen
with -sdfmin / -sdfmax at the top root. The input must have no '.' inside instance names (checked).

Usage: sdf_multi.py <in.sdf> <out.sdf> <prefix> [<prefix> ...]     e.g. u_chip0/u_n u_chip1/u_n
"""
import re
import sys

src, dst, prefixes = sys.argv[1], sys.argv[2], sys.argv[3:]
if not prefixes:
    sys.exit("sdf_multi.py: give at least one instance prefix")
text = open(src).read()
i = text.index("(CELL")
head, body = text[:i], text[i:text.rstrip().rindex(")")]
if not re.search(r"\(DIVIDER\s*\.\s*\)", head):
    sys.exit("sdf_multi.py: expected (DIVIDER .) in the header")
head = re.sub(r"\(DIVIDER\s*\.\s*\)", "(DIVIDER /)", head)
insts = re.findall(r"\(INSTANCE\s*([^)]*)\)", body)
if any("." in x or "/" in x for x in insts):
    sys.exit("sdf_multi.py: hierarchical instance names in the input are not handled")
out = [head]
for p in prefixes:
    out.append(re.sub(r"\(INSTANCE\s*([^)]*)\)",
                      lambda m: "(INSTANCE %s)" % (p + ("/" + m.group(1).strip() if m.group(1).strip() else "")), body))
out.append(")\n")
open(dst, "w").write("".join(out))
print("sdf_multi.py: %d CELL entries x %d prefixes (%s), DIVIDER /" % (len(insts), len(prefixes), " ".join(prefixes)))
