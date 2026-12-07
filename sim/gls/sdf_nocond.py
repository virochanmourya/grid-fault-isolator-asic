#!/usr/bin/env python3
"""sdf_nocond.py - SDF for Vivado xsim: remove the state-dependent (COND ...) delay entries.

OpenSTA writes every cell arc with liberty sdf_cond twice: once unconditional (worst case over the conditions) and once
per condition as (COND A1===1'b1 && A2===1'b1 (IOPATH B ZN ...)). The xsim 2026.1 SDF parser rejects COND expressions
(XSIM 43-3221 / 43-3224). Without COND, an IOPATH annotates every specify path between its two ports, conditional ones
included (IEEE 1364 SDF annotation), so each arc gets the unconditional (worst-case) delay of its corner. If a port
pair has COND entries but no unconditional one, the largest of its conditional delays is written as unconditional
(counted and printed). Timing-check ports with a condition, (SETUP (COND ENABLE_RN === 1'b1 (posedge D)) ...), keep the
bare port: an unconditional check annotates the model's conditioned $setuphold as well.

Usage: sdf_nocond.py <in.sdf> <out.sdf>      prints one summary line
"""
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src).read()


def match_paren(s, i):
    """index just past the parenthesised group starting at s[i] == '('"""
    depth = 0
    for j in range(i, len(s)):
        c = s[j]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return j + 1
    raise ValueError("unbalanced parentheses at %d" % i)


# (IOPATH <in> <out> ...): <in> is a port or (posedge|negedge port)
port_re = re.compile(r"\(IOPATH\s+(\((?:posedge|negedge)\s+[^()\s]+\)|[^()\s]+)\s+([^()\s]+)")


def iopaths(s):
    """[(in, out, full '(IOPATH ...)' text)] in s"""
    res = []
    for m in port_re.finditer(s):
        res.append((m.group(1), m.group(2), s[m.start():match_paren(s, m.start())]))
    return res
cell_re = re.compile(r"\(CELL\b")
out = []
pos = 0
n_cond = n_promoted = n_cells = n_tc = 0
for m in cell_re.finditer(text):
    if m.start() < pos:
        continue
    end = match_paren(text, m.start())
    cell = text[m.start():end]
    n_cells += 1
    if "(COND" in cell:
        # unconditional IOPATH port pairs of this cell
        uncond = set()
        conds = {}
        k = 0
        pieces = []
        while True:
            c = cell.find("(COND", k)
            if c < 0:
                pieces.append(cell[k:])
                break
            pieces.append(cell[k:c])
            ce = match_paren(cell, c)
            block = cell[c:ce]
            n_cond += 1
            if "(IOPATH" in block:
                # state-dependent delay: dropped (the unconditional IOPATH covers the path)
                for a, b, full in iopaths(block):
                    conds.setdefault((a, b), []).append(full)
            else:
                # timing-check port with a condition, (COND ENABLE_RN === 1'b1 (posedge D)): keep the bare port;
                # the check then annotates the conditioned $setuphold of the model as well
                inner = block[len("(COND"):-1].strip()
                if inner.endswith(")"):
                    depth = 0
                    for j in range(len(inner) - 1, -1, -1):
                        depth += {")": 1, "(": -1}.get(inner[j], 0)
                        if depth == 0:
                            port = inner[j:]
                            break
                else:
                    port = inner.split()[-1]
                pieces.append(port)
                n_tc += 1
            k = ce
        body = "".join(pieces)
        for a, b, _ in iopaths(body):
            uncond.add((a, b))
        missing = [p for p in conds if p not in uncond]
        if missing:
            add = []
            for p in missing:
                # largest delay: keep the entry with the largest numbers (compare by sum of all values)
                def weight(e):
                    return sum(float(x) for x in re.findall(r"-?\d+\.\d+", e))
                add.append("    " + max(conds[p], key=weight))
                n_promoted += 1
            idx = body.find("(ABSOLUTE")
            if idx >= 0:
                ins = body.find("\n", idx) + 1
                body = body[:ins] + "\n".join(add) + "\n" + body[ins:]
        body = re.sub(r"\n[ \t]*\n", "\n", body)
        cell = body
    out.append(text[pos:m.start()])
    out.append(cell)
    pos = end
out.append(text[pos:])
res = "".join(out)
assert "(COND" not in res
open(dst, "w").write(res)
print(f"sdf_nocond: {n_cells} cells, {n_cond - n_tc} COND delay entries removed, {n_tc} timing-check port conditions "
      f"removed, {n_promoted} port pairs had no unconditional entry (largest conditional delay promoted)")
