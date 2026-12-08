#!/usr/bin/env python3
"""Sync a local HFS+ image with the phone's current USERDATA, chunk by chunk.

  sync-chunks.py --image E:\\hakios\\ios16-s8bench.img [--adb adb.exe]
                 [--partition USERDATA] [--chunk-mib 32] [--report out.json]
                 [--dry-run] [--jobs 4]

The phone must be in TWRP (adb available, USERDATA not mounted). The script
hashes every chunk on the phone, compares with the local image and pulls only
the differing 32 MiB chunks, writing them at their offsets. The local image
then matches the phone exactly, so an offline edit only touches what it must.
"""
import argparse
import hashlib
import json
import os
import subprocess
import sys
import time

MIB = 1 << 20


def run_adb(adb, args, **kw):
    return subprocess.run([adb] + args, check=False, **kw)


def sha256_file_chunk(f, size, index):
    f.seek(index * size)
    h = hashlib.sha256()
    left = size
    while left:
        b = f.read(min(1 << 20, left))
        if not b:
            raise SystemExit('short read at chunk %d' % index)
        h.update(b)
        left -= len(b)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--image', required=True)
    ap.add_argument('--adb', default='adb')
    ap.add_argument('--partition', default='USERDATA')
    ap.add_argument('--chunk-mib', type=int, default=32)
    ap.add_argument('--report', default='')
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--jobs', type=int, default=1, help='reserved; pulls are sequential')
    args = ap.parse_args()

    size = args.chunk_mib * MIB
    total = os.path.getsize(args.image)
    if total % size:
        raise SystemExit('image size is not a multiple of %d MiB' % args.chunk_mib)
    chunks = total // size
    print('image %s: %d chunks of %d MiB (%.2f GiB)' % (
        args.image, chunks, args.chunk_mib, total / (1 << 30)))

    dev = run_adb(args.adb, ['shell',
                             'readlink -f /dev/block/platform/*/by-name/%s' % args.partition],
                  capture_output=True, text=True).stdout.strip()
    if not dev.startswith('/dev/block/'):
        raise SystemExit('partition %s not found (adb said %r)' % (args.partition, dev))
    print('phone partition: %s' % dev)
    run_adb(args.adb, ['shell', 'umount /data 2>/dev/null; umount /sdcard 2>/dev/null; true'])

    # Local hashes. Skip the known-zero tail quickly if the file really is zero
    # there: reading 16 GiB is cheap, but not free.
    zeros = bytes(size)
    zero_sha = hashlib.sha256(zeros).hexdigest()
    local = []
    print('hashing the local image...')
    with open(args.image, 'rb') as f:
        for i in range(chunks):
            f.seek(i * size)
            b = f.read(size)
            if len(b) != size:
                raise SystemExit('short local read at chunk %d' % i)
            local.append(zero_sha if b == zeros else hashlib.sha256(b).hexdigest())
            if i and i % 64 == 0:
                print('  local %d/%d' % (i, chunks), flush=True)

    # Remote hashes, streamed one line per chunk so a long run still reports.
    script = ('i=0; n=%d; while [ $i -lt $n ]; do '
              'dd if=%s bs=%d skip=$i count=1 2>/dev/null | sha256sum | cut -d" " -f1; '
              'i=$((i+1)); done' % (chunks, dev, size))
    print('hashing %s on the phone (this is the slow part)...' % dev)
    remote = []
    t0 = time.time()
    proc = subprocess.Popen([args.adb, 'shell', script], stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, bufsize=1)
    for line in proc.stdout:
        s = line.strip().split()[0] if line.strip() else ''
        if len(s) != 64:
            continue
        remote.append(s)
        if len(remote) % 32 == 0:
            print('  phone %d/%d (%.0fs)' % (len(remote), chunks, time.time() - t0), flush=True)
    rc = proc.wait()
    if rc or len(remote) != chunks:
        raise SystemExit('phone hashing failed (rc=%s, %d/%d chunks)' % (rc, len(remote), chunks))

    diff = [i for i in range(chunks) if local[i] != remote[i]]
    print('phone matches %d/%d chunks; %d differ (%.1f MiB to pull)' % (
        chunks - len(diff), chunks, len(diff), len(diff) * args.chunk_mib))

    report = {
        'image': args.image, 'device': dev, 'partition': args.partition,
        'chunk_mib': args.chunk_mib, 'chunks': chunks,
        'local': local, 'remote': remote, 'different': diff,
        'pulled': [], 'dry_run': args.dry_run,
    }
    if args.report:
        json.dump(report, open(args.report, 'w'), indent=1)

    if args.dry_run or not diff:
        print('dry run, nothing written' if args.dry_run else 'image already matches')
        return 0

    pulled = 0
    with open(args.image, 'r+b') as f:
        for n, i in enumerate(diff):
            for attempt in range(1, 4):
                p = subprocess.Popen([args.adb, 'exec-out',
                                      'dd if=%s bs=%d skip=%d count=1 2>/dev/null' % (dev, size, i)],
                                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                data = bytearray()
                while len(data) < size:
                    b = p.stdout.read(size - len(data))
                    if not b:
                        break
                    data += b
                p.wait()
                if len(data) == size and hashlib.sha256(data).hexdigest() == remote[i]:
                    break
                print('  chunk %d attempt %d bad (got %d bytes)' % (i, attempt, len(data)))
            else:
                raise SystemExit('could not pull chunk %d' % i)
            f.seek(i * size)
            f.write(data)
            f.flush()
            pulled += 1
            if pulled % 8 == 0 or pulled == len(diff):
                print('  pulled %d/%d (%.1f MiB), %.0fs' % (
                    pulled, len(diff), pulled * args.chunk_mib, time.time() - t0), flush=True)
        os.fsync(f.fileno())
    report['pulled'] = diff
    if args.report:
        json.dump(report, open(args.report, 'w'), indent=1)
    print('done: %d chunks written, image now matches the phone' % pulled)
    return 0


if __name__ == '__main__':
    sys.exit(main())
