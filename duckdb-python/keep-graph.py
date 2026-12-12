#!/usr/bin/env python3
"""Write the wasm-metadce keep-graph for a linked _duckdb module.

usage: keep-graph.py BASE.json MODULE.so OUT.json

The roots are BASE's entries (PyInit + the dynamic linker's entry points)
plus every export the module also imports from GOT.mem or GOT.func. A
PIC module reaches its own vtables, typeinfo and address-taken functions
through the GOT whenever the symbol is preemptible, which every C++
template instantiation shared with libc++.so is; the linker resolves
those GOT imports from the module's exports, so pruning them leaves the
module unlinkable ("needs _ZTV... (global I32)").
"""

import json
import sys


def leb128(data, pos):
    result = shift = 0
    while True:
        b = data[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            return result, pos


def name(data, pos):
    n, pos = leb128(data, pos)
    return data[pos:pos + n].decode("utf-8"), pos + n


def limits(data, pos):
    flags = data[pos]
    _, pos = leb128(data, pos + 1)
    if flags & 1:
        _, pos = leb128(data, pos)
    return pos


def got_and_exports(data):
    if data[:4] != b"\0asm":
        raise ValueError("not a wasm module")
    got, exports = set(), set()
    pos = 8
    while pos < len(data):
        section = data[pos]
        size, pos = leb128(data, pos + 1)
        end = pos + size
        if section == 2:  # imports
            count, p = leb128(data, pos)
            for _ in range(count):
                mod, p = name(data, p)
                field, p = name(data, p)
                kind = data[p]
                p += 1
                if kind == 0:
                    _, p = leb128(data, p)
                elif kind == 1:
                    p = limits(data, p + 1)
                elif kind == 2:
                    p = limits(data, p)
                elif kind == 3:
                    p += 2
                elif kind == 4:
                    _, p = leb128(data, p + 1)
                else:
                    raise ValueError(f"unknown import kind {kind}")
                if mod in ("GOT.mem", "GOT.func"):
                    got.add(field)
        elif section == 7:  # exports
            count, p = leb128(data, pos)
            for _ in range(count):
                field, p = name(data, p)
                _, p = leb128(data, p + 1)
                exports.add(field)
        pos = end
    return got, exports


def main():
    base_path, module_path, out_path = sys.argv[1:]
    with open(base_path) as f:
        graph = json.load(f)
    with open(module_path, "rb") as f:
        got, exports = got_and_exports(f.read())
    have = {entry["export"] for entry in graph if "export" in entry}
    for sym in sorted((got & exports) - have):
        graph.append({"name": "got:" + sym, "root": True, "export": sym})
    with open(out_path, "w") as f:
        json.dump(graph, f, indent=1)
    print(f"  keep-graph: {len(have)} base roots + {len(graph) - len(have)} GOT-referenced exports")


if __name__ == "__main__":
    main()
