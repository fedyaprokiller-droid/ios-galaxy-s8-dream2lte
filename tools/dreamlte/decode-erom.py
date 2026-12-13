#!/usr/bin/env python3
"""Decode a Broadcom DMP EROM dump (the core list of an AXI chip).

The parser is a direct port of brcmf_chip_dmp_erom_scan() and
brcmf_chip_dmp_get_regaddr() from Linux's brcmfmac chip.c, so the core
bases and wrappers it prints are exactly what brcmfmac would use.

Input: a text file (or stdin) with the EROM dwords in reading order, one
or more per line, as hex.  Everything that is not a hex token is ignored,
so the "SWEET PCIE: 7: erom 18111000: ..." lines can be pasted as is.

Usage:
    python decode-erom.py erom-words.txt [base]

base defaults to 0x18111000, the BCM4361's EROM pointer (chipcommon
0xFC on this board).
"""

import re
import sys

DESC_TYPE_MSK = 0x0000000F
DESC_EMPTY = 0x00000000
DESC_VALID = 0x00000001
DESC_COMPONENT = 0x00000001
DESC_MASTER_PORT = 0x00000003
DESC_ADDRESS = 0x00000005
DESC_ADDRSIZE_GT32 = 0x00000008
DESC_EOT = 0x0000000F

COMP_DESIGNER = 0xFFF00000
COMP_DESIGNER_S = 20
COMP_PARTNUM = 0x000FFF00
COMP_PARTNUM_S = 8
COMP_CLASS = 0x000000F0
COMP_CLASS_S = 4
COMP_REVISION = 0xFF000000
COMP_REVISION_S = 24
COMP_NUM_SWRAP = 0x00F80000
COMP_NUM_SWRAP_S = 19
COMP_NUM_MWRAP = 0x0007C000
COMP_NUM_MWRAP_S = 14
COMP_NUM_SPORT = 0x00003E00
COMP_NUM_SPORT_S = 9
COMP_NUM_MPORT = 0x000001F0
COMP_NUM_MPORT_S = 4

SLAVE_ADDR_BASE = 0xFFFFF000
SLAVE_ADDR_BASE_S = 12
SLAVE_PORT_NUM = 0x00000F00
SLAVE_PORT_NUM_S = 8
SLAVE_TYPE = 0x000000C0
SLAVE_TYPE_S = 6
SLAVE_TYPE_SLAVE = 0
SLAVE_TYPE_BRIDGE = 1
SLAVE_TYPE_SWRAP = 2
SLAVE_TYPE_MWRAP = 3
SLAVE_SIZE_TYPE = 0x00000030
SLAVE_SIZE_TYPE_S = 4
SLAVE_SIZE_4K = 0
SLAVE_SIZE_8K = 1
SLAVE_SIZE_16K = 2

# Only the ids a BCM4361 (or its neighbours) can have; brcmfmac knows more.
CORE_NAMES = {
    0x800: "chipcommon",
    0x812: "802.11 (d11)",
    0x813: "PHY A",
    0x814: "PHY B",
    0x815: "PHY G",
    0x820: "PCIe",
    0x821: "PHY N",
    0x824: "ARM 1176",
    0x825: "ARM 7TDMI",
    0x826: "PHY LP",
    0x827: "PMU",
    0x828: "PHY SSN",
    0x82A: "ARM CM3",
    0x82B: "PHY HT",
    0x82D: "MAC GBIT",
    0x82F: "PCIe RC",
    0x835: "SDR/DDR1 mem ctl",
    0x837: "SHIM",
    0x83B: "PHY AC",
    0x83C: "PCIe2",
    0x83E: "ARM CR4",
    0x840: "GCI",
    0x847: "ARM CA7",
}


class NeedMoreWords(Exception):
    def __init__(self, index):
        self.index = index


class Erom:
    def __init__(self, words, base):
        self.words = words
        self.base = base
        self.pos = 0  # index into words, in dwords

    def read(self):
        if self.pos >= len(self.words):
            raise NeedMoreWords(self.pos)
        val = self.words[self.pos]
        self.pos += 1
        return val

    def rew(self, n):
        self.pos -= n


def desc_type(val):
    t = val & DESC_TYPE_MSK
    if (t & ~DESC_ADDRSIZE_GT32) == DESC_ADDRESS:
        t = DESC_ADDRESS
    return t


def get_regaddr(e):
    """Return (base, wrap, err) and leave e.pos at the next descriptor."""
    regbase = 0
    wrapbase = 0
    val = e.read()
    kind = desc_type(val)
    if kind == DESC_MASTER_PORT:
        wraptype = SLAVE_TYPE_MWRAP
    elif kind == DESC_ADDRESS:
        e.rew(1)
        wraptype = SLAVE_TYPE_SWRAP
    else:
        e.rew(1)
        return 0, 0, True

    while True:
        while True:
            val = e.read()
            kind = desc_type(val)
            if kind == DESC_EOT:
                e.rew(1)
                return 0, 0, True
            if kind == DESC_ADDRESS or kind == DESC_COMPONENT:
                break
        if kind == DESC_COMPONENT:
            e.rew(1)
            return regbase, wrapbase, False
        if val & DESC_ADDRSIZE_GT32:
            e.read()
        sztype = (val & SLAVE_SIZE_TYPE) >> SLAVE_SIZE_TYPE_S
        if sztype == 3:  # DMP_SLAVE_SIZE_DESC
            szdesc = e.read()
            if szdesc & DESC_ADDRSIZE_GT32:
                e.read()
        if sztype != SLAVE_SIZE_4K and sztype != SLAVE_SIZE_8K:
            continue
        stype = (val & SLAVE_TYPE) >> SLAVE_TYPE_S
        if regbase == 0 and stype == SLAVE_TYPE_SLAVE:
            regbase = val & SLAVE_ADDR_BASE
        if wrapbase == 0 and stype == wraptype:
            wrapbase = val & SLAVE_ADDR_BASE
        if regbase != 0 and wrapbase != 0:
            return regbase, wrapbase, False


def scan(words, base):
    e = Erom(words, base)
    cores = []
    why = "EOT"
    while True:
        try:
            val = e.read()
        except NeedMoreWords as more:
            why = "ran out of words at index %d" % more.index
            break
        kind = desc_type(val)
        if not (val & DESC_VALID):
            continue
        if kind == DESC_EOT:
            break
        if kind == DESC_EMPTY or kind != DESC_COMPONENT:
            continue

        core_id = (val & COMP_PARTNUM) >> COMP_PARTNUM_S
        designer = (val & COMP_DESIGNER) >> COMP_DESIGNER_S
        core_class = (val & COMP_CLASS) >> COMP_CLASS_S
        addr = base + (e.pos - 1) * 4
        try:
            val2 = e.read()
        except NeedMoreWords as more:
            why = "ran out of words at index %d (component 0x%x)" % (
                more.index, core_id)
            break
        if (val2 & DESC_TYPE_MSK) != DESC_COMPONENT:
            why = "component 0x%x at %08x has no second word" % (core_id, addr)
            break
        nmw = (val2 & COMP_NUM_MWRAP) >> COMP_NUM_MWRAP_S
        nsw = (val2 & COMP_NUM_SWRAP) >> COMP_NUM_SWRAP_S
        rev = (val2 & COMP_REVISION) >> COMP_REVISION_S

        if nmw + nsw == 0 and core_id not in (0x827, 0x840):
            continue

        try:
            rbase, wrap, err = get_regaddr(e)
        except NeedMoreWords as more:
            why = "ran out of words at index %d (component 0x%x)" % (
                more.index, core_id)
            break
        if err:
            continue

        cores.append({
            "id": core_id,
            "designer": designer,
            "class": core_class,
            "rev": rev,
            "base": rbase,
            "wrap": wrap,
            "at": addr,
        })
    return cores, why


def main(argv):
    if len(argv) < 2:
        data = sys.stdin.read()
        base = 0x18111000
    else:
        with open(argv[1], "r", encoding="utf-8", errors="replace") as f:
            data = f.read()
        base = int(argv[2], 0) if len(argv) > 2 else 0x18111000

    lines = data.splitlines()
    erom_lines = [l for l in lines
                  if re.search(r"erom\s+[0-9A-Fa-f]{8}:", l, re.IGNORECASE)]
    if erom_lines:
        lines = erom_lines

    words = []
    for line in lines:
        # Log lines look like "SWEET PCIE: 7: erom 18111000: w0 w1 w2 w3";
        # the "erom <addr>:" prefix is not part of the word list.
        line = re.sub(r"^.*?erom\s+[0-9A-Fa-f]{8}:", "", line, flags=re.IGNORECASE)
        for tok in re.findall(r"(?<![0-9A-Za-z])(?:0x)?([0-9A-Fa-f]{8})(?![0-9A-Za-z])", line):
            words.append(int(tok, 16))
    if not words:
        print("no 8-digit hex dwords found")
        return 2

    print("EROM at %08x, %d words (%d bytes)" % (base, len(words), len(words) * 4))
    cores, why = scan(words, base)
    for c in cores:
        name = CORE_NAMES.get(c["id"], "?")
        print("  core %04x %-16s rev %02x  base %08x  wrap %08x  designer %03x class %u"
              % (c["id"], name, c["rev"], c["base"], c["wrap"],
                 c["designer"], c["class"]))
    print("  %d core(s); scan stopped: %s" % (len(cores), why))
    return 0 if cores else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
