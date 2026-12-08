#!/bin/bash
# Guest side of restore-system.ps1: put the original Apple system binaries back
# into an iOS 16 HFS+ root image, offline, inside the helper VM.
#
# The Procursus overlay used by install-apps.sh overwrote two files that the
# kernel checks by code-signing identity at boot:
#
#   /usr/libexec/dirs_cleaner  observed=dirs_cleaner  expected=com.apple.dirs_cleaner
#   /usr/bin/ltop              (not boot critical, but also a stock binary)
#
# Both are copied back from the pristine whole-disk image with `cp -a`, so the
# mode (0555 for dirs_cleaner), owner and data come from the reference volume.
#
# job layout (unpacked into /work):
#   restore-system.sh            this script
#   expected/dirs_cleaner.sha256 expected SHA-256 of the pristine file
#   expected/ltop.sha256
#
# disks: d0 = image to fix (rw), d1 = pristine reference (ro)
set -eu

DISK=${DISK:-/work/disk}
BASE=${BASE:-/work/base}
MNT=${MNT:-/ios}
SRC=${SRC:-/src}
EXPECTED=/work/expected

say() { echo "FIX: $*"; }
fail() { echo "FIX: $*"; exit 1; }

[ -b "$DISK" ] || fail "$DISK is not a block device"
# The initrd normally links the second virtio disk to /work/base; fall back to
# scanning for it in case the helper changed the naming.
if [ ! -b "$BASE" ]; then
	for d in /dev/vd* /dev/sd*; do
		[ -b "$d" ] || continue
		[ "$(readlink -f "$d")" = "$(readlink -f "$DISK")" ] && continue
		BASE=$d
		break
	done
fi
[ -b "$BASE" ] || fail "no pristine reference disk (looked at $BASE and /dev/vd*,/dev/sd*)"
say "target $DISK, reference $BASE"

check_hash() {
	file=$1 expect_file=$2 label=$3
	[ -f "$file" ] || fail "$label: $file does not exist"
	[ -f "$expect_file" ] || fail "$label: no expected hash at $expect_file"
	got=$(sha256sum "$file" | awk '{print toupper($1)}')
	want=$(tr -d ' \t\r\n' < "$expect_file" | tr '[:lower:]' '[:upper:]')
	[ "$got" = "$want" ] || fail "$label: sha256 $got != expected $want"
	say "$label: sha256 ok ($got)"
}

# 1. Settle the volume while it is unmounted.
round=0
while :; do
	round=$((round + 1))
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	fsck.hfsplus -f -y "$DISK" > /tmp/fsck.log 2>&1 || true
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	if fsck.hfsplus -f -n "$DISK" > /tmp/fsck-n.log 2>&1; then
		say "fsck clean after $round round(s)"
		break
	fi
	say "fsck round $round not clean: $(tail -2 /tmp/fsck-n.log | tr '\n' ' ')"
	[ "$round" -ge 4 ] && fail "the volume will not settle, nothing written"
done

mkdir -p "$MNT" "$SRC"
mount -t hfsplus -o force,ro "$BASE" "$SRC" || fail "cannot mount the pristine reference read-only"
mount -t hfsplus -o force,rw "$DISK" "$MNT" || { umount "$SRC" 2>/dev/null || true; fail "cannot mount $DISK read-write"; }
cleanup() {
	cd /
	umount "$MNT" 2>/dev/null || true
	umount "$SRC" 2>/dev/null || true
}
trap cleanup EXIT

[ -d "$MNT/System/Library/CoreServices" ] || fail "not an iOS root on $DISK"
[ -d "$SRC/System/Library/CoreServices" ] || fail "not an iOS root on $BASE"

# 2. Verify the reference files before touching the target.
check_hash "$SRC/usr/libexec/dirs_cleaner" "$EXPECTED/dirs_cleaner.sha256" 'reference dirs_cleaner'
check_hash "$SRC/usr/bin/ltop" "$EXPECTED/ltop.sha256" 'reference ltop'

say "before: $(stat -c '%s %a %U:%G' "$MNT/usr/libexec/dirs_cleaner" 2>/dev/null || echo 'dirs_cleaner missing')"
say "before: $(stat -c '%s %a %U:%G' "$MNT/usr/bin/ltop" 2>/dev/null || echo 'ltop missing')"

# 3. Restore in place, preserving mode/owner/timestamps from the reference.
cp -a "$SRC/usr/libexec/dirs_cleaner" "$MNT/usr/libexec/dirs_cleaner"
cp -a "$SRC/usr/bin/ltop" "$MNT/usr/bin/ltop"
chmod 555 "$MNT/usr/libexec/dirs_cleaner"
chmod 755 "$MNT/usr/bin/ltop"

# 4. Verify what is on disk, not what the cache thinks.
sync
blockdev --flushbufs "$DISK" 2>/dev/null || true
check_hash "$MNT/usr/libexec/dirs_cleaner" "$EXPECTED/dirs_cleaner.sha256" 'installed dirs_cleaner'
check_hash "$MNT/usr/bin/ltop" "$EXPECTED/ltop.sha256" 'installed ltop'
say "after: $(stat -c '%s %a %U:%G' "$MNT/usr/libexec/dirs_cleaner")"
say "after: $(stat -c '%s %a %U:%G' "$MNT/usr/bin/ltop")"

cleanup
trap - EXIT

# 5. Make sure the edit left a consistent volume.
round=0
while :; do
	round=$((round + 1))
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	fsck.hfsplus -f -y "$DISK" > /tmp/fsck2.log 2>&1 || true
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	if fsck.hfsplus -f -n "$DISK" > /tmp/fsck2-n.log 2>&1; then
		say "post-fix fsck clean after $round round(s)"
		break
	fi
	[ "$round" -ge 4 ] && fail "post-fix fsck will not settle"
done

say "ok"
