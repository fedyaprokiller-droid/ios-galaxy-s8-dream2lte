#!/bin/bash
# Guest side of install-apps.ps1: add a shell + coreutils, NewTerm, Filza and
# the S8Games app to an iOS 16 HFS+ root image, offline, inside the helper VM.
#
# The image is a bare whole-disk HFS+ volume (volume header at 1024), as
# flashed to USERDATA. TWRP has no HFS+ driver, so everything is written here
# and only the changed chunks are flashed back afterwards.
#
# job layout (unpacked into /work):
#   procursus.tar                 pruned Procursus rootful bootstrap
#   apps/NewTerm.app              rootless build, moved to /Applications
#   apps/Filza.app                rootful build
#   apps/S8Games.app              our UIKit games
#   filza/libexec/                /usr/libexec/filza payload
#   filza/daemons/*.plist         /Library/LaunchDaemons payload
#   neofetch/{neofetch,gawk,libmpfr.6.dylib}
set -eu

DISK=${DISK:-/work/disk}
MNT=${MNT:-/ios}
BS=/work/procursus.tar

say() { echo "APPS: $*"; }
fail() { echo "APPS: $*"; exit 1; }

[ -b "$DISK" ] || fail "$DISK is not a block device"
[ -f "$BS" ] || fail "no bootstrap at $BS"
[ -d /work/apps ] || fail "no apps directory"

# The stock files at these paths are code-signed by Apple and checked at boot;
# an overlay member here panics the boot task. pack-overlay.py already drops
# them, this guard catches a hand-made tar.
if tar -tf "$BS" | sed 's#^\./##' | grep -qxE 'usr/(libexec/dirs_cleaner|bin/ltop)'; then
	fail "$BS would overwrite a stock system binary (dirs_cleaner/ltop)"
fi

# Settle the volume while it is unmounted. iOS may have left a journal (Linux
# ignores it), and a failed earlier pass may have left orphaned blocks.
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

mkdir -p "$MNT"
mount -t hfsplus -o force,rw "$DISK" "$MNT"
cleanup() {
	cd /
	umount "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

[ -d "$MNT/System/Library/CoreServices" ] || fail "not an iOS root on $DISK"
[ -d "$MNT/Applications" ] || fail "the root has no /Applications"

say "free before: $(df -h "$MNT" | tail -1 | awk '{print $4}')"

# 1. Procursus toolset: /bin symlinks, /usr/bin, /usr/lib (DLLs, terminfo),
#    /usr/libexec, locales, /etc profile+pam. The tar has no passwd/group, so
#    it cannot clobber the iOS account database.
say "extracting the shell and coreutils"
tar -xf "$BS" -C "$MNT" || fail "tar failed"

# 2. Apps in /Applications.
install_app() {
	app=$1
	src=/work/apps/$app.app
	[ -d "$src" ] || fail "missing $src"
	rm -rf "$MNT/Applications/$app.app"
	cp -a "$src" "$MNT/Applications/"
	chown -R 0:0 "$MNT/Applications/$app.app"
	chown 0:80 "$MNT/Applications/$app.app"
	chmod 775 "$MNT/Applications/$app.app"
	find "$MNT/Applications/$app.app" -type d -exec chmod 755 {} +
	# Windows staging loses the exec bit; make every file executable so the
	# app, its extensions and helpers (NewTermLoginHelper) all launch.
	find "$MNT/Applications/$app.app" -type f -exec chmod 755 {} +
	[ -f "$MNT/Applications/$app.app/Info.plist" ] || fail "$app has no Info.plist"
	say "installed $app.app ($(du -sh "$MNT/Applications/$app.app" | awk '{print $1}'))"
}

install_app NewTerm
install_app Filza
install_app S8Games

# 3. Filza's privileged helper and its launchd job.
if [ -d /work/filza/libexec ]; then
	mkdir -p "$MNT/usr/libexec/filza"
	cp -a /work/filza/libexec/. "$MNT/usr/libexec/filza/"
	chown -R 0:0 "$MNT/usr/libexec/filza"
	chmod 755 "$MNT/usr/libexec/filza"/*
	say "installed /usr/libexec/filza"
fi
if [ -d /work/filza/daemons ]; then
	mkdir -p "$MNT/Library/LaunchDaemons"
	cp -a /work/filza/daemons/. "$MNT/Library/LaunchDaemons/"
	chown 0:0 "$MNT/Library/LaunchDaemons"/*
	chmod 644 "$MNT/Library/LaunchDaemons"/*
	say "installed the Filza launchd job"
fi

# 4. neofetch: bash script, gawk (neofetch needs awk) and libmpfr.
if [ -d /work/neofetch ]; then
	mkdir -p "$MNT/usr/local/bin"
	cp /work/neofetch/neofetch "$MNT/usr/local/bin/neofetch"
	chmod 755 "$MNT/usr/local/bin/neofetch"
	chown 0:0 "$MNT/usr/local/bin/neofetch"
	cp /work/neofetch/gawk "$MNT/usr/bin/gawk"
	chmod 755 "$MNT/usr/bin/gawk"
	chown 0:0 "$MNT/usr/bin/gawk"
	cp /work/neofetch/libmpfr.6.dylib "$MNT/usr/lib/libmpfr.6.dylib"
	chmod 755 "$MNT/usr/lib/libmpfr.6.dylib"
	chown 0:0 "$MNT/usr/lib/libmpfr.6.dylib"
	ln -sfn gawk "$MNT/usr/bin/awk"
	say "installed neofetch and gawk"
fi

# 5. Rootless NewTerm looks under /var/jb. Point that tree at the real one so
#    /var/jb/bin/zsh and /var/jb/usr/bin/login resolve. The /var/Liy/xina
#    marker is NewTerm's own XinaA15 workaround: it then runs the shell
#    directly instead of going through login(1) and the passwd database.
mkdir -p "$MNT/private/var/jb"
for d in usr bin sbin Applications Library; do
	ln -sfn "/$d" "$MNT/private/var/jb/$d"
done
ln -sfn /private/etc "$MNT/private/var/jb/etc"
mkdir -p "$MNT/private/var/Liy"
: > "$MNT/private/var/Liy/xina"
chmod 644 "$MNT/private/var/Liy/xina"
say "linked /var/jb to the real root"

# 6. Make sure interactive shells get the standard Procursus PATH; the zprofile
#    already does, this also covers bash and sh.
cat > "$MNT/private/etc/profile.d/99-s8.sh" <<'EOF'
export PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export TERM=${TERM:-xterm-256color}
alias ll='ls -la'
EOF
chmod 644 "$MNT/private/etc/profile.d/99-s8.sh"
chown 0:0 "$MNT/private/etc/profile.d/99-s8.sh"

# 7. New apps must show up: renaming the LaunchServices store makes lsd
#    register every bundle again on the next boot.
find "$MNT/private/var/mobile/Containers/Data/InternalDaemon" \
	-maxdepth 5 -name 'com.apple.LaunchServices-*.csstore' 2>/dev/null | while read -r f; do
	mv "$f" "$f.stale"
	say "stale ${f#"$MNT"}"
done
find "$MNT/private/var/mobile/Library/Caches" \
	-maxdepth 2 -name 'com.apple.LaunchServices-*.csstore' 2>/dev/null | while read -r f; do
	mv "$f" "$f.stale"
	say "stale ${f#"$MNT"}"
done

say "free after: $(df -h "$MNT" | tail -1 | awk '{print $4}')"
cleanup
trap - EXIT

round=0
while :; do
	round=$((round + 1))
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	fsck.hfsplus -f -y "$DISK" > /tmp/fsck2.log 2>&1 || true
	sync
	blockdev --flushbufs "$DISK" 2>/dev/null || true
	if fsck.hfsplus -f -n "$DISK" > /tmp/fsck2-n.log 2>&1; then
		say "post-edit fsck clean after $round round(s)"
		break
	fi
	[ "$round" -ge 4 ] && fail "post-edit fsck will not settle"
done

say "ok"
