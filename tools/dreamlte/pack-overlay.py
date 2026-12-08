#!/usr/bin/env python3
"""Pack the parts of a Procursus bootstrap we need into a small overlay tar.

The guest installer extracts this tar straight into the mounted iOS root, so
member names keep their original './bin/...' form and symlinks stay symlinks
(Python copies the TarInfo, Windows never materialises them).
"""
import sys, tarfile, time

src, dst = sys.argv[1], sys.argv[2]

# Top-level prefixes that make up the shell/toolset. /usr/sbin is only needed
# for sysctl, and /private/etc only for the login/profile files.
WANT_DIRS = (
    './bin/',
    './usr/bin/',
    './usr/lib/',
    './usr/libexec/',
    './usr/share/terminfo/',
    './usr/share/locale/',
    './usr/share/misc/',
)
WANT_FILES = (
    './usr/sbin/sysctl',
    './private/etc/profile',
    './private/etc/zprofile',
    './private/etc/pam.d/',
    './private/etc/profile.d/',
    './private/etc/sudoers',
    './private/etc/sudoers.d/',
    './private/etc/ssl/',
)
SKIP_PARTS = ('/man/', '/include/', '/doc/')

# Stock files whose path also exists in the Procursus bootstrap but whose
# identity the kernel checks at boot. Extracting these over the iOS root panics
# the boot task ("code signing identity mismatch ... dirs_cleaner,
# /usr/libexec/dirs_cleaner"). /usr/bin/ltop is harmless but equally stock.
EXCLUDE = {
    './usr/libexec/dirs_cleaner',
    './usr/bin/ltop',
}

added = 0
skipped = 0
excluded = 0
with tarfile.open(src, 'r') as tin, tarfile.open(dst, 'w') as tout:
    for m in tin:
        name = m.name
        if name in ('.', './'):
            continue
        if name in EXCLUDE:
            excluded += 1
            print('excluded stock file %s' % name)
            continue
        if not (name.startswith(WANT_DIRS) or name in WANT_FILES or
                any(name.startswith(p) for p in WANT_FILES if p.endswith('/'))):
            skipped += 1
            continue
        if any(p in name for p in SKIP_PARTS):
            skipped += 1
            continue
        if m.isreg():
            f = tin.extractfile(m)
            if f is None:
                continue
            tout.addfile(m, f)
        else:
            tout.addfile(m)
        added += 1

print('packed %d members (%d skipped, %d excluded) into %s' % (added, skipped, excluded, dst))
