
#!/usr/bin/env python3
"""Alias flat VCD nets to their connected OpenSTA pins without changing events.

The OpenSTA build used here matches VCD variable names to pins, not nets.
The pin map is taken from the linked netlist, not inferred from signal names.
"""
import argparse
from collections import defaultdict
from pathlib import Path
import shutil

SCOPE = ("chip_tb", "u_chip0", "u_n")


def names_in_scope(header):
    stack = []
    parents_end = None
    nets = {}
    existing = set()
    for i, line in enumerate(header):
        fields = line.split()
        if not fields:
            continue
        if fields[0] == "$scope":
            stack.append(fields[2])
        elif fields[0] == "$upscope":
            if tuple(stack) == SCOPE:
                parents_end = i
            stack.pop()
        elif fields[0] == "$var" and tuple(stack[:len(SCOPE)]) == SCOPE:
            name = fields[4].removeprefix("\\")
            path = "/".join(stack[len(SCOPE):] + [name])
            existing.add(path)
            if tuple(stack) == SCOPE and fields[2] == "1":
                prior = nets.setdefault(name, fields[3])
                if prior != fields[3]:
                    raise ValueError(f"Conflicting identifiers for {name}")
    if parents_end is None or not nets:
        raise ValueError("Missing flat activity in expected chip scope")
    return parents_end, nets, existing


def add_aliases(waveform, net_map, output):
    with waveform.open("r", encoding="ascii") as raw:
        header = []
        for line in raw:
            header.append(line)
            if line.lstrip().startswith("$enddefinitions"):
                break
        else:
            raise ValueError("Missing VCD header terminator")
        parents_end, nets, existing = names_in_scope(header)
        aliases = defaultdict(list)
        with net_map.open() as mapping:
            for line in mapping:
                pin, net = line.rstrip("\n").split("\t")
                if net in nets and pin not in existing:
                    parts = pin.split("/")
                    if len(parts) != 2:
                        raise ValueError(f"Expected flat-netlist instance/pin: {pin}")
                    inst, port = parts
                    aliases[inst].append((nets[net], port))
        if not aliases:
            raise ValueError("No pin aliases matched the VCD")
        temp = output.with_suffix(output.suffix + ".tmp")
        # Binary copy keeps the original event stream byte-for-byte.
        with temp.open("wb") as dest:
            dest.write("".join(header[:parents_end]).encode("ascii"))
            for inst, items in sorted(aliases.items()):
                dest.write(f"$scope module {inst} $end\n".encode("ascii"))
                for code, port in items:
                    dest.write(f"$var wire 1 {code} {port} $end\n".encode("ascii"))
                dest.write(b"$upscope $end\n")
            dest.write("".join(header[parents_end:]).encode("ascii"))
            with waveform.open("rb") as events:
                events.seek(sum(len(line) for line in header))
                shutil.copyfileobj(events, dest, length=1024 * 1024)
        temp.replace(output)
    print(f"{len(nets)} scalar net names, {sum(map(len, aliases.values()))} leaf-pin aliases")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("waveform", type=Path)
    parser.add_argument("pin_to_net", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.waveform.resolve() == args.output.resolve():
        parser.error("Use a separate file for the annotated waveform")
    add_aliases(args.waveform, args.pin_to_net, args.output)


if __name__ == "__main__":
    main()
