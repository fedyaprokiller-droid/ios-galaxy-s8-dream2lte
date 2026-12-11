#!/bin/bash
# Guest side of install-s8bench.ps1. Runs inside the ASoftware helper VM, where
# job-run.sh has linked the iOS root image at /work/disk (disk serial d0) and
# unpacked the app at /work/app/NAME.app.
#
# The image is a bare whole-disk HFS+ volume (volume header at 1024), as
# flashed to USERDATA. TWRP has no HFS+ driver, so the app and the reset
# preferences are written offline here, then the image is flashed back.
#
# env: APPNAME  the .app to install (S8Bench.app), or empty when only a CLI
#      WORK_IPA the .ipa to take it from (preferred: a zip keeps the Unix modes)
#      CLI_SRC  a single executable to install into /usr/local/bin (optional)
#      CLI_NAME its file name in /usr/local/bin
#      IPA_COPY a raw .ipa to also place in /var/mobile/Documents/IPA_DIR
#      IPA_DIR  destination directory name under Documents (default IPA)
#      DISK     block device to edit (default /work/disk)
#      RESET_PREFS  1 to delete the stuck Accessibility / text-size prefs
#      SETUP_DONE   1 to mark the Setup assistant finished (purplebuddy)
set -eu

DISK=${DISK:-/work/disk}
APPNAME=${APPNAME:-}
RESET_PREFS=${RESET_PREFS:-1}
SETUP_DONE=${SETUP_DONE:-0}
WORK_IPA=${WORK_IPA:-}
CLI_SRC=${CLI_SRC:-}
CLI_NAME=${CLI_NAME:-}
IPA_COPY=${IPA_COPY:-}
IPA_DIR=${IPA_DIR:-IPA}
MNT=/ios

[ -b "$DISK" ] || { echo "S8BENCH: $DISK is not a block device"; exit 2; }
[ -n "$APPNAME" ] || [ -n "$CLI_SRC" ] || [ -n "$IPA_COPY" ] || [ "$SETUP_DONE" = 1 ] || {
	echo "S8BENCH: no app, CLI, ipa copy or setup-done edit was staged"; exit 2; }
if [ -n "$APPNAME" ]; then
if [ -n "$WORK_IPA" ]; then
	[ -f "$WORK_IPA" ] || { echo "S8BENCH: no ipa at $WORK_IPA"; exit 2; }
	# A zip stores each entry's Unix mode in external_attr. Windows loses them
	# when an .app is copied as files, so extract from the .ipa itself.
	rm -rf /work/unpacked
	python3 - "$WORK_IPA" /work/unpacked <<'PY'
import os, sys, zipfile
ipa, out = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(ipa)
entries = [i for i in z.infolist() if i.filename.startswith('Payload/')]
if not entries:
    raise SystemExit('S8BENCH: the ipa has no Payload/')
for i in entries:
    rel = i.filename[len('Payload/'):]
    if not rel:
        continue
    dest = os.path.join(out, rel)
    if i.is_dir():
        os.makedirs(dest, exist_ok=True)
        continue
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    with open(dest, 'wb') as f:
        f.write(z.read(i))
    mode = (i.external_attr >> 16) & 0o777
    if mode:
        os.chmod(dest, mode)
print('S8BENCH: unpacked %d entries from %s' % (len(entries), os.path.basename(ipa)))
PY
	SRC=/work/unpacked/$APPNAME
else
	SRC=/work/app/$APPNAME
fi
[ -d "$SRC" ] || { echo "S8BENCH: no staged app at $SRC"; exit 2; }
fi  # APPNAME
if [ -n "$CLI_SRC" ]; then
	[ -f "$CLI_SRC" ] || { echo "S8BENCH: no staged CLI at $CLI_SRC"; exit 2; }
	[ -n "$CLI_NAME" ] || CLI_NAME=$(basename "$CLI_SRC")
fi

# Settle the volume while it is unmounted. iOS may have left a journal (Linux
# ignores it), and a failed earlier pass may have left orphaned blocks; the
# reference disk scripts use the same repair-until-clean loop.
round=0
while :; do
	round=$((round + 1))
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	fsck.hfsplus -f -y "$DISK" > /tmp/fsck.log 2>&1 || true
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	if fsck.hfsplus -f -n "$DISK" > /tmp/fsck-n.log 2>&1; then
		echo "S8BENCH: fsck clean after $round round(s)"
		break
	fi
	echo "S8BENCH: fsck round $round not clean: $(tail -2 /tmp/fsck-n.log | tr '\n' ' ')"
	if [ "$round" -ge 4 ]; then
		echo "S8BENCH: the volume will not settle, nothing written"
		exit 1
	fi
done

mkdir -p "$MNT"
mount -t hfsplus -o force,rw "$DISK" "$MNT"
cleanup() {
	cd /
	umount "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

# Not just any HFS+ volume: the iOS root has this tree.
[ -d "$MNT/System/Library/CoreServices" ] || { echo "S8BENCH: not an iOS root on $DISK"; exit 1; }
[ -d "$MNT/Applications" ] || { echo "S8BENCH: the root has no /Applications"; exit 1; }

echo "S8BENCH: volume $(basename "$(cat "$MNT/.disk_label" 2>/dev/null || echo HFS+)") at $MNT"
echo "S8BENCH: free before: $(df -h "$MNT" | tail -1 | awk '{print $4}')"

# /Applications/S8Bench.app, as apply-apps.sh installs a system app: replace,
# root:wheel files, bundle directory root:admin 0775.
if [ -n "$APPNAME" ]; then
APP=$MNT/Applications/$APPNAME
if [ -e "$APP" ]; then
	rm -rf "$APP"
	echo "S8BENCH: replaced the existing $APPNAME"
fi
cp -a "$SRC" "$MNT/Applications/"
chown -R 0:0 "$APP"
chown 0:80 "$APP"
chmod 775 "$APP"
# Dirs traversable, plain files readable; the main executable always +x (a
# Windows copy of the .app arrives with mode 666 and no exec bit).
find "$APP" -type d -exec chmod 755 {} +
find "$APP" -type f ! -perm -u+x -exec chmod 644 {} +
chmod 755 "$APP/$(basename "$APPNAME" .app)"
[ -f "$APP/Info.plist" ] || { echo "S8BENCH: the copy has no Info.plist"; exit 1; }
echo "S8BENCH: installed $APP ($(du -sh "$APP" | awk '{print $1}'), $(find "$APP" -type f | wc -l) files)"
fi  # APPNAME

# A command-line tool goes to /usr/local/bin, which NewTerm's Procursus PATH
# already searches.  The binary was ad-hoc signed on the build runner; copying
# the bytes preserves the signature.
if [ -n "$CLI_SRC" ]; then
	mkdir -p "$MNT/usr/local/bin"
	BIN=$MNT/usr/local/bin/$CLI_NAME
	cp "$CLI_SRC" "$BIN"
	chown 0:0 "$BIN"
	chmod 755 "$BIN"
	echo "S8BENCH: installed $BIN ($(stat -c '%s bytes' "$BIN" 2>/dev/null || echo installed))"
fi

# The Setup assistant already ran on iOS, but the image was built offline, so
# its domain has no "finished" flag.  Setup.app reads SetupDone (and the later
# iOS 16 key SetupFinishedAllSteps) at launch; without them every boot stops at
# hello / Apps & Data.  Rewrite the plist in place so the boot goes straight to
# SpringBoard.  plistlib keeps an existing binary plist binary.
if [ "$SETUP_DONE" = 1 ]; then
	P=$MNT/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist
	mkdir -p "$(dirname "$P")"
	python3 - "$P" <<'PY'
import os, plistlib, sys
p = sys.argv[1]
fmt, d = plistlib.FMT_BINARY, {}
if os.path.exists(p):
    with open(p, 'rb') as f:
        head = f.read(8)
    try:
        with open(p, 'rb') as f:
            d = plistlib.load(f)
        if not head.startswith(b'bplist'):
            fmt = plistlib.FMT_XML
    except Exception as e:
        print('S8BENCH: purplebuddy unreadable (%s), replacing' % e)
        d = {}
d['SetupDone'] = True
d['SetupFinishedAllSteps'] = True
# Truncate the existing data fork instead of os.replace(): the inode and its
# HFS+ metadata stay, and preferences carry no protection xattr we must keep.
with open(p, 'wb') as f:
    plistlib.dump(d, f, fmt=fmt)
os.chmod(p, 0o644)
os.chown(p, 501, 501)
print('S8BENCH: purplebuddy SetupDone/SetupFinishedAllSteps set (%s)' %
      ('binary' if fmt == plistlib.FMT_BINARY else 'xml'))
PY
	chown 501:501 "$P"
	chmod 644 "$P"
fi

# A raw .ipa kept on the device: S8Bench's Import tab lists Documents/IPA, and
# a copy on the phone is the source for reinstalling a GPU test target without
# a cable. mobile is uid/gid 501 on iOS.
if [ -n "$IPA_COPY" ]; then
	[ -f "$IPA_COPY" ] || { echo "S8BENCH: no staged ipa at $IPA_COPY"; exit 2; }
	D=$MNT/private/var/mobile/Documents/$IPA_DIR
	mkdir -p "$D"
	B=$(basename "$IPA_COPY")
	cp "$IPA_COPY" "$D/$B"
	chown 501:501 "$D" "$D/$B"
	chmod 755 "$D"
	chmod 644 "$D/$B"
	echo "S8BENCH: copied $B to ${D#"$MNT"} ($(stat -c '%s bytes' "$D/$B" 2>/dev/null || echo ok))"
fi

# The last respring died in write_pte_fast and may have left the text-size
# prefs half-written: cfprefsd then keeps a size SpringBoard cannot draw.
# Deleting the domains makes the first boot come up at defaults.
if [ "$RESET_PREFS" = 1 ]; then
	P=$MNT/private/var/mobile/Library/Preferences
	for n in com.apple.Accessibility com.apple.UIKit; do
		if [ -e "$P/$n.plist" ]; then
			rm -f "$P/$n.plist"
			echo "S8BENCH: reset $n.plist"
		fi
	done
	for n in com.apple.Accessibility com.apple.UIKit; do
		f=$MNT/private/var/root/Library/Preferences/$n.plist
		[ -e "$f" ] && { rm -f "$f"; echo "S8BENCH: reset root $n.plist"; }
	done
fi

# LaunchServices keeps its database in a csstore; renaming it makes lsd
# register everything again on the next boot, so the new app appears.
if [ -n "$APPNAME" ]; then
find "$MNT/private/var/mobile/Containers/Data/InternalDaemon" \
	-maxdepth 5 -name 'com.apple.LaunchServices-*.csstore' 2>/dev/null | while read -r f; do
	mv "$f" "$f.stale"
	echo "S8BENCH: stale ${f#"$MNT"}"
done
find "$MNT/private/var/mobile/Library/Caches" \
	-maxdepth 2 -name 'com.apple.LaunchServices-*.csstore' 2>/dev/null | while read -r f; do
	mv "$f" "$f.stale"
	echo "S8BENCH: stale ${f#"$MNT"}"
done
fi  # APPNAME

echo "S8BENCH: free after: $(df -h "$MNT" | tail -1 | awk '{print $4}')"
cleanup
trap - EXIT

# Settle again so the flashed image is clean even if the unmount was lazy.
round=0
while :; do
	round=$((round + 1))
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	fsck.hfsplus -f -y "$DISK" > /tmp/fsck2.log 2>&1 || true
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	if fsck.hfsplus -f -n "$DISK" > /tmp/fsck2-n.log 2>&1; then
		echo "S8BENCH: post-edit fsck clean after $round round(s)"
		break
	fi
	if [ "$round" -ge 4 ]; then
		echo "S8BENCH: post-edit fsck will not settle"
		exit 1
	fi
done

echo "S8BENCH: ok"
