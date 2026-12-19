# Installing iOS on the Galaxy S8+ (SM-G955F, `dream2lte`)

> ⚠️ **Risks.** This is an experimental build. Installing it **erases USERDATA** (all Android data). It needs an unlocked bootloader (Knox trips). Only two partitions are written: **BOOT (`by-name/BOOT`, `/dev/block/sda7`)** and **USERDATA (`by-name/USERDATA`, `/dev/block/sda28` on the S8+)**. EFS, recovery and the bootloaders are not touched, but **make a full backup** before you start.
>
> **Galaxy S8+ SM-G955F only** (Exynos 8895, `dream2lte`). This guide is not for the Galaxy S8 (SM-G950F, `dreamlte`) or Snapdragon S8/S8+ models. Some script and directory names keep `dreamlte` from the base Galaxy S8 port; the default board is `dream2lte`. Check the model number in Android/TWRP before flashing.

## 0. Requirements

- Galaxy S8+ SM-G955F, OEM unlock, **TWRP** installed.
- PC: Linux, or Windows 10/11 with **WSL Ubuntu**. Shell commands below are for Linux/WSL; the `.ps1` scripts are for PowerShell on Windows.
- `adb` (platform-tools), `python3`, `gh` (GitHub CLI).
- On Linux/WSL: `gcc-aarch64-linux-gnu`, `hfsprogs` (`mkfs.hfsplus`, `fsck.hfsplus`), `rsync`, [`apfs-fuse`](https://github.com/sgan81/apfs-fuse) (build from source), the `hfsplus` kernel module (on WSL, build it for the WSL kernel and load it with `insmod`), [`ipsw`](https://github.com/blacktop/ipsw).
- About 40 GB of free space.

## 1. Backup

Boot into TWRP, select Boot, EFS, System and Data under "Backup" and save it to the SD card or the PC. Also keep a raw copy of BOOT:

```bash
adb shell "readlink -f /dev/block/by-name/BOOT"   # expect /dev/block/sda7
adb shell "dd if=/dev/block/by-name/BOOT of=/sdcard/BOOT.img"
adb pull /sdcard/BOOT.img backup/BOOT.img
```

`backup/BOOT.img` (the stock BOOT) is needed later: it supplies the image header and the DTBH.

## 2. XNU kernel

The kernel is built on GitHub Actions macOS runners (free for public repositories).

1. Fork this repository.
2. Actions → **xnu** → *Run workflow* (`machine_config` = `A5XELTE`, the default). A build also starts on every change to `xnu/patches/**`.
3. Download the artifact:

```bash
gh run list -R YOU/REPO --workflow xnu --limit 1
gh run download RUN_ID -R YOU/REPO -n xnu-kernel -D xnu/out
```

This gives `xnu/out/kernel.development.a5xelte`. The machine config is named A5XELTE; the Exynos 8895 board support comes from patch `0124-dreamlte-s8.patch`, which defines `DREAM2LTE` for the S8+.

## 3. iOS root

1. Download the **iPhone X (iPhone10,3 / iPhone10,6) iOS 16.7.16 (20H392)** IPSW from Apple's servers yourself (ipsw.me lists the links). It is not distributed here.
2. Unpack the IPSW (it is a zip). The names of the OS, SystemOS and AppOS images are in `BuildManifest.plist`.
3. The iPhone X device tree, which MobileGestalt needs:

```bash
ipsw img4 im4p extract Firmware/all_flash/DeviceTree.d22ap.im4p -o research/ipsw-x/d22ap.adt
```

4. Build the image (16 GB, HFS+) as root:

```bash
sudo tools/mkiosroot.sh OS.dmg SystemOS.dmg AppOS.dmg ios16-root.img 16G
sudo tools/dreamlte/finish-iosroot.sh ios16-root.img
```

`finish-iosroot.sh` creates the log directories, applies `tools/sweet-root-tweaks.py` (skips Setup, seeds the activation state, disables watchdogs, and so on) and checks the filesystem.

## 4. Write the root to USERDATA

With the phone in TWRP. The image is written in 32 MiB chunks, each verified by SHA-256. After a USB drop, just run the command again.

```bash
python3 tools/dreamlte/chunk-manifest.py ios16-root.img ios16-root.json
```

In PowerShell:

```powershell
tools\dreamlte\flash-chunks.ps1 -Image \\wsl.localhost\Ubuntu\root\ios16-root.img -Manifest ios16-root.json -Partition USERDATA
```

The script resolves `USERDATA` through `/dev/block/by-name/USERDATA` (on the S8+ this is `/dev/block/sda28`), never a hard-coded partition number. The kernel uses the last 4 MiB of USERDATA as its log ring; a 16 GB image does not reach it.

## 5. BOOT image

```bash
bash tools/dreamlte/make-boot.sh --device dream2lte xnu/out/kernel.development.a5xelte backup/BOOT.img s8plus-ios-boot.img \
  debug=0xc serial=3 cpus=8 keepsyms=1 -enable_kprintf_spam -noprogress rd=ufsroot0 ufsroot=USERDATA \
  unentitled_ios_sim_launch=1 ignition_level=1 wdt_test=no_user_checkin ufsrw=1 rootrw=1 \
  launchd_unsecure_cache=1 wdt=-1 a5touchprobe=0 a5fb_keep_on=1 a5fb_noconsole=1 \
  vm_compression_limit=1048576 sweetfb_hz=60 dreamgpu=1 sweetfb_native=1
```

The script builds the S8+ ADT (`tools/mkadt_dreamlte.py`, 1792 MiB by default for `dream2lte`, canvas 1440×2960 when `sweetfb_native=1` is present) and the payload (`tools/mkpayload.py`), compiles the `shim/dreamlte` loader with `BOARD=dream2lte` and packs BOOT with the stock header from `backup/BOOT.img`.

Flash it (phone in TWRP):

```bash
adb shell "readlink -f /dev/block/by-name/BOOT"   # expect /dev/block/sda7
adb push s8plus-ios-boot.img /sdcard/s8plus-ios-boot.img
adb shell "dd if=/sdcard/s8plus-ios-boot.img of=/dev/block/by-name/BOOT bs=4096 conv=fsync; sync"
adb shell "rm -f /sdcard/s8plus-ios-boot.img"
adb reboot
```

On Windows, `tools\dreamlte\flash-boot.ps1 -Image out\BOOT-dream2lte-....img` writes `by-name/BOOT` and verifies the SHA-256 readback.

## 6. Booting

- The loader's text comes first, then the Apple logo. Reaching the lock screen and SpringBoard takes **on the order of 15 minutes** (CPU rendering).
- `cpus=8` with the 1792 MiB ADT is the target configuration; `cpus=4` or `cpus=1` can help isolate a stall.

### Back to TWRP

Hold **Power + Volume Down** (reboot); as soon as the screen goes dark, hold **Power + Bixby + Volume Up**.

### Logs

In TWRP:

```powershell
tools\dreamlte\pull-sweetlog.ps1 boot1
```

This saves `logs/sweetlog-boot1.txt` (the kernel console from disk) and `logs/pmsg-boot1.txt` (the loader and the early kernel). Attach both to issues.

## Back to Android

Restore BOOT and Data from the TWRP backup (or `dd` the saved `BOOT.img` back to `/dev/block/by-name/BOOT`), then run "Format Data" in TWRP.

## Boot arguments

| Argument | Purpose |
| --- | --- |
| `cpus=N` | How many cores to start (1–8; 8 on the 1792 MiB image) |
| `rd=ufsroot0 ufsroot=USERDATA` | Root is the HFS+ volume in USERDATA |
| `ufsrw=1 rootrw=1` | Root mounted read/write |
| `sweetfb_native=1` | Present the full 1440×2960 panel and touch mapping to iOS |
| `sweetfb_hz=60` | 60 Hz presentation (30 Hz fallback) |
| `vm_compression_limit=1048576` | VM compressor cap used by the 1792 MiB image |
| `dreamgpu=1` | Enable the ExynosMaliGPU / `dreamgpu` probe (Mali-G71 MP20) |
| `a5fb_noconsole=1` | Do not draw the kernel console over iOS |
| `a5touchprobe=0` | Disable the Galaxy A5 touch probe (it aborts on the Exynos 8895 boards) |
| `wdt=-1 wdt_test=no_user_checkin` | No watchdogs (the system is slow) |
| `ignition_level=1 launchd_unsecure_cache=1` | Load the shared cache from the cryptex without signature checks |
