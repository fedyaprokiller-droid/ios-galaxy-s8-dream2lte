#!/usr/bin/env python3
"""Resolve kernel text addresses to symbols using the built kernel's Mach-O
symbol table.

The development kernel keeps its symbols even though there is no dSYM, and it
is linked at a fixed base, so a runtime `caller 0xfffffff007...` address maps
straight to an `n_value`.  This works on Windows (pure Python), unlike the
userland symbolication that needs SYSTEMOS.dmg/dyld_shared_cache.

Usage:
    python tools/dreamlte/sym.py out/ci-xnu-RUN/kernel.development.a5xelte \
        0xfffffff0074086e0 0xfffffff007428488

Addresses may also be given without the 0x prefix.  If no address is given,
addresses are read from stdin, one per line.
"""
import bisect
import struct
import sys


def load_symbols(path):
    d = open(path, "rb").read()
    magic = struct.unpack_from("<I", d, 0)[0]
    if magic != 0xFEEDFACF:
        raise SystemExit("not a thin 64-bit little-endian Mach-O: %#x" % magic)
    ncmds = struct.unpack_from("<I", d, 16)[0]
    off = 32
    symoff = nsyms = stroff = strsize = 0
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", d, off)
        if cmd == 0x2:  # LC_SYMTAB
            symoff, nsyms, stroff, strsize = struct.unpack_from("<IIII", d, off + 8)
        off += cmdsize
    if not symoff or not nsyms:
        raise SystemExit("kernel has no LC_SYMTAB")
    strtab = d[stroff:stroff + strsize]
    syms = []
    for i in range(nsyms):
        n_strx, n_type, _n_sect, _n_desc, n_value = struct.unpack_from(
            "<IBBHQ", d, symoff + i * 16)
        if (n_type & 0x0E) == 0x0E and n_value:  # N_SECT, defined
            syms.append((n_value, n_strx))
    syms.sort()
    values = [v for v, _ in syms]
    return syms, values, strtab


def symbol_name(strtab, n_strx):
    end = strtab.find(b"\x00", n_strx)
    return strtab[n_strx:end].decode("utf-8", "replace")


def resolve(syms, values, strtab, addr):
    i = bisect.bisect_right(values, addr) - 1
    if i < 0:
        return None
    value, n_strx = syms[i]
    return symbol_name(strtab, n_strx), addr - value


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 1
    syms, values, strtab = load_symbols(argv[1])
    raw = argv[2:]
    if not raw:
        raw = [l.strip() for l in sys.stdin if l.strip()]
    for text in raw:
        addr = int(text, 16) if not text.lower().startswith("0x") else int(text, 16)
        hit = resolve(syms, values, strtab, addr)
        if not hit or hit[1] >= 0x1000000:
            print("%#x -> <outside kernel text>" % addr)
        else:
            name, delta = hit
            print("%#x -> %s+%#x" % (addr, name, delta))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
