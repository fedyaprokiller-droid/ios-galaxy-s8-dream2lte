#!/usr/bin/env python3
"""Print LC_LOAD_DYLIB / LC_RPATH / LC_ID_DYLIB and codesign entitlements for Mach-O files."""
import struct, sys, os, plistlib


def u32(b, o):
    return struct.unpack_from('<I', b, o)[0]


def parse(path):
    with open(path, 'rb') as f:
        data = f.read()
    fat_note = None
    if data[:4] == b'\xca\xfe\xba\xbe':
        nfat = struct.unpack_from('>I', data, 4)[0]
        slice_off = None
        for i in range(nfat):
            cputype, cpusub, off, size, align = struct.unpack_from('>iiIII', data, 8 + i * 20)
            if cputype == 0x0100000c:  # CPU_TYPE_ARM64
                slice_off, slice_size = off, size
                break
        if slice_off is None:
            return {'error': 'fat binary without arm64 slice'}
        fat_note = 'fat, arm64 slice at %d (%d bytes)' % (slice_off, slice_size)
        data = data[slice_off:slice_off + slice_size]
    if data[:4] != b'\xcf\xfa\xed\xfe':
        return {'error': 'not thin arm64 macho (%s)' % data[:4].hex()}
    ncmds = u32(data, 16)
    sizeofcmds = u32(data, 20)
    off = 32
    out = {'id': None, 'dylibs': [], 'rpaths': [], 'entitlements': None,
           'minos': None, 'sdk': None, 'platform': None, 'note': fat_note}
    csoff = cssize = None
    for _ in range(ncmds):
        cmd = u32(data, off)
        cmdsize = u32(data, off + 4)
        if cmd == 0x19:  # LC_SEGMENT_64
            seg = data[off + 8:off + 24].rstrip(b'\0').decode('utf-8', 'replace')
            if seg == '__LINKEDIT':
                pass
        elif cmd == 0xD:  # LC_ID_DYLIB
            name_off = u32(data, off + 8)
            out['id'] = data[off + name_off:off + cmdsize].split(b'\0')[0].decode('utf-8', 'replace')
        elif cmd in (0xC, 0x18 | 0x80000000, 0x1F | 0x80000000):  # LC_LOAD_DYLIB / weak / reexport
            name_off = u32(data, off + 8)
            out['dylibs'].append(data[off + name_off:off + cmdsize].split(b'\0')[0].decode('utf-8', 'replace'))
        elif cmd == 0x1C | 0x80000000:  # LC_RPATH
            name_off = u32(data, off + 8)
            out['rpaths'].append(data[off + name_off:off + cmdsize].split(b'\0')[0].decode('utf-8', 'replace'))
        elif cmd == 0x32:  # LC_BUILD_VERSION
            out['platform'] = u32(data, off + 8)
            out['minos'] = '%d.%d.%d' % (u32(data, off + 12) >> 16, (u32(data, off + 12) >> 8) & 0xff, u32(data, off + 12) & 0xff)
            out['sdk'] = '%d.%d.%d' % (u32(data, off + 16) >> 16, (u32(data, off + 16) >> 8) & 0xff, u32(data, off + 16) & 0xff)
        elif cmd == 0x24:  # LC_VERSION_MIN_IPHONEOS
            out['minos'] = '%d.%d.%d' % (u32(data, off + 8) >> 16, (u32(data, off + 8) >> 8) & 0xff, u32(data, off + 8) & 0xff)
        elif cmd == 0x1D:  # LC_CODE_SIGNATURE
            csoff = u32(data, off + 8)
            cssize = u32(data, off + 12)
        off += cmdsize
    if csoff is not None:
        blob = data[csoff:csoff + cssize]
        # superblob: magic, length, count, then index entries
        if len(blob) > 12 and u32(blob, 0) == 0xfade0cc0:
            count = u32(blob, 8)
            for i in range(count):
                etype = u32(blob, 12 + i * 8)
                eoff = u32(blob, 12 + i * 8 + 4)
                if etype == 5:  # entitlements
                    boff = u32(blob, eoff + 8)
                    try:
                        out['entitlements'] = plistlib.loads(blob[eoff + boff:])
                    except Exception as exc:
                        out['entitlements'] = 'parse error: %s' % exc
    return out


for p in sys.argv[1:]:
    print('===', p)
    r = parse(p)
    for k in ('error', 'id', 'minso', 'minos', 'sdk', 'rpaths', 'dylibs'):
        if r.get(k):
            print(' ', k, '=', r[k])
    ents = r.get('entitlements')
    if ents:
        print('  entitlements:')
        for k in sorted(ents):
            print('   ', k, '=', ents[k])
