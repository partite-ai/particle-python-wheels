#!/usr/bin/env python3
"""Check that each wheel's extension modules match its ABI tag.

    check-wheel-abi.py --stable-abi <stable_abi.toml> <wheel>...

A wheel tagged cpXY-cpXY may only hold modules named
*.cpython-XY-wasm32-wasi.so: Python XY looks for nothing else, so a
module named for another version is silently never imported.

A wheel tagged cpXY-abi3 may only hold modules named *.abi3.so (or
plain *.so), and those modules may import, from CPython, only what the
stable ABI promises (<stable_abi.toml> is CPython's Misc/stable_abi.toml).
A module that uses more of the C API than that loads on later Pythons
and then misbehaves: struct layouts and internals change between
minor versions.

A module's CPython imports are the Py*/_Py* names in its wasm import
section (the `env` functions and the GOT.mem / GOT.func entries that
dynamic linking resolves against libpython).

And every module may only NEED (its dylink.0 section) the shared
libraries the Python runtime that loads it provides, or that the wheel
carries itself: one that needs anything else can't be loaded. The
runtime provides the C++ runtime (wasi-sdk's exceptions build of
libc++, libc++abi and libunwind), so a C++ module links against it.

Every wheel must also carry its license files (PEP 639): at least one
License-File in METADATA, each present under .dist-info/licenses/.
"""

import argparse
import re
import sys
import tomllib
import zipfile

MODULE_SUFFIX = re.compile(r"\.(cpython-(\d+)-wasm32-wasi|abi3)?\.so$")

# The shared libraries the runtime provides: particle's Python engine
# (its engine.json, C++ runtime included) and the libdl.so its linker adds.
RUNTIME_LIBRARIES = re.compile(
    r"^(libc|libdl|libffi|libpython3\.\d+|libc\+\+|libc\+\+abi|libunwind|"
    r"libwasi-emulated-(signal|getpid|process-clocks))\.so$")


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


def wasm_needed(data):
    """The shared libraries a wasm module's dylink.0 section NEEDs, or
    None if it has no dylink.0 (so it can't be linked as a library)."""
    if data[:4] != b"\0asm":
        raise ValueError("not a wasm module")
    pos = 8
    while pos < len(data):
        section = data[pos]
        size, pos = leb128(data, pos + 1)
        end = pos + size
        if section == 0:
            sname, sub = name(data, pos)
            if sname == "dylink.0":
                while sub < end:
                    kind = data[sub]
                    ssize, sub = leb128(data, sub + 1)
                    if kind == 2:  # WASM_DYLINK_NEEDED
                        count, q = leb128(data, sub)
                        needed = []
                        for _ in range(count):
                            lib, q = name(data, q)
                            needed.append(lib)
                        return needed
                    sub += ssize
                return []
        pos = end
    return None


def wasm_imports(data):
    """The (module, name) pairs of a wasm module's import section."""
    if data[:4] != b"\0asm":
        raise ValueError("not a wasm module")
    pos = 8
    while pos < len(data):
        section = data[pos]
        size, pos = leb128(data, pos + 1)
        end = pos + size
        if section == 2:
            count, pos = leb128(data, pos)
            imports = []
            for _ in range(count):
                mod, pos = name(data, pos)
                field, pos = name(data, pos)
                kind = data[pos]
                pos += 1
                if kind == 0:  # func: type index
                    _, pos = leb128(data, pos)
                elif kind == 1:  # table: reftype, limits
                    pos = limits(data, pos + 1)
                elif kind == 2:  # memory: limits
                    pos = limits(data, pos)
                elif kind == 3:  # global: valtype, mutability
                    pos += 2
                elif kind == 4:  # tag: attribute, type index
                    _, pos = leb128(data, pos + 1)
                else:
                    raise ValueError(f"unknown import kind {kind}")
                imports.append((mod, field))
            return imports
        pos = end
    return []


def stable_abi(path):
    with open(path, "rb") as f:
        doc = tomllib.load(f)
    return set(doc.get("function", {})) | set(doc.get("data", {}))


def check_licenses(path, wheel):
    """Each License-File in METADATA exists under .dist-info/licenses/."""
    names = wheel.namelist()
    meta = [n for n in names if n.count("/") == 1 and n.endswith(".dist-info/METADATA")]
    if not meta:
        return [f"{path}: no .dist-info/METADATA"]
    dist_info = meta[0].rsplit("/", 1)[0]
    header = wheel.read(meta[0]).decode("utf-8").split("\n\n", 1)[0]
    files = [line.split(":", 1)[1].strip() for line in header.splitlines()
             if line.startswith("License-File:")]
    if not files:
        return [f"{path}: no License-File in METADATA (the wheel must carry its license files)"]
    return [f"{path}: License-File {f} is not in {dist_info}/licenses/"
            for f in files if f"{dist_info}/licenses/{f}" not in names]


def check_wheel(path, stable):
    problems = []
    with zipfile.ZipFile(path) as wheel:
        tag = None
        for info in wheel.namelist():
            if info.endswith(".dist-info/WHEEL"):
                for line in wheel.read(info).decode().splitlines():
                    if line.startswith("Tag:"):
                        tag = line.split(":", 1)[1].strip()
        if tag is None:
            return [f"{path}: no Tag in .dist-info/WHEEL"]
        problems += check_licenses(path, wheel)
        py, abi, _plat = tag.split("-")
        carried = {m.rsplit("/", 1)[-1] for m in wheel.namelist() if m.endswith(".so")}
        for member in wheel.namelist():
            m = MODULE_SUFFIX.search(member)
            if not m:
                continue
            needed = wasm_needed(wheel.read(member))
            if needed is None:
                problems.append(f"{member}: no dylink.0 section (stripped?), so it can't be loaded")
                needed = []
            missing = [lib for lib in needed
                       if not RUNTIME_LIBRARIES.match(lib) and lib not in carried]
            if missing:
                problems.append(f"{member}: needs {', '.join(missing)}, which the runtime doesn't provide")
            if abi == "abi3":
                if m.group(2):
                    problems.append(f"{member}: named for one Python version in a {tag} wheel")
                imports = wasm_imports(wheel.read(member))
                cpython = sorted({f for mod, f in imports
                                  if mod in ("env", "GOT.mem", "GOT.func")
                                  and re.match(r"_?Py", f)} - stable)
                if cpython:
                    problems.append(
                        f"{member}: {len(cpython)} CPython symbols outside the stable ABI "
                        f"in a {tag} wheel: {' '.join(cpython[:8])}"
                        + (" ..." if len(cpython) > 8 else ""))
            elif abi == py:
                if m.group(2) and "cp" + m.group(2) != py:
                    problems.append(f"{member}: named for cp{m.group(2)} in a {tag} wheel")
            else:
                problems.append(f"{path}: unexpected ABI tag {abi}")
    return problems


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--stable-abi", required=True, help="CPython's Misc/stable_abi.toml")
    p.add_argument("wheels", nargs="+")
    args = p.parse_args()
    stable = stable_abi(args.stable_abi)
    problems = []
    for w in args.wheels:
        problems += check_wheel(w, stable)
    for msg in problems:
        print(f"check-wheel-abi: {msg}", file=sys.stderr)
    if problems:
        sys.exit(1)
    print(f"check-wheel-abi: {len(args.wheels)} wheels match their ABI tags, link with the runtime and carry their licenses")


if __name__ == "__main__":
    main()
