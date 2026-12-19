# Galaxy S8+ (SM-G955F, dream2lte) port вЂ” progress

Derivative of the Galaxy S8 port (`Floppikrob/ios-galaxy-s8`, branch `s8-dreamlte`).
Both phones are Exynos 8895 (4x Cortex-A53 + 4x Mongoose M2), UFS 2.1, GIC-400,
26 MHz timer, 1440x2960 panel, Samsung S-Boot handoff. They differ in the touch
controller (S8: S6SY761; S8+: ST FingerTipS), the panel variant and the battery
(3500 vs 3000 mAh).

Observations on the phone are kept apart from plans.

## Boot result: XNU runs on the S8+ (2026-12-05)

Flashed `out/BOOT-dream2lte.img` (loader 58864 B + 16.5 MB payload, One UI 8
DTBH reused) into `by-name/BOOT` in TWRP and rebooted. The screen shows:

```
Darwin Kernel Version 22.6.0 ... RELEASE_ARM64_T8010
Kernel is configured to run in single CPU mode. SMP is disabled.
...
iBoot version: dream2lte-entry
pmap_policy_init for vanguard
policy loaded: Guarded mode policy (vanguard)
Trust caches unavailable (img4/RMFI not installed)
Waiting on <dict ... IOProviderClass ... IOMedia ... Content Mask ... Apple_HFS>
```

So the loader, the S8 kernel artifact, the ADT and the framebuffer console all
work on dream2lte. It stops where expected: no iOS root filesystem, so XNU
waits for an Apple_HFS IOMedia. Touch reports `TS TOUCH: no S6SY761` (the S8+
has ST FTS) but that does not affect the console.

Recovery: stock BOOT saved at `s8plus-facts/twrp/BOOT-stock-dream2lte.img`
and `/sdcard/BOOT-stock-dream2lte.img`; EFS at `EFS-dream2lte.img`
(20 MiB, sha256 `0b535571...cecda38c`). Flash the stock BOOT back to return to
the previous (One UI 8) Android.

## Hardware facts measured on the phone (2026-11-08)

G955F, Pixel Experience 13 (Android 13), bootloader `G955FXXUCDZE7`,
`androidboot.verifiedbootstate=orange` (bootloader unlocked, Knox tripped).
Read from `/proc/device-tree`, `/proc/partitions`, `/dev/block/by-name`,
`/sys/class/*` over adb; no root.

| Fact | Measured on the G955F | vs dreamlte |
| --- | --- | --- |
| Framebuffer | `s3cfb.bootloaderfb=0xcc000000` in `/chosen/bootargs` | **identical** |
| Panel | 1440x2960, `lcdtype=0x911013`, DECON_F `0x12860000`, `samsung,exynos8895-decon`, `trig_mode=0`, `psr_mode=2` | same DECON; panel variant differs |
| RAM | `androidboot.dram_info=01,12,00,4G` в†’ 4 GiB | same |
| BOOT | `sda7`, 40960 KiB | **identical** |
| USERDATA | **`sda28`**, 53032428 KiB (~50.6 GiB) | **differs**: the S8 doc's `sda24` is OMR here |
| Other | EFS `sda3`, RECOVERY `sda8`, SYSTEM `sda17`, VENDOR `sda19`, PRODUCT `sda18`, CACHE `sda22`, HIDDEN `sda23` | numbers match Samsung's universal8895 layout |
| UFS | `ufs@0x11120000`: reg `0x11120000/0x200`, `0x11121100/0x200`, ... | **identical** to the ADT node |
| Touch | `stm,fts_touch` (ST FingerTipS) on `hsi2c@108E0000` at **`0x49`**, fw `stm/fts_cd568_dream2.fw`, project `Dream2G955`, max 1439x2959, IRQ gpio `0x63` | **differs**: S8 is Samsung S6SY761 at `0x48` |
| Keys | power GPA2-4 (code 116), vol down GPA0-4 (114), vol up GPA0-3 (115), Bixby GPA0-6 (703) | **identical pins** |
| Battery | MAX77865 gauge, `CHARGE_FULL=3500000` ВµAh = 3500 mAh | same gauge, different capacity |
| PMIC | S2MPS17 rails (`vdd_ddi_1p6/1p8/3p0`, `tsp_io`, `tsp_avdd`, `vdd_ldo*`, `lldo`, `mldo`) + S2MPB02 | same family |
| Ramoops | not in the running DT (Samsung logs through `sec_debug`); TWRP's own reserved-memory | **VERIFY in TWRP** |

The device serial is deliberately not used anywhere; keep it out of commits and
issues.

### Consequences

- The S8 loader needs **no change** to its framebuffer, UFS, CPU, GIC, timer or
  key code: the addresses are the same.
- The **touch driver must be rewritten** for ST FingerTipS: different I2C
  address (`0x49`), different protocol, and it needs `fts_cd568_dream2.fw`.
  This does not block the first boot: the lock screen needs no touch.
- `docs/s8-install.md`'s `sda24` would write to **OMR** on this phone, not
  USERDATA. Any flash command must use `by-name/USERDATA` (`sda28`).

Kernel node names (`dreamlte-ufs`, `dreamlte-display`, `dreamlte`) stay: the
A5XELTE machine config looks them up by those names. The `dream2lte` names are
added to the same compatible lists, not substituted.

## Changes made (not yet built on CI, not yet run)

- `shim/dreamlte/board.h` вЂ” board facts for both phones, `DREAM2LTE` selects
  the S8+ identity; `loader.c` takes them from there. `BOARD_TOUCH_PROBE` is 0
  for the S8+ (the S6SY761 probe would address the wrong chip).
- `shim/dreamlte/build.sh` вЂ” `BOARD=dream2lte` adds `-DDREAM2LTE`; `CROSS=`
  allows a non-Linux cross prefix (e.g. `aarch64-none-elf-` on Windows).
- `tools/mkadt_dreamlte.py` вЂ” `--device dreamlte|dream2lte`; verified locally:
  the dream2lte ADT is 9620 bytes vs 9576, the 44 extra bytes are the two
  `samsung,dream2lte*` strings. Node layout otherwise identical.
- `tools/dreamlte/make-boot.sh` вЂ” `--device` flag, per-device ADT/payload names.
- `tools/dreamlte/apply-dreamlte.py` вЂ” `--device` flag; defines `DREAM2LTE`
  and the 3500 mAh battery in `A5XELTE.h` / `SweetBattery.cpp`.

## Known blockers

1. **Touch is a different chip.** ST FingerTipS (`stm,fts_touch`, 0x49) instead
   of the S8's S6SY761 (0x48). A driver has to be written before touch works.
   Not a blocker for the first console or the lock screen.
2. **Donor ADT missing.** `mkadt_dreamlte.py` warns
   `research/ipsw-x/d22ap.adt missing, no /product node`: the iPhone X ADT
   template comes out of the IPSW. Enough for a loader/console bring-up, not
   for SpringBoard.
3. **Stock BOOT.img** вЂ” `dreamlte_mkboot.py` reuses the stock header and the
   DTBH section; it must be pulled from this phone (`sda7`) in TWRP, since
   Android without root cannot read the block device.
4. **Ramoops addresses** вЂ” the loader writes its log to `0x92080000` /
   `0x92180000`; whether TWRP for dream2lte reserves the same zones is only
   visible from inside TWRP (`/proc/device-tree/reserved-memory`,
   `/sys/fs/pstore`).
5. **Toolchain** вЂ” solved locally: ARM GNU Toolchain 14.3.rel1 (mingw,
   `aarch64-none-elf`) extracted to `E:\hakios\toolchain\`; build with
   `CROSS=aarch64-none-elf-`. `.github/workflows/shim.yml` exists as a CI
   fallback but is not needed.

## Build artifacts produced locally (2026-12-05)

- `shim/dreamlte/out/Image` вЂ” **58864 bytes**, banner
  `S8LOADER BEGIN  (ios-s8 dream2lte XNU loader)`, no stray `dreamlte`.
- `out/dream2lte.adt` вЂ” **9620 bytes**, `--device dream2lte`.
- `out/payload.bin` вЂ” **16497328 bytes** from `kernel.development.a5xelte`
  (SHA256 `c41a52f6вЂ¦fb951e`), `fixups: 0` (no rebase), entry
  `0xfffffff007424488`, phys base `0xfffffff006000000`, `kernel_end`
  `0xfffffff0088ac000`. cmdline: `debug=0xc serial=3 cpus=1 keepsyms=1
  -enable_kprintf_spam -noprogress wdt=-1 wdt_test=no_user_checkin
  a5touchprobe=0`.

Everything except the final BOOT pack is built. The pack needs the phone's
stock BOOT.img (header + DTBH) from `sda7`.

## Next concrete action

Boot TWRP once and run `collect-boot-twrp.ps1` (pulls stock BOOT, dumps
reserved-memory and pstore). Then pack and flash:

```
cd shim/dreamlte
BOARD=dream2lte CROSS=aarch64-none-elf- bash build.sh \
    ../../s8plus-facts/twrp/BOOT-stock-dream2lte.img \
    ../../out/payload.bin ../../out/BOOT-dream2lte.img
```

then `dd` it to `/dev/block/by-name/BOOT` in TWRP and reboot. No kernel
rebuild is needed for the first console.

## iOS attempt: rootfs + iOS BOOT (2026-12-05, in progress)

Goal: real iOS 16.7.16 userland on the S8+, not only the XNU console.

- IPSW `iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw` downloaded from
  Apple, 6,171,035,648 bytes, SHA-256 `ece1194f...65568fb` (matches the
  release). The local Apple CDN edge (95.161.252.16) was throttled to
  ~58 KB/s; forcing the US edge `17.253.39.133` gave ~21 MB/s.
- `research/ipsw-x/d22ap.adt` (186,084 bytes) extracted from the IPSW with
  `E:\ASoftware\tools\ipsw-devicetree.py` (Apple artifact, git-ignored).
- `out/dream2lte.adt` rebuilt with `--canvas 1440x2960 --device dream2lte`:
  **12,304 bytes**, now with the real D22AP `/product` node (was 9,620 and
  warned "missing /product").
- `out/payload-ios.bin` 16,500,000 bytes; `out/BOOT-dream2lte-ios.img`
  16,791,568 bytes, SHA-256 `7e462e64...b19aad`. cmdline:
  `rd=ufsroot0 ufsroot=USERDATA ufsrw=1 rootrw=1 sweetfb_native=1
  a5fb_noconsole=1 ignition_level=1 launchd_unsecure_cache=1 cpus=1
  wdt=-1 wdt_test=no_user_checkin a5touchprobe=0`.
- Rootfs: `E:\hakios\ios16-root.img`, built by the ASoftware helper VM
  (`installer/helper/out` Image.gz+initrd.gz) under QEMU TCG, no WSL and no
  reboot. The helper runs `mkiosroot.sh` + `sweet-root-tweaks.py` on the
  IPSW's OS/SystemOS/AppOS, so the image already has the Setup bypass,
  activation data ark, launchd job fixes, logd stores and keybag. Built
  **raw** (patched `E:\hakios\Build-iOSDisk-raw.ps1`) to avoid a qcow2->raw
  second copy on the full E: drive.
- Flashed 2026-12-05: `ios16-root.img` -> `by-name/USERDATA` (`sda28`) with
  `chunk-manifest.py` + `flash-chunks.ps1`: all 512 chunks (374 with data,
  11.7 GiB) written and SHA-256 verified; the volume header at offset 1024
  reads `48 58 00 05` (HFSX v5). `BOOT-dream2lte-ios.img` -> `by-name/BOOT`
  (`sda7`): readback SHA-256 `7e462e64...b19aad` matches, first bytes
  `ANDROID!`. Rebooted at 23:09 to boot iOS.
- Recovery: `s8plus-facts/twrp/BOOT-stock-dream2lte.img` (SHA-256
  `80003ceb...1bd1250`) via `dd` to `by-name/BOOT`, then TWRP Format Data
  to recreate Android userdata. SYSTEM, EFS and recovery were not touched.

### Boot 2: corrected cmdline (2026-12-05 23:33)

The first boot used a short cmdline (no `a5fb_keep_on`, no
`unentitled_ios_sim_launch`): the panel went black after 2-3 s of console
text. The disk log ring was all zero (kernel never reached the UFS log
thread), and the pmsg zone had been overwritten by TWRP, so boot 1 is
undiagnosable beyond that.

`out/BOOT-dream2lte-ios2.img` (SHA-256 `49765c7e...f1bb75`) was flashed to
`by-name/BOOT` (`sda7`) with a byte-for-byte readback check, then rebooted.
Cmdline now matches `docs/s8-install.md`:

```
debug=0xc serial=3 cpus=1 keepsyms=1 -enable_kprintf_spam -noprogress
rd=ufsroot0 ufsroot=USERDATA unentitled_ios_sim_launch=1 ignition_level=1
wdt_test=no_user_checkin ufsrw=1 rootrw=1 launchd_unsecure_cache=1 wdt=-1
a5touchprobe=0 a5fb_keep_on=1 a5fb_noconsole=1 sweetfb_native=1
```

Observed: XNU console text (screen does not turn off) and then the Apple
logo. Waiting for SpringBoard/lock screen (~15 min on one CPU).

### MILESTONE: iOS 16 lock screen and home screen on the S8+ (2026-12-06)

The `ios2` boot reached the iOS 16.7.16 lock screen (red wallpaper, clock,
flashlight, home bar) and then the SpringBoard home screen (Photos, App Store,
Settings, Phone, Safari, Messages, dock, Search). So on dream2lte the whole
chain works: loader -> XNU -> HFSX rootfs on USERDATA -> launchd -> backboardd
-> SpringBoard -> panel. The `a5fb_keep_on=1` boot arg is what keeps the panel
alive; without it the screen went black after the first console lines.

Touch input is alive through the ST FingerTipS driver but very slow: unlocking
took about 4 minutes. This matches the SWEET finding that input latency is
CPU-bound at `cpus=1` ("input latency ~1 min with 1 CPU -> SMP via PSCI" in
`NOTES.md`). The doc's cmdline uses `cpus=4`; SMP has not yet been tried on
dream2lte, so that is the next experiment.

Cosmetic noise on screen: console lines such as `identityservicesd(53):
mprov_create: 1` and `_nexus_register` are still drawn at the bottom (the
loader/early console text), and the two home-screen widgets show
"Waiting...". Neither blocks the UI.

### Boot 3: cpus=4 (SMP) works (2026-12-06 00:16)

`out/BOOT-dream2lte-ios3-smp.img` (SHA-256 `79145fd8...6b8e30`) is the same
image as `ios2` with the payload cmdline byte changed from `cpus=1` to
`cpus=4` and the boot-header SHA1 digest recomputed (the payload sits in the
"ramdisk" region, offset 61440; the cpus digit is at 61536). Flashed to
`by-name/BOOT` and verified byte-for-byte.

Observed: the console scrolls about 3-4x faster, the Apple logo appears after
~1.5 min (was ~15 min), and the lock screen comes up in about 2-3 min total.
So PSCI SMP starts the four A53 cores on dream2lte with `cpus=4` (the doc's
value); `cpus=1` is no longer needed for stability.

Touch still feels very slow in the UI, so the remaining latency is not simply
"one CPU". Candidates: the S8 S6SY761 driver at 0x48 vs the S8+ ST FTS at
0x49 (which driver is actually feeding events), the 10 Hz default present
rate (`sweetfb_hz`), and GPU-less software rendering of a 1125x2436 UI on
A53 cores. The console text and the on-disk log ring are the next evidence.

### FTS touch works; vertical offset root cause (2026-12-06)

Kernel run 47623291947 (`macos-15`, SHA-256 `e684f21a...c2c7`) boots with the
ST FingerTipS driver at `0x49`. Unlocking, the notification shade, taps and
swipes all work, so the loader's bus/clock/pin setup and the FTS event parser
are correct.

Symptom: taps in the very top area (navigation bar, back/About/Settings) land
correctly, but the error grows toward the bottom of the panel.

Cause: this build defines `ARM64_BOARD_CONFIG_A5XELTE` (`makedefs/MakeInc.def`
line 65), so `SweetHIDTouch::start` selects the A5XELTE touch grid **1080x1920**
(`0118-a5xelte-home-hid-display-probe.patch`). The FTS path added by `0124`
mapped the 1440x2960 panel to **1080x2400** instead. Normalized Y was therefore
`y * (2400/2960) / 1920 = 1.25 * y`: zero error at the top, +25 % at the
bottom, and raw y >= 2367 clamped to the last row. X already matched (1080
grid), which is why only vertical was affected.

Fix: keep the driver and SweetHID on one grid. `s8fts_report()` now emits
`y * 1920 / 2960` in the native path; the centered fallback adds the 2436
window offset back before scaling, so it stays correct if that mode returns.
No SweetHID or framebuffer change.

Next: rebuild through `xnu.yml`, repack BOOT, flash, and re-check row taps in
Settings > About.

`out/BOOT-dream2lte-fts3.img` (SHA-256 `a49b5fba...9c11`, same loader and
cmdline as `fts2`) was written to `by-name/BOOT` (`sda7`) from TWRP and the
16 789 520-byte readback prefix matched exactly. Awaiting the row-tap check.

### MILESTONE: touch alignment fixed (2026-12-06)

`fts3` boots and touch is exact over the whole 1440x2960 panel: no vertical
offset at the top or the bottom, home swipe and notification shade behave.
The fix is the 1080x1920 grid mapping described above; X was already correct.

### 2 GiB respring panic; 1984 MiB 4-core image (2026-12-07)

`out/BOOT-dream2lte-fts3-c4b-2g.img` (SHA-256 `57766c7e...90db`, 2 GiB
`dram-size=0x80000000`, `vm_compression_limit=1048576`, `sweetfb_hz=30`) boots
Safari, the App Store and the App Library, but a respring after changing the
text size dies in `write_pte_fast`:

```
ptep=0xffffff80a8532a08   (ptep & 0x1f == 0x08)
osfmk/arm/pmap/pmap.c:621-623
```

`write_pte_fast()` writes four PTEs at once and needs a 32-byte aligned
destination. The failing address only appears with the 2 GiB window; the exact
allocator path is not proven.

First attempt: `dram-base=0x880000000`, `dram-size=0x7C000000` (1984 MiB,
32 MiB aligned). The 4-core image
`out/BOOT-dream2lte-fts3-c4b-1984m.img` (16 789 520 B, SHA-256
`e491f897...a91e`) was built and flashed, but it panicked on reboot in the
same `write_pte_fast`:

```
ptep=0xffffff80a8136900   mem_sz=0x794c0000, page 0, ppn 0x220c3b
```

So 1984 MiB is not safe either. The images were rebuilt at 1792 MiB:
`dram-size=0x70000000`, managed range `0x880000000`-`0x8EFFFFFF`, ending
exactly at the `0x8F000000` trampoline page, which is now outside managed RAM.
`out/BOOT-dream2lte-fts3-c4b-1792m.img` (16 789 520 B, SHA-256
`59f4499c...c0c2b`) and `out/BOOT-dream2lte-fts3-c8-1792m.img` (16 789 520 B,
SHA-256 `ddb64877...fd02d6`) keep `sweetfb_hz=30` and
`vm_compression_limit=1048576`. The 4-core image was flashed to
`by-name/BOOT` (`sda7`) from TWRP and the 16 789 520-byte readback matched
SHA-256 `59f4499c...c0c2b`. It was then booted and **panicked** in
`write_pte_fast` (`ptep=0xffffff80a763d28`, `mem_sz=0x6d4e0000`), so the
trampoline-page theory is dead. The 8-core image has not been flashed. The
recovery that performed the write reported `ro.product.device=dream2lte`,
`ro.product.model=SM-G955F` and `/dev/block/by-name/BOOT -> /dev/block/sda7`
(41 943 040 B).

8-core bring-up is in `xnu/patches/0125-dreamlte-8core.patch` (commit
`9ca06f9`): all eight CPUs are forced to logical cluster 0 so CLUTCH does not
create a second `PSET_SMP` in `pset_node0`, and `SweetCPU` now runs the
Mongoose cluster QCH/CLKSTOP/DD4/sequencer sequence plus the per-core DD write.
The 8-core kernel built successfully as workflow run `47821647485` on commit
`5cb1a21` (kernel SHA-256 `5f4ef57a...3e88`). The 8-core 1984 MiB image
`out/BOOT-dream2lte-fts3-c8-1984m.img` (SHA-256 `3fbdde0e...fdb8`) was
superseded by the 1792 MiB image above before it ran; the payload checks of the
1792 MiB one confirm `cpus=8`, `dram-size=0x70000000` and the `0125` marker. It
has not run on the phone. Two `macos-15` arm64 builds were cancelled for lack of
runners, so the workflow now defaults to `macos-15-intel`. Full details, the ADT MPIDR map and the next stage are in
`PROGRESS.md`.

### 1792 MiB boot panic and the 1 GiB page-size switch (2026-12-07)

Observation: the 4-core kernels embedded in
`BOOT-dream2lte-fts3-c4b-{1g,2g,1984m,1792m}.img` are byte-identical
(kernel-segment SHA-256 prefix `688ec62cd674ee5c`), so the DRAM window is the
only variable between those boots. 2 GiB boots; 1984 MiB and 1792 MiB panic at
boot in `write_pte_fast`, so this is not a monotonic ">1 GiB" limit.

`osfmk/arm/arm_init.c` (`args->memSize > 1 GiB`) selects
`PAGE_SHIFT_CONST = PAGE_MAX_SHIFT` (16 KiB). A5XELTE has 4 KiB hardware pages
(`ARM_PGSHIFT == 12`, `__ARM_16K_PG__` is not defined), so above 1 GiB the
kernel runs XNU's mixed mode: `PAGE_RATIO == 4` (`osfmk/arm/pmap/pmap.h`) and
`write_pte_fast()` updates a 4-PTE group per software page. At <=1 GiB the same
mapping is a single 4 KiB PTE and the group write never executes, which is why
the 1 GiB images work.

A `ptep & 0x1f == 8` failure means leaf index 1 mod 4, i.e. the faulting VA was
4 KiB but not 16 KiB aligned; a 4 KiB offset of the page-table page itself
would still be 32-byte aligned. The boot chain only guarantees 4 KiB alignment
of the boot addresses: `shim/dreamlte/loader.c` sets
`topOfKernelData = ba_pa + 4096`, and `arm_vm_init()` derives `physmap_base`,
`avail_start` and the early `io_map()` range from it. Patch 0124 rounds
`physmap_base` to a 32 MiB twig for DREAMLTE, which is why the tested layouts
happen to hit the bad VA only for some window sizes.

`0126-dreamlte-kernel-va-alignment.patch` rounds `topOfKernelData` and
`pmap_bootstrap()`'s `vstart` to `PAGE_SIZE` in the mixed configuration, fixes
`io_map()`'s startup reservation to consume `alloc_size` (it reserved only
`round_page(size)`), and makes `pmap_enter()`, `pmap_map()` and
`pmap_map_bd()` panic with the offending VA instead of the opaque PTE address.

Next: rebuild through `xnu.yml` with 0126, flash the 1792 MiB 4-core image
(payload parameters unchanged) and record the first panic line. If it still
panics, the new message carries the exact `v`/`virt`; if it boots, test a
respring (Larger Text) to see whether the 2 GiB userland panic remains.

### 0126 build, both 1792 MiB BOOT images, S8Bench (2026-12-07)

The `xnu` workflow run `47852577893` on `macos-15-intel` finished successfully
for commit `06034c1`; the `xnu-kernel` artifact was copied to
`out/ci-xnu-47852577893/kernel.development.a5xelte` (17 072 736 B, SHA-256
`88a09548e7141e668aeff3a2d15b08cc33ad8c7d4ae11d052af313f574455904`). The
Mach-O contains the new `is not PAGE_SIZE aligned` panic string, confirming
that 0126 is in the build.

Both BOOT images were rebuilt locally from that kernel, `out/dream2lte-1792m.adt`
and `shim/dreamlte/out/Image`:

| image | cores | size | SHA-256 |
| --- | --- | --- | --- |
| `out/BOOT-dream2lte-0126-c4b-1792m.img` | 4 | 16 789 520 B | `cc53f798be5f4a49da7b64de19fb9f16821453309b4dabd00830cb42820efeba` |
| `out/BOOT-dream2lte-0126-c8-1792m.img` | 8 | 16 789 520 B | `fc07260576ecb8273cce9e9cd9db27d19091a2bd6328cbaffb827aa9cb7bd23e` |

Both use `dram-base=0x880000000`, `dram-size=0x70000000`,
`vm_compression_limit=1048576` and `sweetfb_hz=30`; only `cpus=4`/`cpus=8`
differs. Neither has been flashed yet.

`S8Bench.app` was added under `tools/s8bench/` with a separate workflow
`.github/workflows/build-s8bench.yml`. Run `47858680961` succeeded and the
artifacts are in `out/apps/`: `S8Bench.ipa` (SHA-256
`b8c0bee35d69e6489f7dd7aef32c8c3fc60e561855ac4c3aa43d9dced64fb52b`), the
arm64 `S8Bench.app` (binary SHA-256
`2a43adf9f84a18a2c56b3db82b340de951790c858820213563e130a0b5a3085f`) and
`S8Bench.app.zip`. The five tabs cover System, UI & Render, Touch & Metal,
Hardware & I/O and the IPA installer. `PROGRESS.md` has the three TWRP commands
that copy the bundle into `/Applications` on the HFS+ USERDATA root; the icon is
registered by the boot-time `/Applications` scan (or by `uicache -a` if the
rootfs provides it).

Next: flash the 0126 4-core image and capture the first panic line. The new
`panic` prints `v`/`virt` (not just `ptep`), so either the fix boots or the
remaining caller is named directly.

### 0127 console handoff, macos-15-intel startup failure, S8Bench installer (2026-12-07)

The 1792 MiB userland with 0126 ran, but the DECON kept scanning out the
loader console buffer: `a5fb_noconsole=1` only suppressed new lines from the
first swap, and on the S8 that swap can arrive with an empty layer mask, so
the boot log stayed painted over SpringBoard (`SWEET SURF: backboardd create
id 4 1440x2960`). `xnu/patches/0127-dreamlte-fb-handoff.patch` (commit
`c3512a7`, 3 hunks, 40 insertions) makes `AppleCLCD::start` parse both
`a5fb_noconsole` and `sweetfb_noconsole`, set `sweet_console_muted`, clear the
panel once at start and once on the first present, and leaves panics visible.

The patch was validated against the authoritative post-0124
`SweetFramebuffer.cpp`: applying 0046/0054/0056/0058/0061/0062/0067/0079/0088/
0109/0118 then the committed LF 0124 blob produces a file whose git blob is
`ec6b9da`, exactly the post-image hash 0124 declares. `git apply --check
--whitespace=error-all` passes and the result is the 696-line target, byte for
byte (Windows `core.autocrlf=true` had checked 0124 out as CRLF, which is why
a plain working-tree apply failed).

CI, in order:

- push run `47900286238` and dispatch `47900556980` both ended
  `startup_failure` with zero jobs after 1-2 minutes.
- `shim` (Linux) on the same commit ran fine, so the account was not blocked;
  dispatching `xnu` with `-f runner=macos-15` started normally.
- `macos-15-intel` is therefore broken at startup (as of 2026-12-07 19:30 UTC).
  `.github/workflows/xnu.yml` now defaults to `macos-15`; arm64 waits ~2.5
  minutes and builds in ~10.

Run `47900990551` (commit `c3512a7`, `macos-15`) succeeded. Its
`kernel.development.a5xelte` is in `out/ci-xnu-47900990551/` (17 072 736 B,
SHA-256 `8624a0b9d6399ab5241bd7d94f6b9ad90bd8fc7a13feeafd79c6d3e19a24a8be`)
and contains the `PE_parse_boot_argn("sweetfb_noconsole")` literal, which the
0126 kernel does not - 0127 was applied, not skipped. Segments are
page-padded, so the file and payload sizes are unchanged from 0126.

New images (same 12 368 B ADT, same loader, same 16 496 288 B payload size):

| image | cores | SHA-256 |
| --- | --- | --- |
| `out/BOOT-dream2lte-0127-c4b-1792m.img` | 4 | `c5003d147159368c51daf23af6f65834099dc1704a49a9e76c749735e7e8d2a8` |
| `out/BOOT-dream2lte-0127-c8-1792m.img` | 8 | `4379dabf6be8209721a8f06a01d5965e55baf6795a0313f900a6045ab58fe7ca` |

The 4-core image was pushed to TWRP 3.7.1 and `dd`'d to `by-name/BOOT`
(`sda7`); the 16 789 520-byte readback matched the hash above. It replaced
`BOOT-dream2lte-fts3-c4b.img` (512 MiB), so the phone had not been running
a 1792 MiB 0126 image when this session started.

S8Bench installation: TWRP 3.7.1 is a 4.4.302 kernel with no `hfsplus` module
(`/proc/filesystems` lists only ext/f2fs/vfat/fuse), so the old three-command
`mount -t hfsplus` recipe cannot work. `tools/dreamlte/install-s8bench.ps1`
now edits the root image offline in the ASoftware helper VM: it packs the
`.ipa`, the guest script and `.job/*` into a tar, QEMU attaches the image as
`d0`, the guest settles/fsck's the volume, extracts the app with the zip's
Unix modes, installs `/Applications/S8Bench.app` (directory 0775 root:admin,
binary 0755, files 644), deletes `com.apple.Accessibility.plist` and
`com.apple.UIKit.plist`, renames the LaunchServices csstore to `*.stale`, and
fsck's again. Tested end to end on a 512 MiB synthetic HFS+ image built and
verified by two more helper jobs; the real 16 GiB image needs a `USERDATA`
reflash, which is destructive and waits for confirmation.

Next: confirm the console is gone on the flashed 4-core image, then flash the
8-core one; then the 720x1480 target and Mali-G71 MP20.

### Black screen after 0127: stuck Display Zoom (2026-12-07)

The 0127 c4b image booted. The console overlay is gone, which is the first
hardware confirmation that 0127 works, but the panel is black. The persistent
log (`logs/sweetlog-0127c4b.txt`, flush #48) shows a running userland (SpringBoard,
Spotlight, maild, InCallService, locationd, touch/key events, repeated
`SWEET FB: display on`) with **zero** `SWEET FB: swap` layer copies.

The working Dec 6 log (`logs/sweetlog-boot3.txt`) presented 1440x2960 BGRA
layers (16 logged swaps, then 1000/2000-swap counters). The black boot instead
has backboardd creating 960x2079 BGRA surfaces plus a 1440x2960 2-plane
surface. 960x2079 is exactly iPhone X Display Zoom (320x693 @3x); in that mode
CoreAnimation enables no single-plane BGRA layer, and `present()` only copies
`bpe == 4`, one-plane surfaces, so there is nothing to show after the handoff
clear. Both boots report `sweetfb_native=1` / presented as 1440x2960, so this
is a USERDATA preference state, not a kernel regression.

Recovery: the pristine `E:\hakios\ios16-root.img` has no
`com.apple.UIKit.plist` or `com.apple.Accessibility.plist`, so flashing a clean
USERDATA (pristine base + S8Bench) clears the zoom. The HFS+ geometry matches
(HFSX, 1 MiB blocks, 16384 blocks = 16 GiB); the partition is 50.6 GiB but the
volume uses the first 16 GiB. A 32 MiB manifest of the base is 512 chunks, 374
with data (11.7 GiB). This needs 16 GiB free next to the target and a
destructive USERDATA write, so it waits for disk space and confirmation.

Next: reset the display, confirm the 1440x2960 BGRA path, then flash the
8-core 0127 image and move to 720x1480 + Mali-G71 MP20.

### 0128 io_map VA alignment, S8Bench v2, 4-chunk USERDATA update (2026-12-08)

`0127` fixed the console but the 1792 MiB image still died later in the same
mixed 16K/4K configuration. The remaining caller is the post-startup
`io_map()` branch: `kmem_alloc()` only aligns to the VM map page size, which
stays at the 4 KiB hardware page, while `pmap_map()` installs 16 KiB PTE
groups. The returned VA can therefore be 4 KiB but not 16 KiB aligned and
`write_pte_fast()` panics exactly as before. `xnu/patches/0128-dreamlte-io-map-va-align.patch`
(commit `c725714`) allocates `alloc_size + PAGE_SIZE` into a new `alloc_start`,
rounds it up with `round_page()`, and maps `phys_addr` at that aligned start.
It must be applied after 0126; `git apply --check --whitespace=error-all`
passes on the 0126 post-image and the built tree reproduces the change.

CI: the arm64 `macos-15` pool left push run `47925831510` queued for over
three hours, so it was cancelled and re-dispatched on `macos-15-intel` with
`-f runner=macos-15-intel`. Run `47928617093` (commit `f2f7260`, which contains
0128) succeeded and started in ~10 s. Its `xnu-kernel` artifact is in
`out/ci-xnu-47928617093/`:

- `kernel.development.a5xelte` 17 072 784 B, SHA-256
  `65868b0cde6bcd53bd56030fd9c76fbfeabc0ec3c5331788f6ae668d0f6b3fb0`
- `xnu-buildtree` `osfmk/arm/io_map.c` contains `alloc_start`,
  `alloc_size + PAGE_SIZE` and `start = round_page(alloc_start)`, confirming
  the patch is compiled in (0128 adds no new string literal).

The 8-core 1792 MiB image was built from that kernel, the same
`out/dream2lte-1792m.adt`, `shim/dreamlte/out/Image` and the stock
`s8plus-facts/twrp/BOOT-stock-dream2lte.img` (SHA-256 `80003cebвЂ¦1bd1250`). The
cmdline is byte-identical to the proven 0127 c8 image (`cpus=8`,
`dram-size=0x70000000`, `vm_compression_limit=1048576`, `sweetfb_hz=30`,
`a5fb_noconsole=1` + `sweetfb_native=1`; 0127 honours both console keys):

| image | cores | size | SHA-256 |
| --- | --- | --- | --- |
| `out/payload-0128-c8-1792m.bin` | 8 | 16 496 336 B | `43793e2b09647892b6f8531090661334e2d4afe1ad892425d267e2bd06020128` |
| `out/BOOT-dream2lte-0128-c8-1792m.img` | 8 | 16 789 520 B | `21f9cbabdb36af3fece2791972b8f5b3e2a2e7becb051615fa2ab0d569b8e653` |

**0129: kernel-page rounding (the real 0128 panic fix).** The 0128 image
booted into `pmap_enter_options_internal: ... v 0xffff...8d000 is not
PAGE_SIZE aligned`. Root cause: in the >1 GiB mixed-page configuration
`vm_page_size` (and therefore `round_page()`/`trunc_page()`) stays at 4 KiB,
while the pmap installs `PAGE_SIZE` (16 KiB) PTE groups. The early allocator
`pmap_steal_memory_internal()` rounded its VA cursor with `round_page()`, so
after the first non-page-multiple allocation every later mapping could land on
a 4 KiB-only boundary; `io_map()`, `pmap_bootstrap()` and the 0126
`topOfKernelData` rounding had the same defect. 0129 adds
`round_page_size()`/`trunc_page_size()` in `osfmk/mach/arm/vm_param.h` and
uses them for `pmap_steal_memory_internal()`, `pmap_startup()`,
`vm_page_bootstrap()`, `pmap_bootstrap()` (`avail_start`, `vstart`),
`io_map()` and `topOfKernelData`. CI run `47936153400` (commit `bc16bc2`,
`macos-15-intel`) succeeded; `out/ci-xnu-47936153400/kernel.development.a5xelte`
is 17 072 296 B, SHA-256
`cebcd460a7a7d72e4bc548536a9cb8e7991fe68d3621edfb2e52d58a4e1472a9`. The
buildtree confirms all uses are compiled in.

| image | cores | size | SHA-256 |
| --- | --- | --- | --- |
| `out/payload-0129-c8-1792m.bin` | 8 | 16 495 856 B | `d173a82a5ca44f1476e1d4041a19140c518d48a31183486d046abba3c3db500c` |
| `out/BOOT-dream2lte-0129-c8-1792m.img` | 8 | 16 789 520 B | `e22fd4d1a8605515b036ea7f6c5dcbb0dc7db287389b6346fb80977cfccbc13f` |

The image was `dd`'d to `by-name/BOOT` (`sda7`) from TWRP 3.7.1; the exact
16 789 520-byte readback matched `e22fd4d1...bc13f`.

S8Bench v2 (commit `f2f7260`) rebuilt as `build-s8bench` run `47926545938`
(`macos-15-intel`, success). It wraps the whole Hardware tab in `@try/@catch`
(battery/IOPS, network/Wi-Fi, camera discovery/preview, `dealloc`), replaces
the unusable `UIDocumentPickerViewController` Import with an on-device file
list (`/var/mobile/Documents/IPA`, `/var/mobile/Documents`,
`/var/mobile/Downloads`, `/tmp`, app tmp), remounts `/` read-write with
`mount -u -w /` before copying to `/Applications`, pulls the first/last tab
title+icon inward 6 pt so "System" is not clipped, and bumps the bundle to
2.0/2. `out/apps/S8Bench.ipa` is 71 709 B, SHA-256
`2f1943fc7d30304c6ffa6b6f49e7c444bda4219f74aac618a491ce8a38c1b790`.

`tools/dreamlte/install-s8bench.ps1 -Image E:\hakios\ios16-s8bench.img -Ipa
out\apps\S8Bench.ipa -ResetPrefs:$false` replaced the app in the existing
image (260K, 6 files; fsck clean before and after; prefs kept so Display Zoom
stays reset by the clean base). A 32 MiB manifest of the new 16 GiB image is
512 chunks, 374 with data; only 4 chunks changed versus the flashed
`s8b.json`: `[0, 22, 215, 373]` (128 MiB, all with data) in
`E:\hakios\s8b-v2-changed.json`.

Next: boot the already-flashed `BOOT-dream2lte-0129-c8-1792m.img`; the four
changed USERDATA chunks (`flash-chunks.ps1 -Image E:\hakios\ios16-s8bench.img
-Manifest E:\hakios\s8b-v2-changed.json -Progress
E:\hakios\s8b-v2-progress.txt`) are already written and verified. Confirm eight
CPUs, 1792 MiB, no alignment panic, the S8Bench Hardware tab opening, Import
listing IPAs and "System" unclipped.

## Apps stage (2026-12-08)

0129 was observed booting to SpringBoard with animations and touch at about
5 FPS (8 CPUs, 1792 MiB, no alignment panic). USERDATA was then synced to
`E:\hakios\ios16-s8bench.img` from TWRP: 440 of 512 chunks already matched, 72
were pulled (2304 MiB), 435 non-zero chunks in the base manifest.

The offline helper install added the pruned Procursus toolset (88 023 040 B,
SHA-256 `9019FA361F28304E811C40E03B80E0D5F514428EC9C26C213B4D777EEFE5F1F2`,
1454 members; the first 88 217 600-byte build,
`9EFB1D587FEF2604FC2B28D504CD232099378A922CA5FE0603BF6C6D0CB168CE`, was
regenerated without the two stock files), NewTerm 3.0b1, Filza 4.0.1 (app,
`/usr/libexec/filza`, launchd job), S8Games
(IPA SHA-256 `86F84815675C889F7CDDD0FE87C86D3C90918B3F3F48E72D01BE3537D6B7E67A`)
and neofetch+gawk+libmpfr; `/var/jb/{usr,bin,sbin,etc,Applications,Library}` and
`/var/Liy/xina` were written and a read-only HFS+ mount plus `fsck.hfsplus -n`
were clean.

24 chunks `[0, 22, 49, 122, 141, 146, 200, 214, 215, 227, 240, 255, 257, 272,
372, 373, 374, 375, 376, 379, 380, 381, 382, 511]` (768 MiB) changed versus the
synced base, were flashed to `sda28` and SHA-256 verified
(`E:\hakios\s8apps-progress.txt`). Next: observe the boot and launch NewTerm
(zsh via `/var/jb/bin/zsh`), neofetch, Filza and S8Games.

## System-binary restore (2026-12-08)

The first boot after the apps stage panicked in the boot-task check:
`userspace panic: code signing identity mismatch for a boot-task
(dirs_cleaner, /usr/libexec/dirs_cleaner) observed=dirs_cleaner
expected=com.apple.dirs_cleaner`. The Procursus overlay had replaced two stock
files. A corrected collision scan (overlay names normalised by stripping a
leading `./`) found exactly these two:

| path | pristine size | mode | SHA-256 |
| --- | --- | --- | --- |
| `/usr/libexec/dirs_cleaner` | 54 144 B | 0555 | `F9EE81F822C5577CF013182D11CFD730C4E7C803B5945D91DCCC44661934E10F` |
| `/usr/bin/ltop` | 69 216 B | 0755 | `964570207F59C0ADBBF976949803AA803E4F1424760925C3AAD8FBCB52E166F2` |

`tools/dreamlte/restore-system.ps1` mounted `E:\hakios\ios16-s8bench.img`
read-write as `d0` and `E:\hakios\ios16-root.img` read-only as `d1` in the
helper VM, verified the reference hashes, copied both files with `cp -a`,
re-checked size/mode/hash on the target, and finished with a clean
`fsck.hfsplus`. The alternate volume header was then synchronised from the
primary.

The new manifest (`E:\hakios\s8apps-fix.json`, 437 non-zero chunks) differed
from the flashed state in 5 chunks: `[0, 215, 255, 257, 511]` (160 MiB). They
were flashed to `sda28` from TWRP and SHA-256 verified
(`E:\hakios\s8apps-fix-progress.txt`), then the phone was rebooted into iOS.
`tools/dreamlte/sync-alt-header.ps1` automates the header sync. `pack-overlay.py`
now excludes the two stock paths (a corrected scan reports 0 collisions) and
`install-apps.sh` refuses an overlay tar that still contains them, so a repeat
install cannot recreate the panic. The stock Files.app is not restorable: it is
absent from the pristine image too (it ships in Apple's system cryptex, which
is not mounted here).

## UI bugs: display-off, keyboard В«123В», Date & Time (2026-12-08)

Three reports after 0129: the power button does not blank the panel, the
system keyboard's В«123В» key does nothing, and Settings в†’ РћСЃРЅРѕРІРЅС‹Рµ в†’ Р”Р°С‚Р° Рё
РІСЂРµРјСЏ does not open. None of them is a crash: the 0129 console ring has no
`CRASH` line for Preferences, kbd or SpringBoard. В«123В» taps arrive
(`S8 TOUCH: down id=0 x=69..103 y=1832..1864`, no `edge` flag), and the
keyboard resources are intact (`KBLayouts_iPhone.dat` byte-identical to the
pristine image, `UI-Numbers = 123` in `Keyboard-default.plist`).

Two kernel changes were prepared:

- `xnu/patches/0130-dreamlte-display-power.patch` (commit `eb74d81`):
  `a5fb_keep_on` was ignoring every display-off. Under `DREAMLTE` the
  framebuffer now ignores display-off only while `sweet_fb_swap_count == 0`
  (the datamigrator blank before the first frame) and honours it later
  (`SWEET FB: early display-off ignored` / `late display-off honoured`).
- `xnu/patches/0131-a5xelte-devnull-tee.patch` (commit `7cd4075`): extends the
  0048 `/dev/null` stderr tee from `ARM64_BOARD_CONFIG_SWEET` to
  `ARM64_BOARD_CONFIG_A5XELTE`; the A5XELTE default is off (`-`) unless
  `sweetnull=` names processes. This is what makes the kbd/Preferences stderr
  visible as `|name| text` lines in the kernel log.

`tools/dreamlte/repack-boot.ps1` (commit `ed9360a`) repacks a BOOT image on
Windows without WSL, reusing the already-built shim loader; it reproduces the
0129 payload and BOOT hashes byte-identically. `tools/dreamlte/flash-boot.ps1`
(commit `f869953`) writes `by-name/BOOT` from TWRP and verifies the SHA-256
readback; it was tested by rewriting 0129.

Kernel build: workflow_dispatch run `48064295963` (macos-15-intel,
`main` = `f869953`) succeeded in ~13 min. Every `macos-15` (arm64) run before
it was cancelled while still queued with вЂњThe job was not acquired by Runner
of type hostedвЂќ; queue times for macos-13 were over 30 min. `macos-15-intel`
has started in ~4 s on all three recent successes.

| file | flash chunk | size | SHA-256 |
| --- | --- | --- | --- |
| `out/ci-xnu-48064295963/kernel.development.a5xelte` | - | 17 072 368 B | `f12648d430681f573ded259497f9ecc89c18a433ca0b2547608f2270d64bae60` |
| `out/BOOT-dream2lte-0131-c8-1792m.bin` | - | 16 495 920 B | `37bb468524839dfdbdd54c791b67ec5692320d9efdbe93d7a9ab90c5345ce74d` |
| `out/BOOT-dream2lte-0131-c8-1792m.img` | `sda7` | 16 789 520 B | `b9f3e08f9ef973fb178b7b6fb086db57601c614641ae8bb8bd314b5568bae569` |

The kernel contains both new `SWEET FB: ... display-off ...` strings and the
`|%s| %.*s%s` tee format (0 occurrences in the 0129 kernel), so 0130 and 0131
are compiled in. `.lse.txt` is unchanged from 0129 (`1 <K256>`), and the
kernel hash matches the artifact `SHA256SUMS`.

The BOOT was written to `by-name/BOOT` (`sda7`) from TWRP and the 16 793 600
byte readback matched `b9f3e08f...bae569`. The payload cmdline is the exact
0129 base (324 B, `cpus=8`, `dram-base=0x880000000`, `dram-size=0x70000000`,
`vm_compression_limit=1048576`, `sweetfb_hz=30`) plus 180 B of diagnostics
(504 B total, field limit 607):

```
sweetsample=Preferences,kbd,MobileSMS,NewTerm,SpringBoard,backboardd
sweetscan=Preferences,kbd,MobileSMS,NewTerm
sweetnull=Preferences,kbd,MobileSMS,NewTerm,SpringBoard,backboardd
```

Next: boot it, press power twice, open Date & Time and the В«123В» keyboard and
leave each broken state в‰Ґ5 min, then return to TWRP and pull the ring with
`tools/dreamlte/pull-sweetlog.ps1 -Name s8ui`; symbolicate `SMP` lines with
`tools/dreamlte/symbolicate-smp.sh` and read the `|Preferences|`, `|MobileSMS|`
and `|kbd|` lines.

**First on-device result (2026-12-08).** The user confirmed that the power
button now blanks the panel and wakes it: 0130 works. Blanking is slow
(~3 s, a gradual fade), waking is instant. The cause is the existing fade in
`SweetFramebuffer.cpp`: `kSweetFBRequestPowerChange` sets `fPowerOff` and the
vsync callback halves every channel for 7 frames (`step <= 6`), rewriting the
full 1440Г—2960 frame each time (~119 MB of read-modify-write) at the current
~5 FPS, so the 7-step fade takes seconds. It is cosmetic; a faster fade (1вЂ“2
steps) is possible in a later patch. The Date & Time section still does not
open in this boot; the В«123В» test is postponed, so no log was pulled yet and
the `SMP`/`|name|` evidence is still pending.

## Update 2026-12-08 (2): ring evidence, 16K alignment (0132), snake fix

The fresh 0131 ring (`logs/sweetlog-s8ui.bin` / `.txt`, 263 026 B, 4 280 lines,
4 SMP samples) was pulled and decoded.

- Neither reported UI bug is a crash. Preferences and kbd stay resident; at the
  samples they sit in `mach_msg`/run-loop (`pc 0x216c95030`, common to all
  sampled apps). There is no `CRASH` line for them.
- `|Preferences|` logs `XPC connection interrupted` (line 3751, 16:05:29): the
  Date & Time table waits on an XPC round-trip that never completes.
- `|kbd|` logs `CFURLSetResourcePropertyForKey failed ... no scheme`
  (line 4192, 16:09:42); the keyboard resources themselves are intact.
- `locationd` is in a continuous SIGTRAP crash loop (first at line 968, last
  at 4156): `pc 0x226284894 lr 0x22628488c far 0x2335005a0`, crash reason
  `0x600000001`/`ns 2`, `mh` and the caller frames change every time (dyld
  shared cache `slide 0x54684000`). Date & Time auto-timezone uses
  CoreLocation, so locationd is the prime suspect for the hang.

The В«123В» failure is a coordinate problem, not a dead key. The ring shows a
short tap whose lift drifts to the panel edge, so UIKit sees a drag, not a tap:

```
4182: S8 TOUCH: down id=0 x=41 y=1590
4183: SWEET HID: touch 0 down at 41,1590 edge
4184: SWEET HID: touch 0 up at 0,1709 edge
```

A clean tap on the same keyboard (`down 114,1751` -> `up 116,1743`) is only
8 px apart and works. The ST FTS driver's `s8fts_report` ignores the leave
event's own coordinates and reports the *last stored* motion point, which here
is a firmware edge clamp. The planned fix,
`xnu/patches/0133-dreamlte-touch-edge-motion-filter.patch` (prepared and
`git apply --check`-validated locally, not built yet), drops a motion sample
when it jumps more than ~4 mm from the last accepted point straight onto a
hard panel edge, so the tap never turns into a drag; it logs
`S8 TOUCH: drop edge motion`.

S8Games snake: `-step` read `snake.lastObject` as the head while `-drawRect`
and the new head insertion both treat index 0 as the head. `newGame` also built
the body as `[start, start+1, start+2]` (behind the wrong end). Fixed to
`firstObject`, body `start-i`, and the timer moved to `NSRunLoopCommonModes`
so it keeps ticking while a finger is down. Local only; not rebuilt yet.

### 16K alignment experiment: 0132

Successful-boot zone layout is fully 16K aligned, but `kmem_large_ranges[4]`
and `[5]` land on non-16K boundaries because `range_adjustment = size >> 3`
is not rounded. On this A5XELTE build the pmap backs kernel VA with 16K leaf
groups (`PAGE_SHIFT_CONST=14` above 1 GiB) while `round_page()` rounds to the
4 KiB user page, so the early panic
`pmap_enter_options_internal: pmap ... v 0xffff82000/0xfffeca000 is not
PAGE_SIZE aligned` is a sub-16K range boundary.

`xnu/patches/0132-dreamlte-zone-kmem-16k-align.patch` (validated with
`git apply --check` against the 0131 build tree) does four things:

- rounds every `zalloc.c` zone map/submap/meta/bits size and
  `zone_map_range.min_address` with `round_page_size()`/`trunc_page_size()`;
  each zone submap start is rounded up to 16K and the padding is taken from
  the remaining VA;
- rounds `kmem_suballoc()` `size` and fixed `addr`, `kmem_meta_size`,
  `largest_free_size`, `ptr_range_size`, `sprayqtn_range_size` to 16K;
- aligns `kmem_range_init` claims with `PAGE_MASK` and rounds the
  `kmem_large_ranges` adjustments to 16K;
- adds boot diagnostics: `A5 zone: <name> start:end size=... 16k=<0|1>`,
  `A5 zone sizes: PAGE_SHIFT=... PAGE_SIZE=...`, and a `kernel_map` entry
  audit `A5 kmem: MISALIGNED start:end` / `misaligned entries=N`.

Because `round_page()` already uses `PAGE_MASK` in kernel builds, the `_size`
swaps are mostly explicit no-ops; the behavioural changes are the zone-submap
start padding, the `kmem_range_init` `PAGE_MASK` locate and the rounded large
range adjustments. The diagnostics are what will confirm or refute a remaining
sub-16K range on the next boot.

Next: build 0132 (`workflow_dispatch`, `runner=macos-15-intel`, the pool that
started the previous successful run in seconds), repack BOOT with
`-AdtShift 0` and the exact 504-byte cmdline, flash only `sda7`, then power-cycle
ten times and read `A5 zone sizes`, `A5 zone:` and `A5 kmem:` from the ring.
Then build 0133 (tap anchor + optional locationd workaround).

**Built and flashed (2026-12-08).** `xnu` run `48120517603`
(`macos-15-intel`) succeeded. The kernel has the new strings
(`A5 zone sizes`, `A5 zone:`, `A5 kmem: MISALIGNED`, `misaligned entries=`),
`.lse.txt` is unchanged (`1 <K256>`), and the hash matches `SHA256SUMS`.
BOOT repacked with `-AdtShift 0` and the byte-identical 504-byte cmdline
(`out/cmdline-0131.txt`); the payload cmdline reads back `len 504 match True`.
Written to `sda7` from TWRP with a byte-for-byte readback match.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48120517603/kernel.development.a5xelte` | 17 072 392 B | `0ee51b05c04365804f8b7a8da79c712ce83bc86e21e928481576ca8927e1ab0e` |
| `out/BOOT-dream2lte-0132-c8-1792m.bin` | 16 495 952 B | `961011b56b3c0798dcb6d1194913e9f688187f4bff13c4dd6c92cbfe4f8c1024` |
| `out/BOOT-dream2lte-0132-c8-1792m.img` | 16 789 520 B | `59f73c6977ab2320a6b3d7cde3b747dc4566488734b00a91bb6aaeabd713503b` |

`S8Games` was rebuilt by `build-s8games` run `48120498468` (snake fix):
`out/apps/s8games-ci/S8Games.ipa` 37 830 B, SHA-256
`583ade7c5669121744105342415fd175c34f525f854602bf7b37eb77cd947e09`
(not installed yet).

Next on device: power-cycle ten times and confirm boot/no panic, then pull the
ring (`tools/dreamlte/pull-sweetlog.ps1 -Name s8ui132`) and read the `A5`
lines. `xnu/patches/0133-dreamlte-touch-edge-motion-filter.patch` (edge-motion
drop, `git apply --check`-clean) is the touch fix for the В«123В» key; it is not
built or flashed yet.

**First on-device 0132 result (2026-12-08).** The flash/readback was fine, but
the first two boots after it still panicked; only reconnecting the battery
flex produced a working boot вЂ” the same pattern as before 0132. The user
reported two panic addresses, `0xfffffff37c63cb` and `0xfffffff69ab8a9`.
Both fall inside allocator VA on the known-good 0131 boot: the first is in the
zone map (`zones 0xfffffff08a74c000вЂ“0xfffffff68a74c000`, specifically GEN1
`0xfffffff2a49c4000вЂ“0xfffffff38ae1c000`), the second just inside
`kmem_ptr_range` (`0xfffffff69a8d4000вЂ“0xfffffff6f2374000`). Both have non-page
low bits (`0x3cb`, `0x8a9`), so if they are the panic `v` the caller is passing
a byte-offset VA, not merely a misaligned range start; 0132's range alignment
would not fix that. If they are `pc`/`lr`/`far`, they are wild-jump/fault
addresses in the heap.

The failure correlates with a **warm reset** (button reboot) rather than a
cold power-on: a battery reconnect fully drops PMIC/DDR state, a button reboot
does not. The next step is therefore to separate the two cases: cold boot
(full power-off, wait, power-on) versus warm reboot, capture the full panic
line (`panic(...)`, `pmap`, `v`, `mem_sz`, caller/bt), and pull the ring of the
successful battery-reconnect boot to read the `A5 zone`/`A5 kmem` audit.

**0132 audit from the working boot (2026-12-08).** Pulled
`logs/sweetlog-s8ui132.txt` (4 822 lines, flush #81) from the successful
battery-reconnect boot. The alignment work is confirmed:

- every early range start/end on lines 7вЂ“30 is a 16K multiple (0 offenders);
- all 7 zone submaps print `16k=1` (`A5 zone: VM/RO/GEN0..3/DATA`), 0 print
  `16k=0`;
- `kmem_large_ranges[4]` = `0xfffffffb6faf8000` and `[5]` =
  `0xfffffffaa6798000`, both 16K aligned (0131 had non-aligned
  `вЂ¦7c9e39800` / `вЂ¦70cc1e800`);
- `A5 zone sizes: PAGE_SHIFT=14 PAGE_SIZE=0x4000`, and
  `A5 kmem: misaligned entries=0`.

So 0132 does align `zone_init`/`kmem_init` on a real boot. The remaining
probabilistic panic is therefore *not* a range-start misalignment: the two
user-reported addresses have non-page low bits (`0x3cb`, `0x8a9`) and sit
inside, not at the start of, the zone / `kmem_ptr` maps, i.e. an interior VA
handed to `pmap_enter` by the faulting caller. Note the `A5 kmem` audit runs in
`kmem_range_init` before the per-subsystem `kmem_suballoc`s exist, so the `A5
zone` lines cover the zone submaps but a later-rank audit is still needed for
the kmem submaps. The blocking artifact for the next step is the panic text
(`pmap` pointer, `v`, `mem_sz`, `@pmap.c:вЂ¦`, and the backtrace), i.e. the
photo the user is preparing.

**0133 built and flashed (2026-12-08).** `xnu` run `48123602915`
(`macos-15-intel`, head `3aab70d`) succeeded. The kernel keeps the 0132
diagnostics and adds the edge-motion drop
(`S8 TOUCH: drop edge motion` present in the binary); `.lse.txt` is unchanged
(`1 <K256>`) and the hash matches `SHA256SUMS`. BOOT was repacked with
`-AdtShift 0` and the same byte-identical 504-byte cmdline
(`out/cmdline-0133.txt`), then written to `sda7` from TWRP with a
byte-for-byte readback match.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48123602915/kernel.development.a5xelte` | 17 072 392 B | `8b807356ba93b74c1f73b0b37bcdc22d3946df08933e677afe6160eed54aecf8` |
| `out/BOOT-dream2lte-0133-c8-1792m.bin` | 16 495 952 B | `027d4a80bb77a91d08d9020bea31d5c8c965c170fab76392fa4dc1c82459cf28` |
| `out/BOOT-dream2lte-0133-c8-1792m.img` | 16 789 520 B | `8892052f7b0a47a3c5052e4f7edc064a58cb2de0c99d518ae1c6355ae0d6a6a8` |

Next on device: boot 0133 (battery reconnect for the best odds), then tap
В«123В» on the keyboard and check the ring for `S8 TOUCH: drop edge motion`
plus lines 4184-style `touch 0 up ... edge`. 0133 is touch-only, so a panic
during this test is still the unrelated probabilistic one. Also run the
cold-vs-warm matrix: full power-off + wait versus Power+VolDown, and record
which one panics; the panic photo/text remains the required artifact for the
next kernel step (0134: later-rank kmem audit plus `__builtin_return_address`
at the unaligned-VA check).


## GPU path (started 2026-12-08)

### Stage 1: SweetFramebuffer audit and 0134

Audit of `iokit/Kernel/arm/SweetFramebuffer.cpp` as built by 0124/0127/0130:

- `present()` runs once per shown frame and copies every enabled layer rect
  row by row, BGRA -> BGRA, with no conversion or scaling. Real frames carry
  1-2 layers, so a frame is 1-2 copies; the main full-panel layer alone is
  1440x2960x4 = 17.0 MB (or 10.4 MB at 1080x2400).
- `swap()` only records the latest frame; it presents immediately when the
  `sweetfb_hz` gap has elapsed, otherwise the 60 Hz timer presents it.
  `fDirty` is cleared under `fLock`, so the same frame is not copied twice.
- DECON sync: `sweet_fb_wait_frame_done()` clears the frame-done bit and
  waits up to 20 ms for the next one, so a present can add up to one panel
  frame of latency.
- The panel is `IOMemoryDescriptor::withPhysicalAddress` +
  `map(kIOMapWriteCombineCache)`: normal non-cacheable / write-combining,
  which is the right mode for scanout (no cache maintenance needed). Source
  IOSurfaces are `IOBufferMemoryDescriptor`s read through `getBytesNoCopy()`
  (ordinary cacheable aliases of the user's `kIOMapDefaultCache` mapping), so
  the source read hits cache; this is coherent as long as the surface's
  `IOSurfaceCacheMode` stays default.
- The vsync timer is fixed at 60 Hz (16667 us); `sweetfb_hz` only throttles
  the copy rate. The DECON was measured at 60 Hz (30 frame-done in 0.5 s), so
  60 Hz is the real ceiling.
- Timer-path overhead: a 1132-byte `IOMallocData`/`IOFreeData` pair per
  presented frame.

`xnu/patches/0134-dreamlte-framebuffer-fast-copy.patch` (git apply --check
clean) changes only `SweetFramebuffer.cpp`:

- replaces the per-row `memcpy` with a 128-bit LDP/STP stream and a
  `prfm pldl1strm` every 128 bytes. It deliberately uses general-purpose
  registers rather than NEON `ld1/st1`: `swap()` runs in the client thread's
  context and the kernel does not preserve v0-v31 for it, so NEON would
  corrupt the caller's SIMD state. LDP/STP still move 16 bytes per
  instruction; rows are 4-byte aligned so the 16-byte tail stays `memcpy`.
- removes the per-frame allocation by keeping the swap record in the timer's
  `fVsyncRec`;
- adds `SWEET FB: perf N frames N MB N us/frame N MB/s` every 300 presented
  frames (copy time measured with `absolutetime_to_nanoseconds`);
- adds `sweetfb_nowait=1` to skip the frame-done sync for a tearing/latency
  experiment; default is unchanged.

Build: `xnu` run `48144214923` (`macos-15-intel`, head `b0f67d2`), dispatched
2026-12-08. On the device: boot, then check the `perf` lines in the ring; the
copy rate can then be raised with `sweetfb_hz=60` (cmdline only) and the
`us/frame`/`MB/s` numbers show whether the CPU has headroom.

### Stage 2 research: Mali-G71 MP20 address map

The user-supplied `gpu@11500000` is not the GPU on this SoC: both mainline
Linux and the Samsung 8895 vendor DT put `dwmmc2` (the microSD controller)
at 0x11500000. The vendor tree's GPU node is `mali@13900000` (mainline has
no GPU node yet):

| block | base | notes |
| --- | --- | --- |
| Mali-G71 MP20 | `0x13900000`, `0x5000` | vendor `mali@13900000`, `arm,mali` |
| GIC IRQs | SPI 60 JOB, 61 MMU, 59 GPU | all `IRQ_TYPE_LEVEL_HIGH` |
| CMU_G3D | `0x13800000`, `0x8000` | PLL, gate and QCH registers |
| PMU pd-g3d | `0x164840e0` config / `0x164840e4` status | bits[3:0] = `0xf` = on |

`drivers/soc/samsung/cal-if/exynos8895/pmucal_local_exynos8895.h` gives the
documented G3D power-on sequence (the AP can drive it directly; this is not
an ACPM-only domain):

1. CMU_G3D +0x148 (PLL_CON2_G3D) <- `0x30000003`;
2. CMU_G3D +0x140 (PLL_CON0_G3D) bit 4 = 1;
3. CMU_G3D +0x100 (mux EMBEDDED_G3D_USER) bit 4 = 1;
4. PMU +0x40e0 bits[3:0] = `0xf`;
5. poll PMU +0x40e4 bits[3:0] == `0xf` (power-on ack).

Clock gates in CMU_G3D (from `cmucal-sfr.c`): AGPU +0x201c, AXI2APB +0x2020,
BUSIF_HPMG3D +0x2024, LHM_AXI_P +0x2028, LHS_AXI_G3DSFR +0x202c,
PMU_G3D +0x2030, RSTNSYNC +0x2034, SYSREG_G3D +0x2038, XIU_P +0x203c,
G3D_CMU +0x2004. Panfrost reads `GPU_ID` at GPU +0x0 (G71 is Bifrost gen1).

Planned 0135: an `ExynosMaliGPU : IOService` personality
(`IONameMatch = samsung,exynos8895-mali`, provider `IOPlatformDevice`), an
`/arm-io/gpu` ADT node, and a `dreamgpu=1` boot-arg gate. `start()` maps the
three blocks, runs the sequence above, reads `GPU_ID`, logs it, then runs the
reverse power-off sequence so an unmodified boot is unaffected. The gate is
required: reading a powered-off/ungated peripheral can hang the APB/AXI bus
on Exynos. The earlier kmem-audit idea moves to 0136.


### 0135: ExynosMaliGPU probe (written 2026-12-08)

`xnu/patches/0135-dreamlte-mali-gpu-probe.patch` (`git apply --check` clean
against the 0134 state) adds:

- `iokit/Kernel/arm/SweetMaliGPU.cpp`: `ExynosMaliGPU : IOService`,
  `IONameMatch = ('samsung,dreamlte-mali', 'samsung,exynos8895-mali')`,
  provider `IOPlatformDevice`. `start()` returns false unless the kernel
  booted with `dreamgpu=1`, so a normal boot never touches the GPU blocks.
  With the gate it maps CMU_G3D `0x13800000`/`0x8000`, PMU
  `0x16480000`/`0x10000` and Mali `0x13900000`/`0x5000`, records the initial
  pmu pd-g3d state and the 11 G3D gate registers, then:

  1. `CMU+0x148 <- 0x30000003` (PLL_CON2_G3D);
  2. `CMU+0x140` bit 4 (PLL_CON0_G3D);
  3. `CMU+0x100` bit 4 (mux EMBEDDED_G3D_USER);
  4. force gate open for AGPU `0x201c`, AXI2APB `0x2020`, BUSIF_HPMG3D
     `0x2024`, LHM_AXI_P `0x2028`, LHS_AXI_G3DSFR `0x202c`, PMU_G3D
     `0x2030`, RSTNSYNC `0x2034`, SYSREG_G3D `0x2038`, XIU_P `0x203c`,
     G3D_CMU `0x2004`, HPM targetclk `0x2008`
     (bit 20 MANUAL=1, bit 21 CG_VAL=0 per `cmucal-sfr.c`);
  5. `PMU+0x40e0` bits[3:0] = `0xf`, poll `PMU+0x40e4` for `0xf` (50 us x
     200 = 10 ms budget);
  6. `IODelay(1000)`, then `GPU_ID` at `0x13900000+0` plus L2/tiler/mem/
     mmu/as/js feature registers; `GPU_ID` and `gpu-alive` are published as
     service properties for `ioreg`.
- Then it restores the initial state: pmu config/status back to the
  recorded value (only if the probe itself powered the domain), mux/PLL off,
  and the 11 gate registers written back verbatim.
- `iokit/conf/files.arm64`: `SweetMaliGPU.cpp optional iokitcpp`.
- `iokit/KernelConfigTables.cpp`: the personality above inside the
  A5XELTE/DREAMLTE block.

`tools/mkadt_dreamlte.py` gains `/arm-io/gpu` (`device_type = gpu`,
`compatible = samsung,dream2lte-mali | samsung,dreamlte-mali |
samsung,exynos8895-mali`, `reg = <0x13900000 0x5000>`); generated ADT is
12 616 bytes for dream2lte/1792 MiB/1125x2436. SweetPlatformExpert already
creates nubs for every `/arm-io` child except `gic`, so no platform-expert
change is needed.

Expected ring lines with `dreamgpu=1`:
`SWEET GPU: pd-g3d before: cfg ... status 0x0`,
`SWEET GPU: pd-g3d power-on ack 0xf after N us`,
`SWEET GPU: GPU_ID 0x........ (expect 0x0710xxxx for Mali-G71)`,
`SWEET GPU: L2 ... tiler ... mem ... mmu ... as ... js ...`,
`SWEET GPU: pd-g3d restored off, status 0x0`.

Then 0136 (not written yet): `ExynosMaliGPUUserClient` + `IOExternalMethod`
selectors for (a) mapping a page-aligned command buffer, (b) a serialised
"write a register / read a register" pair for bench tests, (c) later, job
submission descriptors. Keep it behind the same `dreamgpu=1` gate and only
expose MMIO through a validated offset range.


**0134/0135 built (2026-12-08).** The first `xnu` run `48144214923` failed in
the 0134 code: `absolutetime_to_nanoseconds()` is `void f(uint64_t, uint64_t *)`
in xnu-8796, not a returning function. Fixed in `74db59b` (run `48146503794`
succeeded) and the docs/0135 personality then needed one more change: the
`KernelConfigTables.cpp` gpu block must not test `DREAMLTE` (a header-only
define this file never includes; the compiler only passes
`ARM64_BOARD_CONFIG_A5XELTE`), or the personality is compiled out. Final run
`48149875571` (head `3511fbc`, `macos-15-intel`) succeeded; the kernel contains
`samsung,dreamlte-mali`, `samsung,exynos8895-mali`, `ExynosMaliGPU`,
`dreamgpu`, `SWEET GPU: GPU_ID` and `SWEET FB: perf`.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48149875571/kernel.development.a5xelte` | 17 092 480 B | `b7551b5507abe90062414e753028b5ffd54b8848a8fad94673bbe607466eb5c6` |
| `out/dream2lte-1792m-gpu.adt` | 12 548 B | `8d4b44e848adc81673cb081683f8f03f865f4061c59127dbf0a4f8445243b201` |
| `out/BOOT-dream2lte-0134-c8-1792m.bin` | 16 516 032 B | `689580230f446e6f0860a29296f2a48eb26c10a6bdfca04671ea4cb7415ce1b6` |
| `out/BOOT-dream2lte-0134-c8-1792m.img` | 16 810 000 B | `a5538fe14a7aea6cfbe85120b5407460208c0dffff50d9b65e16cb83ab069126` |
| `out/BOOT-dream2lte-0135-c8-1792m.bin` | 16 516 224 B | `40a11e89acb161010ffbf0dd2b2567bda265b03c353d3a08330add44b3665686` |
| `out/BOOT-dream2lte-0135-c8-1792m.img` | 16 810 000 B | `363a26ed963da8931ddce6d3f518bfa9aa435573fe2b7a0611f465024b5a66bb` |

The image is 20 480 B larger than 0133 because the kernel grew; the BOOT
partition is far larger, so this is expected. 0134 uses the proven
`out/dream2lte-1792m.adt` and the unchanged 504-byte cmdline; 0135 uses the
new ADT (gpu node verified with `adt_dump.py`) and a 515-byte cmdline
(`... sweetfb_hz=30 ... dreamgpu=1`).

Device order (BOOT `sda7` only, readback verify each time):

1. `0134`: boot normally, open a few apps / springboard for >5 s, then read
   the ring. Expect `SWEET FB: perf 300 frames ... us/frame ... MB/s` every
   5 s while something animates. With `sweetfb_nowait` absent the number is
   end-to-end present latency (includes the DECON wait); a second boot with
   `sweetfb_nowait=1` in the cmdline measures the pure copy.
2. `0135`: only if 0134 boots. Flash, boot with `dreamgpu=1`, read the ring
   for `SWEET GPU: pd-g3d ...`, `power-on ack 0xf`, `GPU_ID 0x........`,
   feature registers and `pd-g3d restored off`. `ioreg -l` should show the
   `ExynosMaliGPU` service with `gpu-id`/`gpu-alive` if the read is sane.
   If the boot hangs at the probe, the domain or a gate write is wrong; boot
   the 0134 image (no `dreamgpu`) to recover.


**0134/0135 device results (2026-12-08).** Both images booted on the phone
(c8/1792 MiB, kernel `48149875571`).

0134 (`logs/sweetlog-134.txt`): normal SpringBoard run, ring line 3225
`SWEET FB: perf 300 frames 4877 MB 15810 us/frame 1028 MB/s`. 300 x
1440x2960 BGRA (~4877 MiB) in 4.74 s; 15.81 ms/frame is the 60 Hz vsync
ceiling and the figure still includes the DECON frame-done wait, so this is
end-to-end present latency, not pure copy bandwidth.

0135 (`logs/sweetlog-135.txt`, lines 80-92): also booted, `asoftinstalld`
logged `iOS is up (64 s after boot)`. Probe data:

- `pd-g3d before: cfg 0x0000000f status 0xf` -- the domain was already ON at
  kernel start (bootloader / PMU reset default), so the probe did not power
  it on and took the `was already on` path.
- `GPU_ID 0x60a00001` -- decode with the kbase new-format GPU_ID
  (`mali_kbase_gpu_id.h`): arch_major 6 (Bifrost gen1), arch_minor 0,
  arch_rev 0xA, product_major 0 -> `GPU_ID2_PRODUCT_TMIX` = **Mali-G71**.
  The patch's `expect 0x0710xxxx` text is wrong: `0x07xx` is the old Midgard
  product-id format; Bifrost uses the `arch_major.product_major` encoding,
  so `0x60a00001` is a valid Mali-G71 ID and the read is real.
- Feature regs (patch labels are shifted by one from 0x08 onward because it
  did not know `GPU_CORE_FEATURES` sits at 0x08):
  `L2_FEATURES 0x07130206`, `CORE_FEATURES 0x00000000`,
  `TILER_FEATURES 0x00000809`, `MEM_FEATURES 0x00000301`,
  `MMU_FEATURES 0x00002830` (VA 48 / PA 40 bits), `JS_PRESENT 0x00000007`
  (3 job slots). `CORE_FEATURES` reading 0 is suspicious (shader cores were
  never powered/reset); 0136 should soft-reset and re-read. AS_PRESENT
  (0x18) was never read by 0135.
- `pd-g3d was already on, left running` -- the probe left the domain
  powered, so the whole session ran with G3D on; that is the chip warming
  the user reported, not a new power-on by the patch.
- After `identityservicesd` the ring shows the pre-existing
  `CRASH locationd[255] sig 5` loop and SMP stack samples, no GPU fault and
  no panic. The black screen is the known locationd/SpringBoard problem.

Next stage (0136), still behind `dreamgpu=1`: (a) decode GPU_ID and log
`Mali-G71`; (b) always drop `pd-g3d` after the probe even when it was
already on (verify child `pd_isphq` is off first) so a probe boot does not
bake the SoC; (c) add `ExynosMaliGPUUserClient` with validated MMIO
read/write selectors and command-buffer mapping.

**0136 built (2026-12-08).** Patch
`xnu/patches/0136-dreamlte-mali-gpu-userclient.patch` (19 852 B, git blob
`94d15518df71937063ad62a12d9cfc59ec28528e`) is commit `1cd4fdf`. The push
run `48161167310` was cancelled by the dispatched run `48161208067`
(`macos-15-intel`, 14 min, success).

The kernel contains `ExynosMaliGPUUserClient` (27 hits), the
`Mali-G71 (Bifrost gen1)` decode and `pd-g3d left off`. The user client
adds selectors 0 read32, 1 write32, 2 powerOn, 3 powerOff, 4 mapCmd,
5 info, 6 cmdPage over a 64 KiB shared kernel/user buffer, and
`clientClose` forces the domain off. `start()` now always drops `pd-g3d`,
even when the bootloader left it on; that is the 0135 heating fix.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48161208067/kernel.development.a5xelte` | 17 097 160 B | `2cf3cc79312a56d90c2fe172a491b9c3a9eec4ddee70c7e83e582b1a1c4b9d17` |
| `out/dream2lte-1792m-gpu.adt` (unchanged) | 12 548 B | `8d4b44e848adc81673cb081683f8f03f865f4061c59127dbf0a4f8445243b201` |
| `out/cmdline-0136.txt` | 515 B | 504-byte base + ` dreamgpu=1`, byte-identical to 0135 |
| `out/BOOT-dream2lte-0136-c8-1792m.bin` | 16 520 912 B | `1fa7453c3d84df31324bd51e87df58cd4e05d3bf1d3f7e15c1ebf9da35bdfa7d` |
| `out/BOOT-dream2lte-0136-c8-1792m.img` | 16 814 096 B | `f32b85ac1070b89cb7ee9607147fc5e3b30279afba492b2655eb671cdd7bfd39` |

The image is 4 096 B larger than 0135 (kernel grew 4 680 B); the payload
cmdline reads back 515 B, byte-identical, and the ADT still carries
`samsung,dreamlte-mali` / `samsung,exynos8895-mali`.

On device (flash `sda7`, readback verify, boot with the built-in
`dreamgpu=1`): expect
`SWEET GPU: pd-g3d before: cfg 0x0000000f status 0xf`,
`GPU_ID 0x60a00001 = Mali-G71 (Bifrost gen1) (arch 6.0 rev 10 product 0)`,
the 7 feature registers (`as` now comes from 0x18),
`pd-g3d left off, status 0x0` and `user client ready`, and no SoC heating.
If the boot hangs in the power-off sequence, reflash the 0134 image (no
`dreamgpu`) to recover.

**0136 device result (2026-12-09 00:20 +03).** Flashed to `sda7` and read
back byte-for-byte (`F32B85ACвЂ¦D7BFD39`). Ring `logs/sweetlog-136.txt`:

- `pd-g3d before: cfg 0x0000000f status 0xf`;
- `GPU_ID 0x60a00001 = Mali-G71 (Bifrost gen1) (arch 6.0 rev 10 product 0)`;
- `L2 0x07130206 core 0x00000000 tiler 0x00000809 mem 0x00000301
  mmu 0x00002830 as 0x000000ff js 0x00000007`;
- `MMU VA 48 bits PA 40 bits, 3 job slots`;
- `pd-g3d left off, status 0x0`;
- `probe complete (user client ready)`.

The forced power-off works: the domain went from `0xf` to `0x0`, and the
phone stayed noticeably cooler than on 0135 (the user confirmed it did not
heat). `AS_PRESENT 0xff` = 8 address spaces; `CORE_FEATURES` still reads 0,
which likely needs a GPU soft reset before the read or is not populated on
this G71 -- the other feature registers are sane.

The screen stayed black, but iOS was running: SpringBoard/backboardd created
surfaces (`1125x2436`), `SWEET FB: display on`, touch and key events arrived,
and the log still shows the pre-existing `CRASH locationd ... sig 5` loop.
No GPU fault and no panic. The iOS fuel gauge read 39% / 3724 mV while TWRP
read 23%; the charger was not connected (`external=0 charging=0`).

Next: a small userland tool that opens `ExynosMaliGPU` and exercises
selectors 0/2/5/6, then a minimal job-submission test; separately try
disabling auto time zone / locationd for the Date & Time hang.

**dreamgpu userland tool (2026-12-09).** Commit `e8952ed` adds
`tools/gputool/main.c` (git blob `4ffb408162b2ceb9ae3ff7edfa94f70d1031e3d3`),
`tools/gputool/entitlements.plist` (`d4a2fbc7f0945e8b3508ec3f3d14149837c35a72`)
and `.github/workflows/build-gputool.yml`
(`71aa6af8fb5fc517ed48bcd1cc717b39a4468f90`). The workflow runs on
`macos-15-intel`, cross-compiles arm64, ad-hoc signs with
`platform-application`, `get-task-allow`, no-sandbox,
skip-library-validation and
`com.apple.security.iokit-user-client-class = ExynosMaliGPUUserClient`,
and uploads artifact `gputool` (run `48278918394`, success, artifact
`16270193027`).

The signed binary is `out/apps/dreamgpu`, 89 968 B, SHA-256
`d31b7667e5e75fd280a4eeceba8f4ffcde3ad17b23f0cea969656edcece56a72`;
checked as Mach-O 64-bit arm64 (`feedfacf`, cputype `0100000c`) with both
the IOKit class entitlement and `platform-application` strings inside the
signature blob. Commands: `info`, `props`, `status`, `read32`, `write32
--force`, `power on|off`, `map`, `cmdpage n|all`, `reset`, `job`
(prepares a Bifrost SET_VALUE descriptor and refuses to submit unless
`--submit --force`), `selftest`; `--keep-on` and `--verbose` are global.

`install-s8bench.ps1` gained `-Cli`: it stages the binary as `/work/dreamgpu`,
and `install-s8bench.sh` now accepts an app, a CLI or both, writing the CLI
to `/usr/local/bin` (root:wheel 0755) which is already in NewTerm's PATH.
The app/LaunchServices/csstore path is unchanged when only `-Cli` is used.
Real job submission stays blocked on MMU page tables, cache maintenance,
a GPU IRQ handler and a compiled shader.

**Frame log 0137 (2026-12-09).** Patch
`xnu/patches/0137-dreamlte-fb-swap-log.patch` (3 403 B, git blob
`09ae0e6cc5067ca9fab83241400762293a5a8632`, commit `5f5e4a8`), validated
locally by rebuilding the post-0134 `SweetFramebuffer.cpp` from 0046 +
every later patch that touches it and applying 0137 with `git apply`.

Evidence that forced it: 0132/0134 created `1440x2960` BGRA surfaces
(bpr 5888, single plane) and logged 16 `SWEET FB: swap` lines; 0135/0136
created `1125x2436` BGRA (bpr 4608) plus 2-plane YUV `1440x2960` and logged
**zero** swaps even though the `presented as 1440x2960` line is identical.
The old `present()` logged only enabled layers whose `sweet_surface_copy`
returned a surface, so `mask == 0`, an id-0 layer or a YUV-only record left
no trace; "no swap line" could mean no record at all or a record with an
empty mask. 0127 also clears the panel on the first present, so an empty
first mask ends on black and only a later valid present repaints it.

0137 therefore counts every record, prints the first 80, every 300th and
any record whose mask or layer ids changed: `rec <n> swap <id> mask <m>
layer <l> on|off id <s> surf <w>x<h> fmt <f> bpe <b> bpr <r> planes <p>
a <sx>,<sy> <aw>x<ah> b <dx>,<dy> <w>x<h>`. `swap()` now logs the first 20
calls and every 1000th with the record mask. The unused
`sweet_fb_swaps_logged` is gone. No copy behaviour changed: still no
scaling or centering, and `a5fb_noconsole=1` is kept because it only sets
`sweet_console_muted`, not the GUI path.

Next: build the 0137 kernel, wrap the same 1792 MiB / `cpus=8` /
`dreamgpu=1` image, flash `sda7`, let it run 3-5 min, pull the ring and
read the `rec` lines; only then decide whether 1125x2436 needs centering.

## USERDATA prepared: dreamgpu, Minecraft, prefs reset (2026-12-09)

The phone was not on adb, so `E:\hakios\ios16-s8bench.img` was edited in
place (no second copy: E: had 12.5 GiB free, C: 1.4 GiB, and the image is
16 GiB). The image already matched the flashed `s8apps-fix` state, so a
manifest diff is the flash plan. Recovery if the edit had failed is the
usual TWRP chunk sync; nothing was written to the phone.

Helper job (`tools\dreamlte\install-s8bench.ps1 -Image E:\hakios\ios16-s8bench.img
-Ipa "C:\Users\New\Downloads\minecraft 1.1.5.ipa" -AppName minecraftpe.app
-IpaCopy "C:\Users\New\Downloads\minecraft 1.1.5.ipa" -Cli out\apps\dreamgpu`):

- `fsck.hfsplus` clean before and after the mount (1 round each), free
  3.5G -> 3.3G.
- `/Applications/minecraftpe.app` installed as a system app (107M, 4424
  files, mode 755, root:wheel files, bundle root:admin), LaunchServices
  csstores renamed `.stale` so lsd registers it on the next boot.
- `/usr/local/bin/dreamgpu` (89 968 B, SHA-256
  `d31b7667e5e75fd280a4eeceba8f4ffcde3ad17b23f0cea969656edcece56a72`,
  root:wheel 0755).
- `/private/var/mobile/Documents/IPA/minecraft 1.1.5.ipa` (57 476 511 B,
  mobile 501:501, 0644) as the on-device import source.
- `com.apple.Accessibility.plist` deleted; `com.apple.UIKit.plist` was
  already absent (the job logs a reset only when the file exists).

New image: `E:\hakios\ios16-s8bench.img`, 17 179 869 184 B, SHA-256
`04e6f1bae131031f13c4a283fa895d01e14edb7efc2250d155a4a2a4b49e489f`.
Manifest `E:\hakios\s8gpu-mc.json` (512 x 32 MiB, 441 with data); diff
against `E:\hakios\s8apps-fix.json` -> `E:\hakios\s8gpu-mc-changed.json`:
**13 chunks** `[0, 22, 215, 374, 375, 382, 383, 384, 385, 386, 387, 388,
511]`, 416 MiB, all with data.

Minecraft is a decrypted App Store ipa (`LC_ENCRYPTION_INFO_64` cryptid 0,
`SC_Info` present). Whether it launches depends on signature/`cs` policy in
this kernel, not on the GPU; a launch failure there is not a GPU result.

Not flashed. Next, one TWRP session with user confirmation: flash
`out\BOOT-dream2lte-0137-c8-1792m.img` to `sda7`, boot 3-5 min, pull
`sweetlog-137`/`pmsg-137`; then flash the 13 chunks with
`flash-chunks.ps1 -Image E:\hakios\ios16-s8bench.img -Manifest
E:\hakios\s8gpu-mc-changed.json`, boot, and run `dreamgpu selftest` in
NewTerm. Keep the two steps separate so a black screen can still be blamed
on the kernel.

**Flash 0137 (2026-12-09).** The phone appeared in TWRP (`ce10182af104088a0b`,
TWRP 3.7.1, battery 68 %): `tools\dreamlte\flash-boot.ps1` wrote
`out\BOOT-dream2lte-0137-c8-1792m.img` to `sda7` and the readback SHA-256
matched `5239616e67b98afed82969ce40641b091f0c97171656014c666a76180c2721ad`
(16 818 176 B pulled back). `adb reboot` sent; the 3-5 minute iOS boot and
the `sweetlog-137` pull follow. USERDATA was not written: the 13-chunk
dreamgpu/Minecraft manifest still needs confirmation.

### 0138: interior 4K pmap entries (2026-12-09)

After the 13-chunk USERDATA update (`E:\hakios\s8gpu-mc-changed.json`, Minecraft
1.1.5 + `/usr/local/bin/dreamgpu`) was written and verified on `sda28`, 0137 was
retested. It panicked deterministically after warm resets with

```
panic(cpu 0 caller 0xfffffff00740c6e0): pmap_enter_options_internal:
pmap 0xfffffff2ede380a0 v 0xfffe5b000 is not PAGE_SIZE aligned @pmap.c:5903
```

`0xfffe5b000 & 0x3fff == 0x3000`, i.e. an interior PTE of a 16K software page:
the 0126 guard panics before `pmap_enter_pte()` reaches the ratio-4 group
write. The 0137 ring shows no panic in that boot, so the offending mapping
depends on the boot layout (it is not a fixed address).

`xnu/patches/0138-dreamlte-pmap-interior-4k.patch` (SHA-256
`5e21fc5274ef2da309996a1116708f33a2f5c9137cd118eac6d39a46b57a420c`):

- `write_pte_fast()`: an unaligned `ptep` now writes only that one 4K PTE and
  returns instead of panicking; the group write would spill into the
  neighbouring software pages.
- `pmap_enter_options_internal()`: the 0126 unaligned-VA panic becomes a
  rate-limited `printf` (16 lines) with `v`, `pa`, `pmap` and
  `__builtin_return_address(0)`, tagged `A5 PMAP: interior 4K`.
- the replace-mapping path calls `pmap_remove_range()` with count 1 for an
  interior VA, so only the requested 4K entry is torn down.
- includes `<kern/misc_protos.h>` (the actual `printf` declaration; there is no
  `kern/printf.h` in xnu-8796).

Validated with `git apply --check --whitespace=error-all` on a fresh
`xnu-8796.141.3` `pmap.c` reconstructed through 0008, 0126 and 0129. `git apply`
order on the runner is lexical, so 0138 follows 0129.

- CI: run `48291880964` (commit `aea3f45`, `macos_version=13.5`,
  `kernel_config=DEVELOPMENT`, `machine_config=A5XELTE`, `macos-15-intel`);
  `kernel.development.a5xelte` 17 097 352 B, SHA-256
  `35bf64455b659bd0052824a75bdf5412c0c404883000e1e1508e99a2740ed44d`.
  `strings` confirms one `A5 PMAP: interior 4K` and no `PTE write is unaligned`.
- BOOT: `out\BOOT-dream2lte-0138-c8-1792m.img` 16 814 096 B, SHA-256
  `c03adde8bfad789ed36847cc7f8b81ccd1a8c6620963ead4ed8beb77d11a9037`
  (payload `out\payload-0138-c8-1792m.bin` 16 521 104 B, SHA-256
  `069bf95bb097fa9192501094ebcb163774670ddd8f9809f517808be4c6f01d9a`,
  cmdline `out\cmdline-0136.txt`, ADT `out\dream2lte-1792m-gpu.adt`).
- Flashed to `sda7` from TWRP (`ce10182af104088a0b`, battery 62 %):
  `flash-boot.ps1` wrote the image, the 16 818 176 B readback matched the
  SHA-256 above, `adb reboot` sent.

Next: pull `logs/sweetlog-138.txt` and read `A5 PMAP: interior 4K ... caller=`
plus the deferred 0137 `SWEET FB: rec` / `swaps mask` lines. Only then decide on
centering 1125x2436 or dropping `sweetfb_noconsole`.

### 0138 ring: black screen is the ADT canvas, not pmap (2026-12-09)

`sweetlog-138` (13 771 lines, flush #23) has **no panic** and no
`A5 PMAP: interior 4K` line: the 0138 pmap change is compiled in but the
interior mapping did not occur in this boot. The kernel reaches SpringBoard.

The display never presents:

- `SWEET FB: AppleCLCD 1440x2960 stride 5760 at 0xcc000000, default surface 1,
  presented as 1440x2960`.
- `backboardd` creates `1125x2436` BGRA (`bpr 4608`), a `1125x2436` 2-plane
  `0x62336138` surface and a `1440x2960` 2-plane surface. It never creates the
  SpringBoard icon surfaces and never sends `SwapEnd` (selector 5); only
  `SwapBegin` (selector 4) is logged.
- `|backboardd| IOServiceMatchingfailed for: AppleM2ScalerCSCDriver` repeats
  for the whole log: the compositor wants a scaler to fit 1125x2436 onto the
  1440x2960 panel.

Log comparison pins the regression to the ADT, not to the Mali driver:

| ring | canvas / ADT | backboardd surfaces | swaps |
| --- | --- | --- | --- |
| `sweetlog-boot3` (Dec 6) | 1440x2960 | 1440x2960 BGRA + icon surfaces | yes |
| `sweetlog-134` | 1440x2960 | 1440x2960 BGRA + icon surfaces | yes |
| `sweetlog-135/136/138` | 1125x2436 | 1125x2436 BGRA + 2-plane YUV | none |

`out/dream2lte-1792m-gpu.adt` (introduced with the GPU nodes in 0135) carries
`canvas-width <1125>` / `canvas-height <2436>`; the older
`out/dream2lte-1792m.adt` has `0x5a0`/`0xb90` (1440x2960). The userland reads
the canvas from the display node, so it renders 1125x2436 while the driver
with `sweetfb_native=1` reports 1440x2960. The touch driver already implements
both layouts (`s8fts_report`: native = full panel, otherwise 1125x2436
centered with a 157/262 px border).

Test: `out/BOOT-dream2lte-0138b-c8-1792m.img` (same 0138 kernel, payload
cmdline without `sweetfb_native`, 498 B, SHA-256
`0130e2949d8e57a81761ac8a0714c4191bdb9b28db6d81398a1eb5d95324fae7`), flashed
to `sda7` and read back. This asks for the centered 1125x2436 mode; the ring
`logs/sweetlog-138b.txt` will show whether `SwapEnd` returns.

### 0138b ring: the centred 1125x2436 mode presents (2026-12-09)

`logs/sweetlog-138b.txt` (3 880 lines, flush #82, battery 55 %) is the
confirmation the 0138 ring was missing:

- `SWEET FB: AppleCLCD 1440x2960 stride 5760 at 0xcc000000, default surface 1,
  presented as 1125x2436` - without `sweetfb_native` the driver reports the
  iPhone X canvas.
- `backboardd` creates `1125x2436` BGRA `bpr 4608` surfaces (ids 2 and 3) and
  sends `SwapEnd` (selector 5); `SWEET FB` copies records 1-5.
- no `AppleM2ScalerCSCDriver` loop, no panic, no `A5 PMAP: interior 4K`;
  touch events (`S8 TOUCH` / `SWEET HID`) and SpringBoard sampling continue.

So the 0138 black screen was exactly the `sweetfb_native=1` cmdline making the
driver report 1440x2960 while the ADT canvas is 1125x2436.  The centred mode
is the correct one and needs no scaler.

`xnu/patches/0139-dreamlte-fb-center.patch` (commit `0f97c55`, SHA-256
`56608867acae0986e33139aef5d7e4dbebaed06a3cde0a832fd466756ca6af77`): DREAMLTE always reports 1125x2436 and centres it (157/262 px), drops
`sweetfb_native`; mutes the console unconditionally (drops
`a5fb_noconsole`/`sweetfb_noconsole`); copies only single-plane `bpe==4`
surfaces so the two-plane `0x62336138` YUV layers cannot overwrite the
desktop as BGRA; logs the offsets once.  `out\cmdline-0139.txt` is 481 B with
`sweetfb_hz=30`, `vm_compression_limit=1048576`, `dreamgpu=1`, no console or
native keys.

### 0139: permanent centred canvas, console mute (2026-12-09)

`xnu/patches/0139-dreamlte-fb-center.patch` (SHA-256
`56608867acae0986e33139aef5d7e4dbebaed06a3cde0a832fd466756ca6af77`, commit
`1f2401e`): for DREAMLTE the driver always reports the iPhone X 1125x2436
canvas and centres it at 157,262 on the 1440x2960 panel, logs that once; the
console is muted unconditionally at handoff (both `a5fb_noconsole` and
`sweetfb_noconsole` are gone); `present()` copies only single-plane `bpe==4`
surfaces, so the two-plane `0x62336138` YUV layers cannot overwrite the
desktop as BGRA.

The first 0139 CI run (kernel `5c0b0a68...b11f44a`, run `48300837968`) did
**not** contain the change: the patch used `a/xnu/iokit/...` paths while this
pipeline applies patches from the xnu root, so `git apply` skipped it
silently and the build succeeded with the old source.  The patch now uses
`a/iokit/...`; the build tree of the accepted run shows the 0139 hunks.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48303444810/kernel.development.a5xelte` | 17 097 352 B | `69c3977aeac58d8eec9da9369c79d216bd2bd980f781575613adabfd5933d44f` |
| `out/cmdline-0139.txt` | 481 B | `35e7f3a661fcafb2a3599323cd6c7390242e7a4ff88c537077fa5aafddf349f7` |
| `out/payload-0139-c8-1792m.bin` | 16 521 104 B | `48f73e309d93e90ee5ae887e585df1acd07eb12075b6daccea4432dd129bc455` |
| `out/BOOT-dream2lte-0139-c8-1792m.img` | 16 814 096 B | `fcd5f4335b7c080cd20bf8614e568f1266cc3b205f766d055d2139aa83e26604` |

The kernel contains `canvas %ux%u centred` and `A5 PMAP: interior 4K`, and no
longer parses `sweetfb_native` in `SweetFramebuffer.cpp` (the touch driver and
SweetHID still parse it, which is correct: absent means the centred mapping).
`payload` cmdline reads back 481 B with no `sweetfb_native`/`noconsole` and
with `dreamgpu=1`, `sweetfb_hz=30`, `vm_compression_limit=1048576`.

Flashed to `sda7` from TWRP (battery 55 %): the 16 818 176 B readback matched
the SHA-256 above, `adb reboot` sent.  The next ring is `sweetlog-139`.

### 0139 ring: boots to the Setup assistant (2026-12-09)

`logs/sweetlog-139.txt` (3 118 lines, flush #38, battery 53 %) shows the 0139
kernel works end to end:

- `SWEET FB: canvas 1125x2436 centred at 157,262 on the 1440x2960 panel`
  (line 80) and one `A5 PMAP: interior 4K ...` line (line 67), decoded as a
  normal `pmap_enter_options_addr` call handled by 0138.
- `SWEET GPU: GPU_ID 0x60a00001 = Mali-G71 (Bifrost gen1)`, L2/tiler/MMU
  registers read, `probe complete (user client ready)`.
- backboardd creates and swaps 1125x2436 BGRA surfaces (ids 2, 3) and
  `SwapEnd` returns; touch events reach HID; userland runs.

The earlier reading of this ring ("SpringBoard stalls before its first
surface") was **wrong**. There are zero `SWEET SURF: SpringBoard create`
lines because SpringBoard does not run before the Setup assistant is
finished: Setup.app owns the display and draws hello в†’ "Apps & Data". The
phone reached that screen, so the desktop path is alive; the 0-SpringBoard
counter is the expected state, not a stall. `sweetlog-136` (the old
reference with 21 SpringBoard surfaces) was taken *after* setup had been
completed on the earlier USERDATA.

The next step is to finish Setup offline: set `SetupDone` and
`SetupFinishedAllSteps` in
`/var/mobile/Library/Preferences/com.apple.purplebuddy.plist`,
then SpringBoard should draw the desktop.

### 0141: native 1440x2960 panel + Setup finished offline (2026-12-11)

0139 hard-coded the iPhone X canvas for DREAMLTE, so an ADT canvas of
1440x2960 alone would mismatch `GetDisplaySize` and letterbox (or stall).
`xnu/patches/0141-dreamlte-native-panel.patch` (2 228 B, SHA-256
`EB35E1943790B8465BA84CC79FABF2760232C38F459E6694C4001902B2B53969`)
parses `sweetfb_native` again for DREAMLTE: without it the centred
1125x2436 canvas stays the default; with it the driver reports the real
1440x2960 panel, `fOffX = fOffY = 0`, and the compositor layers are copied
1:1.  The touch driver (0124) reads the same argument and switches to its
native mapping, which normalises the whole panel into the 0..1080 x
0..1920 HID range, so touch follows the full screen with no userspace
offset.

ADT and cmdline are rebuilt to match:

| file | size | SHA-256 |
| --- | --- | --- |
| `out/dream2lte-1792m-gpu-native.adt` | 12 616 B | `BC3AA7FD4B1AF5624BB0524CC4A8BA5A656D323D494CF570FE10ADA6D9DF15D8` |
| `out/cmdline-0141.txt` | 498 B | `3AED32F4524A88F6D62EA29EB4257FF8F73AF2120784B17063320FA751725DC2` |

The ADT is the 1792 MiB dream2lte GPU tree with `canvas-width/height` =
1440/2960; the cmdline is cmdline-0139 plus `sweetfb_native=1` (still
`dreamgpu=1`, `sweetfb_hz=30`, `vm_compression_limit=1048576`).

Setup is skipped offline.  `tools/dreamlte/install-s8bench.ps1 -SetupDone`
(no app or CLI staged) mounts the HFS+ image in the helper VM, fsck's it
clean, and rewrites
`/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist`
with `SetupDone = true` and `SetupFinishedAllSteps = true`, preserving the
existing binary-plist format and `mobile:mobile` ownership; post-edit fsck
was clean.  The manifest diff against the already-flashed image is three
32 MiB chunks (0, 215, 388; SHA-256 `456ad134...`, `fdb7faa2...`,
`4c42c78c...`).  The phone's pre-flash chunks are backed up under
`E:\hakios\rollback\chunk-{0,215,388}.bin`; the three chunks were written
to `sda28` and the readback SHA-256 matched the image.

Kernel build: `xnu` run `48737821517` (`macos-15-intel`, head `512bd41`)
succeeded; its log shows `Applying patch .../0141-dreamlte-native-panel.patch`
right after 0139 with no skip warning.

| file | size | SHA-256 |
| --- | --- | --- |
| `out/ci-xnu-48737821517/kernel.development.a5xelte` | 17 097 352 B | `48BAEA87160C66EA681C538A12770CB82131F8A60FE2AB39120E009743C45E86` |
| `out/payload-0141-c8-1792m.bin` | 16 521 168 B | `919F3CEEA5EDA30361670352C0A8059CDA7CA0C9A3616AF2B2EAE5C1CB05270E` |
| `out/BOOT-dream2lte-0141-c8-1792m.img` | 16 814 096 B | `B680D0130079BDD85CCE23C324FD7A79CE80D9133E6100B684D35880F977EBAD` |

The payload contains the 498 B cmdline (`sweetfb_native=1`).  BOOT was
flashed to `sda7` from TWRP (battery 99 %) and the readback matched
`B680D013...`; the phone was rebooted to iOS.

First 0141 boot: the Setup assistant no longer appears and SpringBoard's
desktop comes up.  The user reports that the image now fills the whole
1440x2960 panel (no centred 1125x2436 frame, no letterbox) and that the
desktop is usable.  This is a visual confirmation; the kernel ring has not
been pulled yet (the phone is in iOS, where adb is not available, so the
log pull still needs a manual boot to TWRP).  The 8-core/1792 MiB build
from 0139 is unchanged; 0141 only changes the reported logical panel.

GPU note: `dreamgpu` still probes the Mali-G71 from NewTerm, but Minecraft
1.1.5 (installed in `/Applications`) exits at launch.  That is expected:
the kernel has no OpenGL ES/Metal driver for Bifrost, so any app that
creates a GL/Metal context fails before it can draw.  The "smoother in
some places, unchanged or worse in others" feel is consistent with the CPU
compositor copying 1440x2960 frames while `dreamgpu` only touches registers
and descriptors, not the render path.



## 2026-12-11 - dreamgpu safety, 0142 scanout probe

`dreamgpu selftest` froze the phone (no display, no adb, forced power
cycle only).  The reset step is out of `selftest`; `dreamgpu reset` now
refuses to run without `--force` and prints why.  The other steps
(info, status, map, cmdpage, job prepare) are unchanged.

For the zero-copy display work, patch `0142-dreamlte-scanout-probe.patch`
adds a read-only log at `AppleCLCD::start`: DECON `0x12860000` (0x00,
0x60, 0x70, window controls 0..5) and all six IDMA blocks
(`0x128b1000 + n*0x1000`, `n = 5` at `0x128b7000`): `ENABLE`,
`IN_CON`, `SRC_SIZE`, `SRC_OFFSET`, `IMG_SIZE`, `BLOCK_SIZE`,
`IN_BASE_ADDR_Y`, with `SCAN` marked when `IN_BASE_ADDR_Y` equals the
loader's framebuffer address.  It changes no registers.

Register facts from the upstream LineageOS 19.1 DPU sources:

- there is no pitch register: the DMA row stride is `SRC_SIZE.width * 4`
  for RGBA8888, so scanning a 5888-byte compositor surface means
  `SRC_SIZE.width = 1472`, `IMG_SIZE.width = 1440`, `SRC_OFFSET = 0`
  (`src.w` is the visible image, `src.f_w` the buffer width);
- `IDMA_ENABLE` bit 4 is `SFR_UPDATE_FORCE`; leaving it set across frames
  is what produced the boot-29 artefacts, so the flip path must use the
  DECON shadow update (`0x60`) instead.

### 0142 probe result (first 0142 boot)

Kernel `48782393845` (dispatch, `macos-15-intel`, 13 min) built cleanly
and the kernel contains the probe strings.  BOOT
`out/BOOT-dream2lte-0142-c8-1792m.img` 16 816 144 B `7E59B843...7F9D`
(payload `3BFD5371...97E6`) was written to `sda7` and read back exact.
`logs/sweetlog-0142.txt` (5932 lines, flush #43) has the probe at
AppleCLCD start:

```
SWEET FB: scanout probe panel 0xcc000000 1440x2960 rb 5760 decon 0x113 0x0 0x1281
SWEET FB: win 0..4 ctl 0x00000300 ctl1 0
SWEET FB: win 5 ctl 0x00000102 ctl1 0
SWEET FB: idma 0 en 0x4 in 0x2000000 src 0xb9005a0 off 0x0 img 0xb9005a0 blk 0x0 y 0xcc000000 SCAN
```

So the loader/ABL scans out **IDMA0** (`0x128b1000`) straight from the
panel buffer at `0xcc000000`: `SRC_SIZE = IMG_SIZE = 2960<<16 | 1440`,
`SRC_OFFSET 0`, base 0xcc000000.  The other five IDMA blocks are zero.
`decon 0x0 = 0x113`, `0x60 = 0` (no pending shadow update), `0x70 =
0x1281`.  Steady state from the same log: one full-screen layer,
`1440x2960 fmt 0x42475241 bpe 4 bpr 5888 planes 0`, alternating ids 2/3
(double buffering), so this is the only layer zero-copy has to handle.

Design facts for 0143 (Mali/DPU sources + boot-29 test):

- no pitch register: stride = `SRC_SIZE.width*4`; a 5888-byte surface
  needs `SRC_SIZE.width = 1472` with `IMG_SIZE.width = 1440` and
  `SRC_OFFSET = 0` (`src.f_w` vs `src.w` in the Samsung driver);
- base write + `SHADOW_REG_UPDATE_REQ = GLOBAL|0x3f` is the tested
  latch path (boot 29 moved the picture and restored it); never set
  `IDMA_ENABLE` bit 4 (`SFR_UPDATE_FORCE`) - that caused the artifacts;
- surfaces come from `IOBufferMemoryDescriptor::inTaskWithOptions`
  without `kIOMemoryPhysicallyContiguous`, so the fast path must check
  `getPhysicalSegment` and fall back to the copy when the range spans
  segments; `CleanPoC_DcacheRegion` (arm64 `caches_asm.s`) cleans the
  surface before IDMA reads it.

Open risk: only two compositor buffers alternate, and `SwapWait`
(selector 6) is a no-op, so a flipped surface can be rendered again
while the panel still scans it.  Plan: gate the flip behind
`sweetfb_idma=1`, log contiguity, then check tearing on the device and,
if needed, make `SwapWait` block until the flip has latched.

The new `dreamgpu` (`build-gputool` 48779875867, artifact
16520890139) is `out/gputool-16520890139/dreamgpu` 89 968 B arm64
`6326B1F4...1F84`; it is the no-reset build.

## 2026-12-11 - 0143: measure the copy, not the wait

Before touching IDMA, two questions were open.  0134 reported `15810
us/frame 1028 MB/s`, but `present()` starts its timer *before*
`sweet_fb_wait_frame_done()`, so that number includes up to a 16.7 ms
vsync wait, not just the 17 MB copy.  And the compositor surfaces are
`IOBufferMemoryDescriptor` allocations in the kernel bank at
`0x880000000` (the 0142 loader log shows UFS DMA at `0x883c40000`),
while the DECON IDMA base register is 32-bit - a direct flip only
works if a surface lands below 4 GiB and is physically contiguous.

Patch `0143-dreamlte-copy-timing.patch` answers both without changing
behaviour:

- `present()` now times the frame-done wait and the copy separately and
  prints `perf N frames M MB copy X us wait Y us Z MB/s` every 300
  frames;
- for a single full-screen 4-byte layer, once per surface id it logs
  `idma cand id N WxH bpr P phys 0x... seg S need N low4g 0/1`, computed
  with `getPhysicalSegment`, so we learn the real address and whether
  the frame is contiguous and below 4 GiB.

No registers are written; the picture path is identical to 0141/0142.
The result decides the next step: a flip if surfaces are low and
contiguous, a faster copy if the copy itself is the bottleneck, and the
sysmmu/low-buffer question if the addresses are above 4 GiB.

0143 build: run `48798520172` (dispatch, `macos-15-intel`, head
`4721f67`) succeeded; kernel 17 097 568 B
`BCBC5601F0E49150E086449254101242D43628271C1E1A53FC5DF3592A961BD6`,
payload `0F45A74CBFDDD429F217385BF7875B1E94F3016A935FCA1277206DC17C718DBD`,
BOOT 16 816 144 B
`354E6B645F50A91A64C3CF731C06A57234258E39B9638E98183999A335EB0626`.
The kernel strings contain `idma cand` / `copy %llu us wait`, and BOOT
was written to `sda7` with an exact readback.  The phone sits in TWRP
until the iOS boot for the timing/address sample.

### 0143 result: the copy costs 8 ms of a 16.7 ms DECON frame

Third 0143 boot, this time with ~20 s of active swiping, produced the
first `perf` window (300 copies, `sweetfb_hz=30` -> 10 s of dirty
frames):

```
SWEET FB: idma cand id 2 1440x2960 bpr 5888 phys 0x8c2ce0000 seg 16384 need 17428352 low4g 0
SWEET FB: idma cand id 3 1440x2960 bpr 5888 phys 0x8b971c000 seg 16384 need 17428352 low4g 0
SWEET FB: perf 300 frames 4877 MB copy 7997 us wait 8468 us 2032 MB/s
```

Readings:

- the full-screen copy is **8.0 ms for 16.3 MB (2032 MB/s)**; the
  remaining 8.5 ms is the DECON frame-done wait, i.e. presents are
  scheduled on every second 60 Hz tick;
- DECON scans the panel at 60 Hz (16.67 ms period), so the copy uses
  **48 % of one scan period** and always finishes before the next fetch
  starts (`sweet_fb_wait_frame_done` + copy < 16.67 ms).  That is why
  there is no tearing with the present sync; the margin is ~2x;
- only the first measurement mattered for zero-copy and it is negative:
  both compositor surfaces are at `0x8b/0x8c...`, **above 4 GiB**, and
  `getPhysicalSegment` returns **16 KiB segments** (not contiguous).
  DECON IDMA has a 32-bit base register and no IOMMU mapping, so a
  direct flip is impossible with the current allocator.  A zero-copy
  path would need a dedicated low-bank (<4 GiB) physically contiguous
  surface pool inside SweetSurface - a separate project whose only
  visible gain is freeing 8 ms of CPU per 33 ms, not a frame-rate jump;
- the real ceiling is 60 Hz DECON with copies at 30 Hz
  (`sweetfb_hz=30`).  Since the copy fits in ~half a scan period, the
  next cheap experiment is `sweetfb_hz=60` in the cmdline (no kernel
  rebuild, same 0143 kernel/ADT): presents would then take ~16.5 ms
  per 16.67 ms tick, so it either doubles the update rate or shows
  tearing if the compositor cannot keep up.

### 0143-60hz: copy unchanged, the panel updates twice as often

Same kernel, only the cmdline changed (`sweetfb_hz=60`, 498 B, otherwise
byte-identical to 0141/0143), BOOT
`out/BOOT-dream2lte-0143-60hz-c8-1792m.img` 16 816 144 B
`CDFB5737695A080BAE9DEECB5159FEFC33E48B4A8D27772C4B0BAA99AECEC4BD`,
readback exact.  Log `logs/sweetlog-0143-60hz.txt`:

```
SWEET FB: perf 300 frames 4877 MB copy 8075 us wait 8513 us 2013 MB/s
```

The copy is the same 8.1 ms; `fFlushTicks` is 1 now, so a present runs
on every 60 Hz tick and the wait absorbs the remainder: 8.1 + 8.5 =
16.6 ms of the 16.67 ms DECON frame.  The present path therefore
self-locks to the panel scan rate instead of every second tick.  On the
device this reads as a clearly smoother UI ("стало реально плавнее")
with fewer of the old menubar artifacts, and the crash profile is
unchanged (`locationd` loop only, one expected `PosterBoard` Metal
abort).  Keep 60 Hz for now; 30 Hz remains the fallback if heat or
battery becomes an issue.

### What the S9+ iOS 16.5 project gives us (2026-12-11 research)

`danstronics/ios-s9plus-exynos` (SM-G965F, Exynos 9810, Mali-G72,
36 stars, pushed the same day) is a Scion/HakiOS fork with the same
architecture as this tree.  Its claims and the parts that matter here:

- **GLES works through Mesa/Panfrost** - "hardware-accelerated GLES on
  Mali-G72, actual GPU rendering through Mesa/Panfrost".  Its Mali
  kernel service (`core/drivers/gpu/hakios.mali.cpp`) is a rename of
  `RedwoodMali` from `oosexgang/hakios-mt6768` (Mali-G52), and it
  speaks **the panfrost DRM request interface** ("a program that opens
  it speaks the interface of Linux's panfrost DRM driver"), with
  buffers, GPU address space, job chains and an IOSurface fast path
  (requests 0x7c-0x7f).  Only `hakios.mali.c` is SoC-specific (power,
  clocks, MMU, register window).
- **Metal is WIP, not shipped**: `core/docs/metal-plan.md` and
  `core/docs/ru/metal.md` (Russian) dissect the discovery chain
  (`IOAcceleratorES` service, `MetalPluginName`/`MetalPluginClassName`,
  a bundle subclassing private `_MTLDevice`, `initWithAcceleratorPort:`),
  have an AIR->NIR shader front end (`core/tools/mesa/air/`) that
  already reaches ir3 for 321 of 456 system shader modules, and a
  `_MTLDevice` stub bundle.  The window server is kept on the OpenGL ES
  path: with Metal it stops on a missing `default.metallib`, and their
  status is "sustained 60 FPS is not established".
- **Licensing is usable**: kernel side APSL 2.0, own userland/tools MIT.

Why this helps a G71 (Exynos 8895) port: G71 and G72 are the same
Bifrost family, so Panfrost's Bifrost backend covers both; the DRM
interface the service exposes is GPU-agnostic, so the reusable parts
are the service, the Mesa 26 panfrost/darwin patches
(`panfrost-darwin.patch`, `panfrost-pack-pointer.patch`,
`mali-drmshim/`) and the AIR/Metal front end.  What cannot be copied is
the 9810 bring-up: 8895 has its own G3D power domain, clock controller
and SYSMMU, and the buffer path needs the same cache maintenance they
apply (`mali_cpu_cache.h`, `CleanPoC_DcacheRegion`) so the CPU copy can
read GPU-written surfaces.

Consequence for the roadmap: GPU Stage 3 is no longer an open research
question, it has a reference implementation; the work is a 8895
`mali.c` bring-up plus the panfrost userspace glue, and Metal for system
clients (the compositor, PosterBoard) sits behind their WIP, not behind
a finished driver.

### 2026-12-12 - port plans for GPU and Wi-Fi (`docs/port/`)

The S9+ reference was cloned for reading to
`hakios-work/refs/ios-s9plus-exynos` (15 MB) and the vendor 8895 kernel
tree was mined for the blocks we need
(`hakios-work/refs/exynos8895`: `exynos8895.dtsi`,
`exynos8895-dreamlte_common.dtsi`, the `bcmdhd4361` driver).  Two plans
were written: `docs/port/gpu.md` and `docs/port/wifi.md`, indexed by
`docs/port/README.md`.

Facts that make the ports tractable:

- the reference's Mali service speaks **Linux panfrost's DRM request
  interface**, and its GPU-generic half comes from a Mali-G52 port, so
  it is already SoC-agnostic; only the 9810 blocks change.  Our phone
  already has the hard part of the SoC side: `SweetMaliGPU.cpp` powers
  pd-g3d (`0x16480000 + 0x40e0/0x40e4`), opens the CMU_G3D gates
  (`0x13800000`) and reads `GPU_ID 0x60a00001`, `MMU_FEATURES 0x2830`,
  `JS_PRESENT 7`.  The first port should not touch PLL or vdd_g3d at
  all: S-Boot's state is enough for reset/MMU/jobs, and the reference's
  two 9810 hangs both came from raising the rail before the first read;
- Wi-Fi on both phones is a **BCM4361 over PCIe**, and Samsung's FSYS1
  block sits at the same addresses on 9810 and 8895: ELBI
  `0x116A0000`, PHY `0x116D0000`, PCS `0x116C0000`, DBI `0x11700000`,
  memory window `0x11800000`.  Only the config window
  (`0x11BFF000`), SYSREG words (`0x11421044`) and the pins differ:
  `PERST#` gpj1-2, `WLAN_REG_ON` gpj1-3, host wake gpa0-7, no
  regulator.  Firmware can come from our own VENDOR partition at run
  time, as the reference does.

Nothing was flashed.  The 60 Hz cmdline image stays on the phone as the
working state; the next device step (GPU milestone 3 or Wi-Fi
milestone 2) needs a new build first.

### 2026-12-12 - 0144: the first GPU job (reset, cores, AS0 identity, one job)

Patch `xnu/patches/0144-dreamlte-mali-first-job.patch` adds
`ExynosMaliGPU::maliSelfTest()`, run from `start()` only with
`dreamgpu=1 sweetmali=1`.  It is the reference port's step 7 transplanted
into our probe-verified 0135/0136 power path; no PLL and no `vdd_g3d`
write (the reference's two 9810 hangs both came from touching the rail
before the first register read):

1. soft reset (`GPU_CMD`, `IRQ_RESET_COMPLETED`, hard reset fallback),
   `COHERENCY_ENABLE = 31`, `L2_MMU_CONFIG` limits cleared - all as
   Linux panfrost does;
2. L2, shader cores, tiler powered on with their `PRESENT` masks and
   each `READY` waited with a 50 ms deadline;
3. address space 0 in **identity** mode (`AS_TRANSCFG = 2`, the value the
   reference proved on hardware): a GPU address is the physical one, so
   no page tables yet; `AS_MEMATTR = 0x88888888`;
4. one `WRITE_VALUE` job on slot 1 in a 16 KB `kIOMemoryPhysicallyContiguous`
   `IOBufferMemoryDescriptor`: header at +0, target at +0x800, value
   `0xc0ffee01`; the page is cleaned before the job and cleaned+invalidated
   after it (`FlushPoC_DcacheRegion`, the same `extern` declaration the
   reference uses over `osfmk/arm64/caches_asm.s`);
5. result: `JOB_INT_RAWSTAT`, `JS1+JS_STATUS`, `AS0+AS_FAULTSTATUS`, the
   job's own word and the target word are logged; `ok` = the target reads
   back `0xc0ffee01`.

Every wait is bounded, so a silent GPU costs one log line per step and
`setPower(false)` runs regardless.  Registers used (`0x13900000`, the
MMU/AS/job-slot layout, `JS_CONFIG = (3<<8)|(3<<12)|(8<<16)`) are the
same values the reference uses, and the job descriptor words are copied
word for word from its proven `run_write_job`, not invented here.

### 2026-12-12 - 0145: read-only PCIe (Wi-Fi) look, before any write

`xnu/patches/0145-dreamlte-pcie-look.patch` adds `SweetPCIe`, an
`IOResources` service (so no ADT node is needed, like the button
driver), gated behind `wifi_pcie=N`; a normal boot never maps the
blocks.  The values it prints come from Samsung's own 8895 driver
(`pci-exynos.c`, `pci-exynos.h`, `pci-exynos8895_cal.c`), which was
mined into `refs/exynos8895`:

- `PCIE_PHY_CONTROL` is PMU `+0x71C` bit 0 - **the same offset the S9+
  reference uses**, only our PMU base is `0x16480000`;
- the vendor `pcie0` node has neither `power-domains` nor `clocks`, so
  PMU, SYSREG_FSYS1 and the pin controllers are safe to read even when
  the PHY is isolated - which is exactly what level 1 does;
- level 2 adds ELBI reads (link-up `0x074`, LTSSM enable `0x02C`,
  eight LTSSM history entries) and still writes nothing;
- the pin layout is the vendor's `bank_type_off`: function 4 bits in
  CON, data 1 bit in DAT, pull 2 bits in PUD, drive 2 bits in DRV;
  gpj1 is the first bank of `pinctrl@11430000` (CLKREQ gpj1-0 func 2,
  PERST gpj1-2 func 1, WLAN_EN gpj1-3 func 1), gpa0 the first of
  `pinctrl@164B0000` (host wake gpa0-7 func 0xF).

Nothing was written and nothing was flashed; the patch is committed
locally and its build is sent to CI after the 0144 GPU build finishes.

### 2026-12-12 - 0144/0145 build, CI Deps fix, two BOOT images ready

CI run `48967044727` (dispatch, `macos-15-intel`, head `fb72f2a`)
succeeded: kernel 17 101 336 B
`479BAF0D46C1A48C757426A0B30F84DB6E2D5F15EC74C9297AC8AFCEABC228BF`
(+3 768 B over 0143).  Both new drivers are in the binary: the strings
`SWEET PCIE: level`, `SWEET PCIE: gpj1`, `SWEET PCIE: idle` and
`SWEET GPU: mali self-test` are all present, so the `DREAMLTE` blocks
compiled and `maliSelfTest()`/`SweetPCIe` linked.

The first attempt of the day (run `48961336015`) sat in the `Deps` step
for over an hour: `brew install jq gum bash cmake ninja` with Homebrew's
auto-update on a slow API (the same step took 19 s on 11 December).
The step now sets `HOMEBREW_NO_AUTO_UPDATE=1`/`NO_INSTALL_CLEANUP`, skips
packages that are already installed, turns a failed jq/gum into a
warning, and has `timeout-minutes: 20`.  With that the step took 6 min
and the build 15 min.

Two BOOT images built locally from that kernel and the 60 Hz cmdline:

| image | cmdline additions | size | SHA-256 |
| --- | --- | --- | --- |
| `out/BOOT-dream2lte-0145-wifi-c8-1792m.img` | `wifi_pcie=1` | 16 818 192 | `4563B439197B1D7AD9186934AF42E5667E6B3596BDD2CECBA2A2B5FA45C2E3C2` |
| `out/BOOT-dream2lte-0145-gpujob-c8-1792m.img` | `wifi_pcie=1 sweetmali=1` | 16 818 192 | `18781C1705B4625DEE76A684DE0DCD7B7A75D6A6FA0AF78465B5C3AAACB6BC0D` |

Both still carry `dreamgpu=1 sweetfb_native=1 sweetfb_hz=60`, and both
cmdlines were verified inside the images at offset 64059.

The first is the safe boot (PCIe read plus the proven GPU probe, no GPU
job).  The second adds `sweetmali=1`; if it works it reports the first
GPU job in the same boot, and if the job hangs the PCIe lines, which
`SweetPCIe` logs earlier, are still in the buffer.

Nothing was flashed.  `0139`, `0143-30hz` and `0143-60hz` remain the
rollbacks.

### 2026-12-12 - 0146: the vendor's PCIe power-on and link training, one level

`xnu/patches/0146-dreamlte-pcie-link.patch` extends `SweetPCIe` with
`wifi_pcie=3`, the first code that writes the 8895 PCIe block.  The
order is Samsung's own (`exynos_pcie_poweron` -> `_establish_link` ->
`_assert_phy_reset` -> `pci-exynos8895_cal.c:exynos_pcie_phy_config`),
with every register and value taken from the vendor source, not from
the 9810 reference (whose tables are Gen2):

- pins exactly as `pcie0_clkreq`, `pcie0_perst`, `cfg_wlanen` and
  `wlan_host_wake` describe them; PERST# stays low until the core's
  soft reset, WLAN_EN goes high 100 ms before the PHY is touched;
- PMU `0x610` bit 5 and `0x71C` bit 0, the power-down clear at
  `phy+0x80`/`phy+0x29C`, the history buffer, soft reset (`ELBI
  0x1D0`), PERST# high + 20 ms, `ELBI 0xF4/0x1B8/0x2C8`;
- the 8895 `phy_config`: SYSREG `+0x44`/`+0x50`, MAC/PMA/PCS resets
  in the vendor order, 48 common + 156 transceiver words twice around
  the second reset pair, PCS `0xF8/0x100/0x104/0x0C`;
- `dw_pcie_setup_rc()` + `exynos_pcie_setup_rc()` for x1 at 2.5 GT/s,
  Samsung vendor/device IDs, class 0604, LNKCAP, LNKCTL2 target Gen1,
  and the `SYSREG+0xC` lane-0/bifurcation bits;
- LTSSM enabled, the link polled every 10 us for 20 ms
  (`MAX_TIMEOUT`); the DBI is guarded with PCS `+0xEC` bit 3 while
  there is no link, as the vendor does; a failure puts PERST# low,
  the LTSSM off and WLAN_EN low, then prints all 32 LTSSM states.

Levels 1 and 2 still write nothing.  It is built but not flashed; the
kernel and a `wifi_pcie=3` BOOT image are prepared when the phone
comes back.

### 2026-12-12 - 0146 build green, four PCIe test images on one kernel

CI run `48970117275` (push, `macos-15`, head `012e491`) succeeded in
about nine minutes with the fixed `Deps` step: 6 min Deps, 6 min Build.
Kernel 17 118 184 B
`2E42CE88AAC9E1E4274499655DCBC35B6F1655C2708A95F6E8FADB11F6726092`
(+16 848 B over 0145).  The level-3 code is in the binary: the strings
`SWEET PCIE: 3: the pins`, `SWEET PCIE: 3: LINK UP` and
`SWEET PCIE: 3: NO LINK` are present.

Four BOOT images were built from that one kernel, 16 836 624 B each
(the payload grew by 16 848 B, so the 0145 images are not interchangeable
with this kernel):

| image | cmdline addition | SHA-256 |
| --- | --- | --- |
| `out/BOOT-dream2lte-0146-wifi1-c8-1792m.img` | `wifi_pcie=1` | `FD45CB94...915A11` |
| `out/BOOT-dream2lte-0146-wifi2-c8-1792m.img` | `wifi_pcie=2` | `21646750...A8C67B` |
| `out/BOOT-dream2lte-0146-wifi3-c8-1792m.img` | `wifi_pcie=3` | `E094F780...C9F500` |
| `out/BOOT-dream2lte-0146-wifi3-sweetmali-c8-1792m.img` | `wifi_pcie=3 sweetmali=1` | `DEBA9812...9E6A61` |

All four still carry `dreamgpu=1 sweetfb_native=1 sweetfb_hz=60`; the
cmdline of every one was checked inside the image (offset 64059).
The first three are the incremental Wi-Fi test: read-only, read ELBI,
then the vendor power-on and link training.  The fourth pairs the link
with the first GPU job and should only be used once both halves have
been seen working on their own.

Nothing was flashed; `0139` and the two `0143` images remain the
rollbacks and `0143-60hz` is still what the phone boots today.

### 2026-12-12 - first PCIe power-on on the phone: the link is up (x1, Gen1)

TWRP test of `out/BOOT-dream2lte-0146-wifi1-...img` (log
`logs/sweetlog-0146-wifi1.txt`, 4412 lines, boot reached SpringBoard,
touch worked).  Three things came out of it.

**1. The boot argument carried a newline.**  The cmdline files were
written with `"wifi_pcie=1`n"` and `-NoNewline`, which leaves the
literal 0x0A in the string: the image had `wifi_pcie=1\n`, and
`PE_parse_boot_argn` put the raw bytes into the int, `0x0A31` = 2609.
So the "level 1" image actually ran level 3.  `cmdline-0143-60hz.txt`
had no trailing byte, which is why earlier images were unaffected.
All `out/cmdline-0146-*.txt` are now trimmed and all four images were
rebuilt from the same kernel; their cmdline ends in NUL, verified at
offset 64059.

| rebuilt image | SHA-256 |
| --- | --- |
| `BOOT-dream2lte-0146-wifi1-c8-1792m.img` | `01BE8604...493121` |
| `BOOT-dream2lte-0146-wifi2-c8-1792m.img` | `21EA10E5...FF330D` |
| `BOOT-dream2lte-0146-wifi3-c8-1792m.img` | `2D5F201C...0BCFBBC` |
| `BOOT-dream2lte-0146-wifi3-sweetmali-c8-1792m.img` | `24788EBF...2AE33F` |

**2. What S-Boot leaves.**  Before any write: PMU `0x71C` = 0 (PHY
isolated), `0x610` = 0, SYSREG `+0x44` = 2, `+0x50` = 0x5d02, all
three gpj1 pins function 0 inputs with pull 1, ELBI link-up 0, LTSSM
disabled, history check 6.  So the PCIe block is **not** powered by the
bootloader; the vendor sequence is required.

**3. The vendor sequence works.**  With level 2609 (>= 3):
pins set (CLKREQ alt-2 high pull 3 drive 3, PERST# output, WLAN_EN
high), 100 ms, PMU `0x71C` = 1, PHY PLL = 3 (locked), MAC/PHY/PCS
resets all 1, D state 4.  After `setup_rc` and LTSSM enable:
**LINK UP after 1990 us, state 0x11 (L0), Gen1 x1**.  The phone then
booted iOS normally, so nothing hung or faulted.

The `core's ID ecec144d` in that line is the root complex's own DBI ID
that we wrote, not the endpoint's: enumerating the BCM4361 needs the
iATU config window, which is the next level.

**Battery**: the boot reported 24%, 3671 mV, `external=0` (the port's
battery driver does not see the charger yet).  Charge in TWRP or with
the phone off before the next flashing session.

### 2026-12-12 - patch 0147: level 4, the endpoint through the iATU

`xnu/patches/0147-dreamlte-pcie-endpoint.patch` (`SweetPCIe.cpp`).
After a level-3 link, `wifi_pcie=4` points iATU outbound region 0 at
bus 1, device 0, function 0: type 0 configuration at `0x11BFF000`,
4 KB, target `1 << 24`, exactly as the vendor's
`exynos_pcie_prog_viewport_cfg0()` does.  It then reads only:
`0x000` vendor/device, `0x004` command/status, `0x008` class,
`0x00C` header, `0x02C` subsystem, the six BARs as the chip left them,
and the capability list with the endpoint's own link status.  Nothing
is written to the endpoint; BAR sizing is level 5.

Also in this patch: a guard for a boot argument that carried a trailing
newline.  `PE_parse_boot_argn` copies raw bytes, so `"1\n"` became
`0x0A31` = 2609 (the 0146 incident); any level above 6 is now read
back from its decimal digits, so a stray newline cannot turn a look
into a power-on.

Checked locally: the patch applies on top of 0146 with `git apply
--check`, and the applied file is byte-identical to the working copy
(SHA-256 `9D1034A3...4CC100`).  Not built or flashed yet.
**Build**: CI run `48981618440` (`macos-15`) succeeded at 13:55:31Z.
Kernel `out/ci-xnu-48981618440/kernel.development.a5xelte`, 17 118 320 B,
SHA-256 `3553A095...64E3D4`; the binary contains `SWEET PCIE: 4: the
iATU`, `a trailing newline got in` and `nothing answers at 1:00.0`.

Image `out/BOOT-dream2lte-0147-wifi4-c8-1792m.img`, 16 836 624 B,
SHA-256 `29CFB1E2...D31FE5`, payload `CA7D69EA...E53B894B`.  The
cmdline at image offset 64059 ends `wifi_pcie=4` with a NUL immediately
after the `4` (offset 64070), so the 0146 newline trap is gone.
Not flashed.
### 2026-12-12 - 0147 on the phone: the BCM4361 answers (level 4)

Flashed `out/BOOT-dream2lte-0147-wifi4-c8-1792m.img` to `sda7`
(readback `29CFB1E2...D31FE5`), booted with `wifi_pcie=4`.  iOS reached
SpringBoard again (1440x2960 surfaces, touch worked, no panic).  Log
`logs/sweetlog-0147-wifi4.txt`, ring #17, 231 812 B; PCIe lines in
`logs/sweet-pcie-0147-wifi4.txt`.

The link came up in 1960 us (L0, Gen1 x1) as before, and then:

    SWEET PCIE: 4: 1:00.0 is 14e4:441f, BCM4361 (0x441f), class 028000
        rev 03, header 00, subsystem 14e4:4361
    SWEET PCIE: 4: command/status 00100000: memory decoding off, bus
        mastering off
    SWEET PCIE: 4: BAR0: 00000004, 64-bit memory, no address yet
    SWEET PCIE: 4: BAR2: 00000004, 64-bit memory, no address yet
    SWEET PCIE: 4: cap 01 at 48, 05 at 58, 09 at 68, 10 at ac

So the endpoint behind the link is the Wi-Fi chip itself, not the root
complex: Broadcom `0x14e4`, device `0x441f`, subsystem `0x14e4:4361`,
class `0x028000` (network, other), revision 3, a normal endpoint
header.  Both BARs are 64-bit memory with no base assigned yet, as
expected after PERST#; BAR1/3/4/5 are unused.  That also confirms the
S9's BCM4361 device ID is `0x441f` on this phone.

The endpoint's own Link Status reads `0x1011` (Gen1, x1, slot clock
config) with the DLLLA bit (13) clear even though the RC is in L0 and
every config read completed: the Broadcom core leaves that bit at 0.
The proof the link works is the identity above, not that bit.

Next: level 5, size BAR0 and BAR2 (write all ones, read the mask),
place them in the 4 MB window at `0x11800000`, decoding still off.
### 2026-12-12 - patch 0148: level 5, BARs sized and placed

`xnu/patches/0148-dreamlte-pcie-bars.patch`.  `wifi_pcie=5` runs the
level-4 enumeration and then programs iATU outbound region 1 for
memory: `0x11800000` for 3 MB.  That is the DTS's 4 MB less the last
1 MB, because the config page sits at `0x11BFF000` and the vendor's
8895 `exynos_pcie_prog_viewport_mem_outbound()` subtracts `0x100000`;
the bridge's memory base/limit becomes `0x1180`/`0x11AF`.  Each memory
BAR is sized the standard way (write all ones, read the mask, restore)
and assigned in that window, aligned.  BAR0 and BAR2 are both 64-bit on
this chip, so the upper halves are probed and skipped.  Memory decoding
and bus mastering stay off, and nothing is read from the BARs.

Also here: the endpoint's link status is printed as raw bits (DLLLA,
slot clock) instead of the wrong `link down` label; the BCM4361 leaves
DLLLA at 0 even while config reads complete.

The BARs are assigned largest first, so a large BAR behind a small one
cannot lose a whole alignment.

The first CI run (48984660685) stopped on one line: `ATU_TYPE_MEM`
was used but never defined, so `#define ATU_TYPE_MEM 0` is in the
header now.  Nothing else in SweetPCIe.cpp drew a diagnostic.

Checked locally: applies on top of 0147, byte-identical result
(SHA-256 `702BFFCF...6F83F8`).
### 2026-12-12 - 0148 built: BOOT-dream2lte-0148-wifi5-c8-1792m.img

CI run 48985777190 (`45f1a75`) succeeded: kernel
`kernel.development.a5xelte`, 17 102 024 B, SHA-256
`3B1CD0DD...1926117`, LSE count 1 (as before), in
`out/ci-xnu-48985777190/`.

Image: `out/BOOT-dream2lte-0148-wifi5-c8-1792m.img`, 16 836 624 B,
SHA-256 `BD1ECAFA...1539194B`; payload 16 541 968 B,
`7E4204CB...3AFDE`.  The cmdline sits at 63560, 510 bytes, NUL at
64070, and ends `wifi_pcie=5`.

Not flashed yet: waiting for the phone to finish charging and for the
word.
### 2026-12-12 - 0148 on the phone: BAR0 placed, BAR2 is 4 MB and does not fit (level 5)

Flashed `out/BOOT-dream2lte-0148-wifi5-c8-1792m.img` to `sda7`
(readback `BD1ECAFA...1539194B`), booted with `wifi_pcie=5`.  iOS reached
SpringBoard, no panic; ring #94, 314 743 B.  Logs
`logs/sweetlog-0148-wifi5.txt`, PCIe lines in
`logs/sweet-pcie-0148-wifi5.txt`.

The link came up in 2010 us (L0, Gen1 x1) and the endpoint was the same
`14e4:441f`.  Then level 5:

    SWEET PCIE: 5: memory outbound region 1 from 11800000 over 3072 KB
    SWEET PCIE: 5: BAR2: mask ffffffff ffc00004 gives 4194304 bytes, left unplaced
    SWEET PCIE: 5: BAR0: 64-bit memory, 32 KB, at 11800000 (read back 11800004 00000000)
    SWEET PCIE: 5: command/status 00100000: memory decoding off, bus mastering off

So the two apertures are 32 KB (BAR0) and 4 MB (BAR2), both 64-bit.
BAR0 fits and reads back its new base; BAR2 cannot: the 3 MB window
(`0x11800000..0x11AFFFFF`) is too small for a 4 MB aperture, which also
needs 4 MB alignment.  Even a 4 MB window would not hold both (32 KB +
4 MB > 4 MB), and the last 1 MB of the window is the config page at
`0x11BFF000`; the vendor's iATU stops region 1 at `0x11AFFFFF` for
exactly that reason, and its region 2 maps the 64 KB at `0x11B00000`
to bus `0x11C00000`.  The device tree gives PCIe0 only the 4 MB at
`0x11800000`; `0x11C00000` onward is PCIe1 (disabled here).  So BAR2 is
left unplaced for now, which also leaves the endpoint's memory decoding
off and the bus quiet.

Next: level 6 reads the chip through BAR0 (32 KB, already placed):
memory decoding on (command bit 1), bus mastering still off, then the
PCIe2 core's registers and the backplane chip/common ID through the
CCB address/data pair.  That tells us how much TCM the 4361 really has
and whether BAR2 is needed at all or can be reached through BAR0's
window registers; only after that does BAR2 get an address.
### 2026-12-12 - 0149 on the phone: level 6 read the PCIe2 core's config, not the backplane

Flashed `out/BOOT-dream2lte-0149-wifi6-c8-1792m.img` to `sda7`
(readback `7979C65D...8ABF`), booted with `wifi_pcie=6`.  iOS reached
SpringBoard, no panic; ring #44, 282 913 B.  Logs
`logs/sweetlog-0149-wifi6.txt`, 75 PCIe lines in
`logs/sweet-pcie-0149-wifi6.txt`.

Memory decoding was taken (command 0x00100002) and the 32 KB BAR0 read
sensibly: the dump at 0x000 shows 0x00018396 0x004f113c 0x00000103 and
the mailbox registers read 0.  But the 0x120/0x124 pair that level 6
used for the backplane returned the endpoint's own configuration
space: CCB 18000000 read 441f14e4, then 08100002, 02800003, 0 - the
config words 0x00 (14e4:441f), 0x04 (command/status), 0x08 (028000
rev 03), 0x0C.  It is the PCIe2 core's config mechanism
(BRCMF_PCIE_PCIE2REG_CONFIGADDR/DATA in pcie.c, used for 0x4e0 by
brcmf_pcie_attach), not the chip's backplane: the address register
expects a config offset, and 0x18000000 decodes to offset 0.

The real backplane access is the BAR0 window register at config dword
0x80 (BRCMF_PCIE_BAR0_WINDOW): write addr & ~0xfff there, then read
BAR0 + (addr & 0xfff) (brcmf_pcie_buscore_prep_addr).  The chip's
chipcommon is at 0x18000000, eromptr at +0xFC.

Level 6 also left the BAR question open.  The vendor's own answer is in
pci-exynos8895_cal.c: quirk_brcm_header() calls BAR2 3 MB, and
quirk_brcm_enable() writes BAR0 (32 KB) to bus 0x11C00000, retrying up
to 100 times; the 64 KB outbound region 2
(dw_pcie_prog_viewport_mem_outbound_index2: CPU 0x11B00000 to bus
0x11C00000) is how the CPU reaches it.  Region 1 then belongs to BAR2
alone.

0150 is that: BAR2 at 0x11800000 (4 MB decode, 3 MB reachable), BAR0 at
0x11C00000 through the 0x11B00000 window, memory decoding on, bus
mastering off, then chipcommon through the config-0x80 window: chip id,
capabilities, the EROM pointer and its first words, and the first TCM
words through BAR2.  `xnu/patches/0150-dreamlte-pcie-chip.patch`
(commit d9644cb, CI run 61: the push run never got a macOS runner,
"The job was not acquired by Runner ... capacity constraints"; an Intel
dispatch, run 62, was cancelled the same way - CI has to be retried
when the hosted macOS pool is back).
### 2026-12-13 - 0150 built: CI #64, image ready, not flashed

The macOS hosted pool was back: dispatch run 49100869526 (#64, `main`
d0fd579) succeeded in 8.5 minutes.  Kernel
`kernel.development.a5xelte`, 17 118 616 B, SHA-256
`A7E88FB5...F35D65`, LSE count 1, in `out/ci-xnu-49100869526/`.

Image: `out/BOOT-dream2lte-0150-wifi7-c8-1792m.img`, 16 836 624 B,
SHA-256 `BCD605F2...D987`; payload 16 542 176 B,
`64CFB7FA...DB82A`.  The cmdline is 510 bytes at 63560, NUL at 64070,
ends `wifi_pcie=7` (checked byte for byte).

Not flashed: waiting for the word.  Level 7 moves BAR0 to bus
0x11C00000, gives BAR2 the whole 0x11800000 window, turns memory
decoding on (bus mastering off), and reads chipcommon (chip id,
capabilities, EROM) and the first TCM words through the config-0x80
window.
### 2026-12-13 - 0150 on the phone: level 7 read the chip (BCM4361 rev 3)

Flashed `out/BOOT-dream2lte-0150-wifi7-c8-1792m.img` to `sda7`
(readback `BCD605F2...D987`) and booted with `wifi_pcie=7`.  iOS
reached SpringBoard; the log ends with the SpringBoard surface and a
`locationd` crash (the usual one), no panic, no PCIe error.  Logs
`logs/sweetlog-0150-wifi7.txt`, 67 PCIe lines in
`logs/sweet-pcie-0150-wifi7.txt`.

What the hardware said:

- BAR2 4 MB decode at 0x11800000, 3 MB reachable; BAR0 32 KB at bus
  0x11C00000 through the 64 KB region 2 (0 retries); memory decoding
  on, bus mastering off.
- The BAR0 window (config 0x80) read back as 0x18003000, the PCIe2
  config 0x4E0 as 0x00000017, and chipcommon through the window:
  `10034361 58400009 00000028 00000000` - chip id 0x4361, revision 3,
  package 0, AXI backplane; capabilities 0x58400009, cap ext 0x44e.
- EROM pointer 0x18111000; the first 16 words read cleanly.
- BAR2/TCM at 0x11800000 reads `b83ef000` - the window really is the
  chip's RAM.

The EROM decodes (a direct port of brcmf_chip_dmp_erom_scan() and
brcmf_chip_dmp_get_regaddr(), now `tools/dreamlte/decode-erom.py`):

```
core 0800 chipcommon    rev 3e  base 18000000  wrap 18100000
core 0812 802.11 (d11)  rev 3d  base 18001000  wrap 18101000
```

The 17th word starts component 0x83E (ARM CR4); the 16-word dump ends
right there, so the CR4, PCIe2, PHY and PMU cores are still unread.
0151 only widens the dump to 128 words (512 bytes, the whole list) and
keeps the cmdline at `wifi_pcie=7`; the core bases then come from the
same decoder, and the CR4's CAP/BANKIDX/BANKINFO registers give the TCM
size for the firmware download.

Phone state after the log pull: TWRP, 34%, discharging - left off/in
recovery until it is on a charger.
### 2026-12-13 - 0151 built: CI #65, whole-EROM dump, not flashed

Push run 49105631715 (#65, `main` 0a2a95b) succeeded in 9 minutes;
the job log shows `Applying patch: .../0151-dreamlte-pcie-erom.patch`
(only the five known dxb upstream patches were skipped).  Kernel 17 118
616 B, SHA-256 `272D46E3...9D607`, LSE count 1, in
`out/ci-xnu-49105631715/`.

Image: `out/BOOT-dream2lte-0151-wifi7-c8-1792m.img`, 16 836 624 B,
SHA-256 `B8D60D1E...9E0B25`; payload `33492241...4DE88`.  Same
510-byte cmdline at 63560, NUL at 64070, ends `wifi_pcie=7` (checked
byte for byte).

Not flashed: the phone sat in TWRP at 34%, discharging, so it waits for
a charger.  0151 changes nothing but the dump length: the EROM is read
as 128 words instead of 16, so the ARM CR4 and the rest of the core
list come back in the same boot.
### 2026-12-13 - 0151 on the phone: the whole core list (128 words)

Flashed `out/BOOT-dream2lte-0151-wifi7-c8-1792m.img` to `sda7`
(readback `B8D60D1E...9E0B25`) and booted with `wifi_pcie=7`.  iOS
reached SpringBoard, no panic (`exec DumpPanic` in the log is the
daemon, not a panic).  Logs `logs/sweetlog-0151-wifi7.txt`, 95 PCIe
lines in `logs/sweet-pcie-0151-wifi7.txt`.

`tools/dreamlte/decode-erom.py` on the 128 words gives the map:

```
0800 chipcommon  rev 3e  base 18000000  wrap 18100000
0812 802.11 (d11) rev 3d base 18001000  wrap 18101000
083e ARM CR4     rev 0d  base 18002000  wrap 18102000
083c PCIe2       rev 17  base 18003000  wrap 18103000
0812 802.11 #2   rev 3d  base 18004000  wrap 18104000
0829 SDIO dev    rev 17  base 18005000  wrap 18105000
0840 GCI         rev 0c  base 18010000
0827 PMU         rev 21  base 18012000
083b PHY AC      rev 28  wrap 18114000
```

The 0x841/0x84a components at 0x18013000..0x1801C000 have no master
or slave ports and are skipped by brcmfmac; the tail (after word 128)
has ARM-designer components (0x240, 0x135, 0x367/0x366, 0x301, 0xFFF)
with wrappers at 0x1810C000/0x18112000/0x18113000/0x18200000.  The
EROM therefore does not end inside the 512 bytes - the next dump should
be 1 KB.

Two d11 cores (0x18001000 and 0x18004000) and the SDIO core 0x829 are
what the EROM says; brcmfmac's d11 unit 0 is the first one.

The vendor STA firmware starts with `70 F1 3E B8` (0xB83EF170, ARM
code); the TCM's first word is 0xB83EF000 - close, but not the same
image start.  0152 should read the CR4 CAP/BANKIDX/BANKINFO pair to get
the real TCM size, and TCM at BAR2+0x180000 (the 43602's rambase) to
see whether the firmware image lives there.
### 2026-12-13 - 0152 built: level 8 (CR4 TCM size), not flashed

CI push run 49109111445 (#66, `main` 5f41ea7) succeeded in 9.5
minutes; the log shows `Applying patch: .../0152-dreamlte-pcie-tcm.patch`.
Kernel 17 118 656 B, SHA-256 `59134A35...E4A6AA`, LSE count 1, in
`out/ci-xnu-49109111445/`.

Image: `out/BOOT-dream2lte-0152-wifi8-c8-1792m.img`, 16 836 624 B,
SHA-256 `49B73070...FDA15C`; payload `6D8D80E2...9EEFAA`.  The cmdline
is 510 bytes at 63560, NUL at 64070, ends `wifi_pcie=8` (checked byte
for byte); the boot-arg guard now lets level 8 through (`> 8` instead
of `> 7`).

0152 maps the whole reachable 3 MB of BAR2 instead of 4 KB, dumps 256
EROM words (1 KB) instead of 128, and then:

- reads the ARM CR4 at 0x18002000: CAP, then BANKIDX/BANKINFO for each
  of its TCM banks, the way brcmf_chip_tcm_ramsize() does, and sums the
  bank sizes (guarded: CAP must be plausible, at most 16 banks);
- prints the firmware offset 0x180000 and reads TCM at 0x0, 0x100,
  0x180000 and 0x180100, but only if the measured TCM size is between
  4 KB and 4 MB (so an unreadable CR4 cannot make the host read past
  the RAM and abort).

If the CR4 is halted and its registers answer, the boot log will say how
much TCM the 4361 really has, which is what the firmware download needs.

Not flashed: phone was powered off at 32% after the 0151 test.  Flash
after charging, boot with wifi_pcie=8.
### 2026-12-13 - 0152 on the phone: the EROM ends, the TCM is 1344 KB

Flashed `out/BOOT-dream2lte-0152-wifi8-c8-1792m.img` to `sda7`
(readback `49B73070...FDA15C`, matches) and booted with `wifi_pcie=8`.
iOS reached SpringBoard, no panic.  Logs `logs/sweetlog-0152-wifi8.txt`,
144 PCIe lines in `logs/sweet-pcie-0152-wifi8.txt`.

The full core list (256 words) now ends properly, `0x0000000f` is the
EOT word at `0x18111210`, so the EROM is 0x214 bytes:

```
0800 chipcommon  rev 3e  base 18000000  wrap 18100000
0812 802.11 (d11) rev 3d base 18001000  wrap 18101000
083e ARM CR4      rev 0d  base 18002000  wrap 18102000
083c PCIe2        rev 17  base 18003000  wrap 18103000
0812 802.11 #2    rev 3d  base 18004000  wrap 18104000
0829 SDIO dev     rev 17  base 18005000  wrap 18105000
0840 GCI          rev 0c  base 18010000
0827 PMU          rev 21  base 18012000
083b PHY AC       rev 28  wrap 18114000
0240 (ARM DAP)           wrap 1810c000
0135 (ARM)               wrap 18112000
0135 (ARM)               wrap 18113000
0fff (end marker)  base 1810e000  wrap 1810d000
13 cores, EOT
```

The ARM CR4 answers: `CAP 00011a85` = 5 A banks + 8 B banks,
13 banks, sizes `00108c0f` (128 KB) and `00088c07` (64 KB),
total **1376256 bytes = 1344 KB**.

That immediately kills the 43602 guess: 1344 KB = `0x150000`, so
`0x180000` is not a size and `brcmf_chip_tcm_rambase()` would not
accept it as an offset inside the SRAM.  Upstream Linux has no 4361
case at all - it returns `INVALID_RAMBASE`.  The 0x180000 value for
43602/4371 is a backplane address (where the ARM sees its TCM), not
the SRAM size, so the same address may still be right for the 4361;
0152 checked `at + 0x10 <= tcm` as if it were an offset, so the
`0x180000` words were skipped.  That check was wrong.

What the log does show: BAR2 word 0 is `b83ef000`, and byte 0x100 is
real ARM code (`3800f9af f06fbf18 b00f0000 8ff0e8bd`).  The vendor STA
firmware starts with `70 f1 3e b8` = `0xB83EF170`, which is
`0xB83EF000 + 0x170` - close, but not the same word, so the SRAM is
not holding the vendor image at offset 0 as-is (or something else
already wrote it).

### 0153 plan

- read the TCM at `BAR2 + 0x180000`, `+0x180010`, `+0x181000`,
  `+0x1C0000`, `+0x200000` with the guard changed to the 3 MB aperture,
  not to the measured SRAM size;
- scan BAR2 (3 MB) for the little-endian word `0xB83EF170` (the STA
  firmware's first word) and for the u32 pair at its start, printing
  every hit; that settles where the firmware image lives;
- read the ARM CR4 reset vector / boot address if it is exposed
  (`0x18002000 + 0x00`), and the chipcommon `0x0C` (reset vector);
- still no writes: level 9 is read-only like 7 and 8.

Only after the image location and the CR4 boot address are known does
level 10 do a firmware download (halt CR4, write TCM, release, poll
the shared-RAM handshake).
### 2026-12-13 - 0153 built: level 9 finds the firmware in the TCM window

CI push run 49116125784 (#67, `main` 4a4b862) succeeded in 10 minutes;
the log shows `Applying patch: .../0153-dreamlte-pcie-tcm-scan.patch`.
Kernel 17 118 712 B, SHA-256 `13FA271E...F159CC2E`, LSE count 1, in
`out/ci-xnu-49116125784/`.

Image: `out/BOOT-dream2lte-0153-wifi9-c8-1792m.img`, 16 836 624 B,
SHA-256 `18CA7DF7...4C031C0`; payload `D437A057...86124D00`.  Cmdline
510 bytes at 63560, NUL at 64070, ends `wifi_pcie=9` (byte-checked);
the boot-arg guard is now `> 9`.

What 0153 does (all read-only, level 9 also re-runs the 0152 CR4 block):

- the 0152 guard is fixed: the TCM window is BAR2, whose reachable size
  is 3 MB (`PCIE_MEM_SIZE`), not the 1344 KB the CR4 reports, so the
  words at `0x180000` are finally read instead of skipped;
- reads eight spots: `0x0`, `0x100`, `0x1000`, `0x180000`,
  `0x180100`, `0x181000`, `0x190000`, `0x2C0000`;
- searches the whole 3 MB window for `0xB83EF170` (the first word of
  `bcmdhd_sta.bin_b0`, bytes `70 f1 3e b8`), stops after four hits, and
  prints each hit with the next three words.  This settles where the
  vendor firmware image lives and whether the CR4's TCM is at
  `0x180000` at all.

The scan is 786 432 MMIO reads, so the boot will pause for a moment at
level 9; that is expected.

Not flashed.  Flash after the user's word, boot with `wifi_pcie=9`.
### 2026-12-13 - 0153 on the phone: the TCM is empty, no vendor image anywhere

Flashed `out/BOOT-dream2lte-0153-wifi9-c8-1792m.img` to `sda7`
(readback `18CA7DF7...4C031C0`, matches) and booted with `wifi_pcie=9`.
iOS reached SpringBoard, no panic.  Logs `logs/sweetlog-0153-wifi9.txt`,
152 PCIe lines in `logs/sweet-pcie-0153-wifi9.txt`.

The eight spot reads and the 3 MB signature scan:

```
tcm 00000000: b83ef000 00000000 00000000 00000000
tcm 00000100: 3800f9af f06fbf18 b00f0000 8ff0e8bd   (ARM code)
tcm 00001000: 47704608 4ff0e92d 4698b095 460f4681   (Thumb-2 code)
tcm 00180000: 584a06b7 454cabdc 0c1821c3 c64b53fb   (random)
tcm 00180100: db70f31c 99dabaed 5bbce5cf bdbf4dfc
tcm 00181000: 5edf3f6f 6567facd 7ebd99cd 66348b37
tcm 00190000: 59b7521b e2815431 50261012 04054025
tcm 002c0000: ffffffff ffffffff ffffffff ffffffff
9: no firmware signature in the 3 MB window
```

Conclusions:

- BAR2's low 1344 KB is real code, but it is **not** `bcmdhd_sta.bin_b0`
  (that file's `0x100` is `dd ff 19 00`, the TCM's is `3800f9af`).  The
  words at `0x180000` and above are uninitialised SRAM (random), and
  `0x2C0000` reads as all ones.
- So the vendor firmware is not resident in the TCM before the driver
  loads it.  There is nothing to find: level 10 has to download it.
- `0x180000` is therefore the plausible `rambase` for the 4361 (same as
  the 43602 family): the ARM's TCM starts there, the low 1344 KB at
  `0x0` is the chip's own boot code, not writable RAM.  This also
  explains why `ramsize - 4` lands at `0x2CFFFC`, inside the aperture.

### Level 10 plan

1. read the CR4 control (`0x18002000 + 0x00`) and halt the CPU
   (ARMCR4 `CPUHALT`) if it is not already halted;
2. write `0x5A5AA5A5` to `BAR2 + 0x180000` and to `BAR2 + 0x2CF000`,
   read both back, and only continue if the values match - that proves
   the RAM at `rambase` is writable before 850 KB are pushed into it;
3. download `bcmdhd_sta.bin_b0` (849 156 B) at `rambase`, zero
   `rambase + ramsize - 4`, put `nvram.txt` at
   `rambase + ramsize - nvram_len` (6423 B), read the shared-RAM word
   back, then start the CR4 with the image's first word (`0xB83EF170`)
   as the reset vector, the way `brcmf_pcie_download_fw_nvram()` does;
4. poll the last word for the firmware's shared-RAM address, then read
   the shared-info block (version 5..7, ring buffers).

Open question for step 3: how the 849 KB blob reaches the CI build.
Committing it is out (the firmware folder is gitignored on purpose and
these are Broadcom's binaries); options are a GitHub release asset that
the workflow downloads, or a generated patch kept out of git.  Decide
before 0154 is built.
### 2026-12-13 - 0154 built: level 10 downloads the firmware (release assets)

The two blobs now live as assets of the public release `fw-dream2lte`
(`bcmdhd_sta.bin_b0` 849 156 B, `nvram.txt_a0` 6 423 B), deliberately
outside git.  `tools/dreamlte/make-firmware-patch.py` turns them into
`dxb/patches/0155-dream2lte-wifi-blob.patch`, which adds
`iokit/Kernel/arm/SweetWiFiBlob.h` (5 240 937 B patch, 53 485 lines);
the xnu workflow downloads the assets and generates the patch before
Build.

CI push run 49122388854 (#68, `main` 7bcf3a3) succeeded; the log shows
the generator (`849156 bytes firmware, 6423 bytes NVRAM`) and
`Applying patch .../0154...` and `.../0155-dream2lte-wifi-blob.patch`.
Kernel 17 987 184 B, SHA-256 `45F0A10D...1514B8E`, LSE count 1 (the
+849 KB is the embedded firmware), in `out/ci-xnu-49122388854/`.

Image: `out/BOOT-dream2lte-0154-wifi10-c8-1792m.img`, 17 704 976 B,
SHA-256 `721FC98E...3864B3`; payload `6EF2A411...385A0B`.  Cmdline is
511 bytes (up from 510 because of the two-digit level), checked byte
for byte at 63560, NUL right after, ends `wifi_pcie=10`; guard is now
`> 10`.

Level 10 is the first write to the chip and follows
`brcmf_pcie_download_fw_nvram()` / `brcmf_chip_ai_resetcore()`:

1. halt the CR4 and hold it in reset (IOCTL 0x18102408 = 0x23,
   RESET_CTL 0x18102800 = 1);
2. write 0x5A5AA5A5 to BAR2+0x180000 and read it back; a mismatch
   stops the run before anything is downloaded;
3. copy the 849 156-byte firmware to BAR2+0x180000, clear
   BAR2+0x2CFFFC (the shared-RAM marker), put the NVRAM at
   BAR2+0x2CE6E9;
4. write the reset vector 0xB83EF170 to BAR2+0 (not to rambase);
5. drop the reset, un-halt, then poll BAR2+0x2CFFFC for up to 2 s.

Not flashed.  Flash after the user's word, boot with `wifi_pcie=10`.
### 2026-12-13 - 0154 on the phone: the download runs, the CR4 does not

`out/BOOT-dream2lte-0154-wifi10-c8-1792m.img` (17 704 976 B, SHA-256
`721FC98E...3864B3`) was flashed to `sda7`; the readback matched and
the phone booted to SpringBoard with no panic (`logs/sweetlog-0154-wifi10.txt`,
160 PCIe lines in `logs/sweet-pcie-0154-wifi10.txt`).

What worked, for the first time in the whole bring-up:

* `BAR2+0x180000` accepted `0x5A5AA5A5` and read it back - the
  CR4's RAM is reachable through the iATU window;
* 849 156 bytes of `bcmdhd_sta.bin_b0` went in at `0x180000`;
* `0x2CFFFC` was cleared, the 6 423-byte NVRAM went to `0x2CE6E9`;
* the reset vector `0xB83EF170` was written to `BAR2+0`.

Two faults, both visible in the log:

1. `10: CR4 ioctl ffffffff reset ffffffff status ffffffff` before and
   after release.  The code read the control registers at
   `0x18002408 / 0x18002800 / 0x18002804` (core base `0x18002000`),
   but brcmfmac puts IOCTL/RESET_CTL/ST at the CR4 *wrapper*
   `0x18102000` (the EROM's wrap address), i.e.
   `0x18102408 / 0x18102800 / 0x18102804`.  CAP/BANKIDX at the core
   base are correct and did read.  With all-ones control registers the
   CR4 was never halted nor reset.
2. `002cfffc` readback after the clear was `ffffffff`: the last
   word of the 1344 KB window is not RAM, so `rambase + ramsize - 4`
   is not the shared-RAM marker.  The poll's condition `shared != 0`
   then accepted `0xFFFFFFFF` and printed the false
   `firmware is up, shared RAM ffffffff after 0 ms`.

So the mechanics of the download are proven, but nothing started: the
banks are not one 1344 KB block at `0x180000`, and the CR4 was never
properly reset.  `0156` fixes both: wrap-based control registers, and
a write/read map of 24 offsets (`0` .. `0x2F0000`) before any
download.  The download now stops if the last word of the window is not
RAM, because that word is both the NVRAM's anchor and the firmware's
shared-RAM marker.  The poll also rejects `0xFFFFFFFF` and requires the
marker to sit inside `[rambase, rambase + ramsize)`.

### 2026-12-13 - 0156 built: level 11 maps the RAM first (macOS pool note)

`0156` fixes the two 0154 faults: the CR4 control registers now come
from the wrapper (`BRCM_CR4_WRAP 0x18102000` + `0x408/0x800/0x804`)
while CAP/BANKIDX stay at the core base `0x18002000`, and
`download()` writes a different word to each of 24 offsets
(`0`, `0x1000`, `0x80000`, then every `0x20000` up to
`0x2F0000` plus `0x2CFFFC`) and reads it back before touching the
firmware.  If `rambase + ramsize - 4` is still not RAM the download
stops - that word is the NVRAM's anchor and the firmware's shared-RAM
marker, so a wrong `ramsize` must not scatter anything.  The poll
rejects `0xFFFFFFFF` too.

Getting there cost a detour worth remembering: the first 0156 was
generated with `git diff` in a tree where 0154 had been applied by
`git apply` but not committed, so it silently contained all of 0154 -
it applied to the 0153 base and failed at 0154+0156.  The fix is to
stage the 0154 state (`git add -A`) and diff the edited tree against
the index; the regenerated patch is 59+/9- and reproduces the intended
file exactly after `0154`.

CI was the other surprise.  Two `macos-15` (arm64) jobs queued for 15
minutes and were then cancelled with no runner, `macos-14` was
cancelled the second it started, while `macos-15-intel` got a runner
at once (`ubuntu-latest` was fine).  githubstatus.com had no incident
and the repo is public, so this is pool capacity: the workflow now
defaults to `macos-15-intel` and the arm64 label is the fallback.

Run 49140680806 (#72, `main` 9d52bf0, dispatched with
`runner=macos-15-intel`) succeeded; the log shows
`Applying patch .../0154`, `.../0155-dream2lte-wifi-blob.patch` and
` .../0156` and `LSE instructions: 1`.  Kernel 17 987 232 B,
SHA-256 `8E6266CF...1273` (+48 bytes over 0154's kernel).

Image `out/BOOT-dream2lte-0156-wifi11-c8-1792m.img`, 17 704 976 B,
SHA-256 `CC876483...24926`, payload 17 410 784 B
`8152F46D...1E66`; cmdline 511 B, byte-identical to
`out/cmdline-0156-wifi11.txt` at 63560 with a NUL right after, ends
`wifi_pcie=11`.  Not flashed.

Level 11 should answer two questions in one boot: where the CR4 really
is (`ioctl/reset/status` must stop being `ffffffff`) and which
offsets of BAR2 are RAM (the 24-line map).  If the map ends before
`0x2CFFFC`, level 12 downloads with the real size and the NVRAM and
marker move to the end of the writable block.

### 2026-12-13 - 0156 on the phone: level 11 never ran (boot arg rejected)

`0156` was flashed to `sda7` (readback `CC876483...24926` matched)
and iOS booted to SpringBoard with no panic - but the log
(`logs/sweetlog-0156-wifi11.txt`) shows the level guard threw the arg
away four times:

```
SWEET PCIE: boot arg wifi_pcie is 0x0000000b, reading it as 0
SWEET PCIE: not a level, staying idle
```

Cause: `PE_parse_boot_argn` already parses the decimal string, so
`wifi_pcie=11` arrives as `0x0B`.  The guard meant to catch packed
ASCII (`"1\n"` = `0x0A31`) tested `level > 10`, treated `0x0B`
as packed ASCII, found no digit in it and set the level to 0.  Nothing
touched PCIe that boot; Wi-Fi stayed idle and iOS was unaffected.

`0157-dreamlte-pcie-level-parse.patch` (5+/5-) changes the test to
`level > 0xff`: a real level fits one byte, packed ASCII never does.
The digit re-read still catches the trailing newline.  Verified that
`0153 -> 0154 -> 0156 -> 0157` applies cleanly and reproduces the
intended file.

What the 0154 log taught about log labels: the download path still
prints `SWEET PCIE: 10:`, so on the level-11 boot the RAM-map lines
carry a `10:` prefix even though the cmdline says `wifi_pcie=11`.

### 2026-12-13 - 0157 built: the level arg reaches 11

Run 49152250283 (#77, `main` 1bf290a, `macos-15-intel`) succeeded
after three redispatches: `macos-15-intel` queued 15 minutes and was
cancelled twice, then one run went through in 28 minutes of build time.
The log shows `0154`, `0155-dream2lte-wifi-blob.patch` (849 156 B
firmware, 6 423 B NVRAM), `0156` and `0157` applied, LSE 1.

Kernel 17 987 232 B, SHA-256 `66FF271D...8CF9`; image
`out/BOOT-dream2lte-0157-wifi11-c8-1792m.img` 17 704 976 B,
SHA-256 `BF612544...8507`, payload `3E81C557...27B9`.  The cmdline
is the same 511-byte file (`wifi_pcie=11`), verified at 63560.
Not flashed.

Note for the next dispatches: queueing is the bottleneck today.  A run
that is `in_progress` must be left alone - redispatching cancels it
through the concurrency group and wastes the whole build.

### 2026-12-13 - 0157 on the phone: the CR4 is fixed, the RAM disappears in reset

`0157` was flashed (readback `BF612544...8507`) and booted to
SpringBoard, no panic; the arg now parses (`SWEET PCIE: level 11`).
Logs: `logs/sweetlog-0157-wifi11.txt`, `sweet-pcie-0157-wifi11.txt`.

The wrap fix works.  Before the halt, `ioctl 0x00000021` (CPUHALT |
CLK) and `reset/status 0` - a live, clocked CR4.  After it,
`ioctl 0x00000003` (CPUHALT | FGC) and `reset 1`.

With the core held in reset, **every** spot in the BAR2 window reads
`ffffffff`: `0 of 24 spots are writable`, and the download stops
before touching anything (as designed).

So the 0154 "success" at `0x180000` was the opposite state: the CR4
was running, and only then does the window accept writes.  Asserting
ARMCR4 RESET_CTL appears to power-gate the TCM away from the backplane
on this chip, which is why `0x2CFFFC` read `ffffffff` back then too.

### Level 12 plan

Write the same 24-spot map in three CR4 states and log each one:

1. live: `ioctl = CPUHALT | CLK`, `RESET_CTL = 0` (what 0154 had);
2. halted but clocked: `ioctl = CPUHALT | FGC | CLK`, `RESET_CTL`
   left at 0 - bcma's `ai_core_disable` does not assert reset;
3. reset held: what 0157 did, for the record.

Then download the firmware in whichever state exposes the full TCM,
using the real size from the map rather than `0x2CFFFC`; only after
the reset vector is in place, drop the reset and un-halt.  If no state
exposes more than the first banks, the next suspects are the PCIe2
core's backplane window (`0x18003000 + 0x120/0x124`) and the IDMA
engine the firmware is supposed to bring up.

### 2026-12-14 - 0158: level 12 downloads with the CR4 out of reset

Upstream settles the question.  `brcmf_chip_set_passive()` ends with
the CR4 at `IOCTL = CPUHALT | CLK` (0x21) and `RESET_CTL = 0` -
exactly the state 0157 found before it touched anything - and that is
the state during `brcmf_pcie_download_fw_nvram()`:
`memcpy_toio(tcm + rambase, fw)`, marker at
`read/write_ram32(ramsize - 4)` = `tcm + rambase + ramsize - 4`,
NVRAM at `rambase + ramsize - nvram_len`.  Only afterwards does
`brcmf_chip_set_active()` run `activate` (rstvec into TCM[0]) and
`resetcore(CPUHALT, 0, 0)`: hold in reset with `FGC | CLK`, drop
RESET_CTL, finish at `IOCTL = CLK`.

`0158-dreamlte-pcie-cr4-active.patch` (44+/9-) does exactly that:

1. if RESET_CTL is set, clear it; if CPUHALT is clear, set it - never
   assert reset before the copy;
2. the 24-spot map now runs in that state (0157's map ran in reset and
   saw only 0xFFFFFFFF);
3. after the copy, read BAR2+rambase back and log it, so a silent
   write failure is visible;
4. release through the real `set_active` sequence instead of the
   ad-hoc "clear reset, write CLK";
5. accept the shared-RAM marker only inside
   `[rambase, rambase + ramsize)` and dump its first 8 words
   (flags/version, then the ring offsets).

Level 12 is therefore the same code path as 10/11, booted with
`wifi_pcie=12`; the cmdline is `out/cmdline-0158-wifi12.txt`.

### 2026-12-15 - 0159: level 13 reads what the firmware publishes

GitHub has handed out no macOS runner for a day: every hosted job queued
for `macos-15-intel`, `macos-15`, `macos-26` or `macos-13` sits for 15
minutes and is cancelled with zero steps, with the annotation "The job
was not acquired by Runner of type hosted even after multiple attempts".
0158 is therefore still unbuilt and nothing new can be flashed, so the
work that does not need a build went ahead: the step after the download,
level 13, is written and staged on top of 0158.

`0159-dreamlte-pcie-shared-info.patch` (203+/21-) turns `download()`
into a function that hands back the shared RAM offset the firmware
leaves in the last word of its TCM (the dump moved out of it), polls
that word for 5 s - brcmfmac's `BRCMF_PCIE_FW_UP_TIMEOUT` - instead of
2 s, and adds level 13:

- the shared block, at the offsets `pcie.c` uses: `flags` with the
  protocol version in the low byte (5..7 expected) at +0, the console
  at +20, `max_rxbufpost` (16 bits) at +34, `rx_dataoffset` at +36, the
  host-to-device and device-to-host mailbox data addresses at +40/+44
  and the ring info at +48; the first 24 words are dumped raw as well,
  so a layout surprise is visible;
- the firmware's own console: `brcmf_pcie_bus_console_init()` and
  `brcmf_pcie_bus_console_read()` replayed - the console block's
  buffer, size and write index, then the characters from 0 up to the
  write index, one `IOLog` line per firmware line.  This is the only
  way the image itself can say why it dies early;
- the ring info: `ringmem`, the four TCM index pointers, the four host
  addresses (printed high:low - the 64-bit DMA indexes the firmware is
  willing to use) and the three maxima.  Read-only: nothing is written
  back until there is memory to point at;
- the PCIe2 core's mailbox registers at `0x18003000 + 0x48/0x4C/0x140/
  0x144` and the CR4's `IOCTL`/`RESET_CTL`/`ST`, so the log shows
  whether the ARM is still running after it writes the block.

Every read is bounds-checked against `rambase + ramsize`; a pointer
outside the TCM is reported and not followed.  Level 13 is its own
boot-arg level, `wifi_pcie=13` (`out/cmdline-0159-wifi13.txt`), which
runs 10 and 12 first, so one boot gives the download, the release and
the shared block.

The patch passes `git apply --check` on a staged 0145..0158 tree, but is
**not built**: there is no runner.  The next successful build carries
both 0158 and 0159 in one kernel, and the two levels stay separable in
the log.

### 2026-12-15 - 0160: host memory under 4 GiB, with a physical mask

The rings need host memory the chip can address.  The BCM4361 has 32
address bits and this port runs with the SMMU off, so there is no
`IODMACommand` mapper to translate through, and the descriptors the
framebuffer work allocates (the `0x880000000` kernel bank) are out of
reach for it.  `kIOMemoryPhysicallyContiguous` bounds nothing either; it
only promises one segment.

`0160-dreamlte-pcie-dma-mask.patch` (196+/1-) adds level 14 and one
helper, `dma_alloc()`, which asks for exactly that:
`IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task,
kIODirectionInOut | kIOMemoryPhysicallyContiguous, size, 0xFFFFFFFFULL)`.
In xnu-8796, with no system `IOMapper`, the mask cannot go into an
`IODMAMapSpecification`; `initWithPhysicalMask()` keeps it as
`highestMask` and passes it to
`IOKernelAllocateWithPhysicalRestrict()`, which is the allocator that
actually refuses pages above the mask.  The helper then checks that
`getPhysicalSegment(0)` produced one segment of the full size, that
`physical + size` does not cross 4 GiB, and writes and reads back a
pattern; anything else is released and logged instead of handed on.

Level 14 itself allocates:

- a 4 KB probe page always - "does this kernel give us low memory at
  all" does not depend on the firmware;
- the index buffer, when the shared `flags` advertise DMA indexes
  (`0x10000`, `0x100000` for 16-bit): `(submission + completion) * idx *
  2` bytes, the same layout `brcmf_pcie_init_ringbuffers()` uses, with
  the three maxima read from the ring info and a sanity bound of 2048
  rings;
- and logs the scratch and ring-update words at shared `+52/+56/+64/+68`
  (with the note that `+52` is the ring base before protocol version 7).

Nothing is written to the device: the buffers are kept (released in
`stop()`) for the level that will fill the ring info with their
addresses.  Booted with `wifi_pcie=14`
(`out/cmdline-0160-wifi14.txt`), which also runs 10, 12 and 13.

Also not built, same reason.  What the log will answer on the first boot
that gets a runner: whether the mask is honoured on this port (a probe
page address below `0xFFFFFFFF`), and whether the firmware asks for DMA
indexes at all or keeps them in the TCM.

### 2026-12-16 - 0160 built and on the phone: the RAM base is 0x170000

Run #104 (49889434355, `main` 0a7c6c1) finally got a `macos-15-intel`
runner and finished in ~25 minutes; the log shows `Applying patch`
for 0154, 0155, 0156, 0157, 0158, 0159 and 0160, `SweetPCIe.cpp`
compiled with no errors and `LSE instructions: 1`.  Kernel 17 987 400 B,
SHA-256 `DA313B72ECBBC8B9B3B627246CB00746E48A2C39014C6859915BC7388333751D`.
Image `out/BOOT-dream2lte-0160-wifi14-c8-1792m.img`, 17 704 976 B,
SHA-256 `45B1D911021BCEA19FD66023E182E8E278598045CFCC5D142AB0F036227A96DC`,
cmdline 511 B ending `wifi_pcie=14`.  Flashed to `sda7`, readback
matched; booted with no panic (`logs/sweetlog-0160-wifi14.txt`, 7 452
lines).

What the one boot showed:

* level 10: `CR4 ioctl 00000021 reset 00000000 status 00000000` - the
  0158 order works, the core is halted, clocked and out of reset, and
  BAR2 is visible.  The spot map: 13 of 24 writable.  Writable:
  `0x000000` and every 64 KB step from `0x170000` to `0x2A0000`;
  not RAM: `0x001000..0x160000` (they hold pre-existing code/data,
  reads were unchanged) and `0x2C0000..0x2F0000` (all ones), including
  the old marker `0x2CFFFC`.  So the download stopped at the marker
  check before writing a single byte;
* level 13: no shared RAM address (download aborted), nothing read;
* level 14: no shared RAM address, nothing sized (the probe page is
  only allocated once the firmware is up).

The writable span `0x170000..0x2BFFFF` is exactly `0x150000` = 1344 KB
= the TCM size measured at level 8.  The 4361's RAM base inside BAR2 is
therefore **0x170000** (like the 4377/43752 in mainline chip.c), not
the 4360 family's `0x180000`; the old base put the marker at
`0x180000 + 0x150000 - 4 = 0x2CFFFC`, one 64 KB past the end of RAM.
The marker is at `0x2BFFFC`, the NVRAM at `0x2BE6E9`.  Offset 0 stays
the writable reset-vector latch upstream's activate() writes.

### 2026-12-16 - 0161: rambase 0x170000, baseline match for the marker

`xnu/patches/0161-dreamlte-pcie-rambase.patch` (25+/13-) changes
`BRCM_TCM_RAMBASE` to `0x170000`, corrects the comments and makes the
poll match upstream: after the NVRAM copy the last word of RAM is read
as the baseline (`sharedram_written`, the NVRAM's tail `0x0a0a313d`),
and the firmware's shared-RAM address is accepted only when it differs
from that baseline and lies inside `[rambase, rambase + ramsize)`.
The spot map stays as a diagnostic.  Same cmdline as 0160
(`out/cmdline-0161-wifi14.txt` is a copy).  Not built yet.

### 2026-12-17/18 - 0161 boots the firmware; 0162 missed the lock's address

0161 ran on the phone: the 849 156-byte firmware at `0x170000` and the
6 423-byte NVRAM at `0x2BE6E9` went in, the reset vector at BAR2+0 was
written, the CR4 was released, and the firmware's own console printed
`RTE (SDIO-MSG_BUF) 13.38.63 (B0 Network/rsdb) on BCM4361 r3 @
37.4/160.1/385.0MHz`, `pciemsgbuf0`, `ThreadX v5.6 initialized` and
`FWID 01-2c4297ff`.  It then raised a notify callback: the `0x1a05fc`
iterator calls `0x1a16ce` -> `0x175864`, which walks the chip context's
`0x18`-byte core entries (`+0xe4` count, `+0xe8` array) and calls
`0x175690`; a nonzero return goes to `0x3a678` (the low-TCM `abort`)
at `0x1a0610` and the deliberate `str r3,[r3]` halt at `0x19ffe8`.
The firmware's explanation was suppressed by its own printf lockout,
whose single `strb r1,[r3]` at `0x19fcfa` sets the flag byte at
`0x1fc921` that `0x176030` checks.

0162 (`5eaf280`, CI run 50371018181, #106, success) replaced that
instruction with a NOP in the downloaded copy and added level 15
(low-memory dumps, notify list, trap frame).  Built kernel 17 987 440 B,
SHA-256 `DF3B0849291531812CA47210E99DAC3CFDCC83EFB695B8F00D1027594CF95A49`;
image `out/BOOT-dream2lte-0162-wifi15-c8-1792m.img`, 17 704 976 B,
SHA-256 `966219B8CB9E689F15C4AA79285E1DEEDF0A4864D64ABD1116F6C404BC1CB130`,
cmdline 511 B ending `wifi_pcie=15`.  Flashed to `sda7`, readback
matched; log `logs/sweetlog-0162-wifi15.txt` (3 911 lines).

What that boot showed (`logs/sweetlog-0162-wifi15.txt`):

* level 10 read the patched word at `0x19fcfa` as `f04f`, not the
  `bf00` NOP.  0162 had indexed `fTcm` with `0x19fcfa - 0x170000 =
  0x2fcfa`, but `fTcm` is BAR2 itself, so the write landed at
  BAR2+`0x2fcfa` in low TCM and did not stick; the real instruction
  ran again and the lock stayed set;
* the firmware repeated the trap.  Before it, its own error log
  reported three latched AXI errors: `0x83e` at `0x1000`, `0x135` at
  `0x18000010`, and `0xfff` at `0x130000` (host diagnostics from the
  earlier levels are the likely source of the first two);
* level 15 read the format pointer at `0x175838` = `0x119fbe`, which
  decodes to `"%s, errlogstatus:%x - Slave Wrapper:%x\n"`; also in the
  dump were `0x119f86` `"Set Code Failed: coreid:%x, unit:%d,
  target_coreidx:%d\n"` and `0x119fe6` `"%s: prev errlogstatus:%x, "`.
  These are the messages `0x175690` prints around a failed core
  reset, so unlocking printf is what will say which branch fired.
  The trap frame again ended in `0x19ffe8` via `0x1a0615`;
* level 14 still sees no host index buffer request from the shared
  block.

`xnu/patches/0163-dreamlte-pcie-printf-address.patch` (5 037 B, LF)
fixes the NOP write to use the absolute BAR2 offset `0x19fcfa`, and
extends level 15 with the strings around `0x119e31` / `0x11a000` and
the chip context at `0x170e18`: count at `+0xe4`, `0x18`-byte core
entries at `+0xe8`, all bounds-checked.

### 2026-12-19 - 0163 on the phone: the printf lock is set twice

0163 (`318ac78`, CI run 50488071388, #107, success) built kernel
17 971 160 B, SHA-256
`E0628FCADF7FDFD0D3B339158EECB88DCE152DE5A2E9FA24C3692A64693D23FB`;
image `out/BOOT-dream2lte-0163-wifi15-c8-1792m.img`, 17 704 976 B,
SHA-256 `4BD4EB232A5A4DBF482706097BEE2ECEB2C6D53729CD206BD36CF4D128441D38`,
cmdline 511 B ending `wifi_pcie=15`.  Flashed to `sda7`, readback
matched; `adb reboot`; log `logs/sweetlog-0163-wifi15.txt` (5 595
lines).

What that boot showed:

* level 10 read `0x19fcfa` as `bf00`, so this time the write landed
  and the firmware's startup console printed in full (`RTE ...`,
  `ThreadX v5.6 initialized`, `FWID 01-2c4297ff`, ...);
* the trap at `0x19ffe8` repeated, now with the complete trap dump:
  the three AXI error messages decoded as `AXI slave error.
  CoreID: 83e` at `0x1000`, `AXI slave error. CoreID: 135` at
  `0x18000010`, and `AXI decode error. CoreID: fff` at `0x130000`.
  The active thread is `wlan_thread` (ID `0x54485244`, entry
  `0x1a1bbd`) and the stack still ends at `0x1a0615` -> `0x1a1c93`
  -> `0x1a19e7`;
* after the pool usage the console still says only `RO region is
  overwritten. printf not allowed. called from 0019ff8d` and `...
  0019ffa1`.  Disassembly of the loaded copy shows why: there are
  **two** `strb r1,[r3]` stores into `0x1fc921`.  0163 patched
  `0x19fcfa` (inside `0x19fcb0`); the one that runs on every trap is
  `0x19fc2a`, inside `0x19fbe8`, which the trap printer calls at
  `0x19ff38` just before the halt routine tries to log;
* level 15's core list had 17 entries but the loop stopped at 16, so
  entry 16 was hidden.  Entries 3,5,7,10,12,13,14,15 have `+0xc == 0`
  and are the ones `0x175864` resets; `+0x10` holds wrapper bases
  `0x18100000 + ...`.

`xnu/patches/0164-dreamlte-pcie-printf-trap-lock.patch` NOPs both
`0x19fc2a` and `0x19fcfa`, logs both readbacks, and raises the core
dump cap to 32 so entry 16 prints.  Not pushed or built yet; waiting
for the user's go-ahead.

### 2026-12-19 - 0164 on the phone: the AXI errors print, three wrappers unhandled

0164 (`a5595dc`, CI run 50494580036, #108, success) built kernel
17 987 544 B, SHA-256
`6CC8CB881041090D9B54ED1DC623598657166A70DDBF1D664CE2DAD13D2BADCA`;
image `out/BOOT-dream2lte-0164-wifi15-c8-1792m.img`, 17 704 976 B,
SHA-256 `BAF915F919DB99D2DFFD25E153EDFF0BDE980C53D115176FA7D5865BF0347C89`,
payload `AE4CC5FA4500CB13929CC841D28F96E740906BDAA263BF2F8CA7838A27DA6282`,
cmdline 511 B ending `wifi_pcie=15`.  Flashed to `sda7`, readback
matched; booted; log `logs/sweetlog-0164-wifi15.txt` (4 071 lines).

What that boot showed:

* level 10 read both patched words `bf00` (`0x19fcfa` and `0x19fc2a`)
  and the flag byte `0x1fc921` = `00`.  The console buffer (write index
  2934) decoded completely: no `RO region is overwritten` and no
  `printf not allowed` line;
* the trap at `0x19ffe8` repeated with the complete dump; the
  `wlan_thread` stack still shows `0x1a0615`, the return address of the
  `bl 0x1a16ce` whose nonzero return takes `bl 0x3a678` at `0x1a0610`;
* `0x175690` printed three AXI errors and returned nonzero for each:
  - `AXI slave error`, CoreID `0x83e` (entry 5, wrapper `0x18109000`):
    errlog lo `0x00001000`, hi `0`, id `0x00010001`,
    flags `0x01031200`, status `5`;
  - `AXI slave error`, CoreID `0x135` (entry 14 or 15, wrapper
    `0x18112000` or `0x18113000`): lo `0x18000010`, hi `0`, id
    `0x00010001`, flags `0x00001200`, status `5`;
  - `AXI decode error`, CoreID `0xfff` (entry 16, wrapper
    `0x1810d000`): lo `0x00130000`, hi `0`, id `0x00010001`,
    flags `0x00031200`, status `7`.
  The return values (`2` for slave error, `4` for decode error) are
  ORed by `0x175864`, so `0x1a060a` returns nonzero and `0x1a0610`
  takes the abort at `0x3a678` -> `0x115c5c`;
* the same `0x175690` logic decoded from the loaded copy: it reads the
  errlog status at wrapper `+0x908`, returns 0 when `status & 3 == 0`,
  writes `3` to `+0x904` and polls `+0x908` up to 31 times (10 ticks
  each), then calls `0xec0(ctx, lo, hi, id, status, flags)`.  When
  `0xec0` returns nonzero it bumps a counter at `0x170f78` and stays
  silent (returns 0); when `0xec0` returns 0 it prints the matching
  message and returns 2/1/4.  So for these three wrappers either the
  clear write did not take or `0xec0` did not claim them;
* the full 17-entry core list printed: entries with `+0xc == 0` (the
  only ones `0x175864` passes to `0x175690`) are 3, 5, 7, 10, 12, 13,
  14, 15, 16 with wrappers `0x18108000`, `0x18109000`, `0x1810a000`,
  `0x1810b000`, `0x18114000`, `0x1810c000`, `0x18112000`,
  `0x18113000`, `0x1810d000`.  Entry 16 is coreid `0xfff` at
  `0x1810d000`; the other six checked wrappers and one of the two
  `0x135` wrappers stayed silent;
* level 14's probe page came back at physical `0x883b68000` (same as
  0161/0163) and was rejected by the 4 GiB check:
  `inTaskWithPhysicalMask(0xFFFFFFFF)` is not keeping this allocation
  under 4 GiB on this kernel.  That is a separate problem for the ring
  buffers, not the cause of the halt.

`xnu/patches/0165-dreamlte-pcie-wrapper-regs.patch` (3 538 B, LF,
SHA-256 `9E6DC087C9FD5041D16F168D0A6C900E540C32FBF28B953BB3B083F061AA7FDE`)
extends level 15 with:

* ROM code the fatal path calls: `0x000c80..0x000dff`,
  `0x000ec0..0x0010bf` (the helper `0xec0` itself),
  `0x03cf40..0x03d13f` (the `0x3cf58`/`0x3cf68`/`0x3d0d4` lookups),
  `0x03da40..0x03db3f` (`0x3da94`) and `0x115c00..0x115cff` (the
  abort handler at `0x115c5c`);
* for every one of the 17 entries, the wrapper's `+0x000`, `+0x004`,
  `+0x408`, `+0x800`, `+0x804` and the error-log window
  `+0x900..+0x93f`, read through `bp_rd` (no writes to the chip), plus
  the `0x170f78` counter and the `0x1fc6aa` byte after the loop.

Not built yet; waiting for the user's go-ahead.

### 2026-12-19 - 0165 on the phone: the ROM helper returns 0, the errors are our own probes

0165 (`53ef3e7`, CI run 50500583705, #109, success; patch 0165 applied)
built kernel 17 987 584 B, SHA-256
`C82668288E295FE27BE1E46C19541F2C28A975619E8879C00C207937AAE3C43B`.
Image `out/BOOT-dream2lte-0165-wifi15-c8-1792m.img`, 17 704 976 B,
SHA-256 `66FCF634F0CD6106DC063276A5CAD3964CB524E262346527726066EC8B40D497`,
payload `89902C469E4E9DC6C866D2256BB353CAEF7257E7ACC08F92BB2B1C2AE14A8FCA`,
cmdline 511 B ending `wifi_pcie=15`.  Flashed to `sda7`, readback
matched, booted; log `logs/sweetlog-0165-wifi15.txt` (4 927 lines).

What the 0165 dump showed:

* the ROM helper at `0xec0` is literally `movs r0, #0; bx lr` (bytes
  `00 20 70 47`), so it always returns 0; `0x170f78` reads 0 and the
  `0x1fc6aa` byte reads 0;
* `0x115c5c` is a vector thunk: `ldr r4, [pc, #8]` loads the word at
  `0x115c68` = `0x00170100`, then jumps to `*(0x170100)`.  The firmware
  has `0x0019ffdd` there; at `0x19ffdc` it calls `0x39aec`, does the
  null store `str r3, [r3]` (r3 = 0) at `0x19ffe8` - the trap that was
  printed - then prints and loops at `0x19fffc`;
* wrapper registers (the 17-entry list): only three wrappers carry an
  error log, and at the halt all `+0x908` statuses read 0 - the
  firmware's own write of 3 to `+0x904` did clear the status, but the
  log words are sticky:
  - `18109000` (entry 5, coreid `0x83e`): lo `0x00001000`, hi 0,
    id `0x00010001`, flags `0x01031200`;
  - `18112000` (entry 14, coreid `0x135`): lo `0x18000010`, hi 0,
    id `0x00010001`, flags `0x00001200`;
  - `1810d000` (entry 16, coreid `0xfff`): lo `0x00130000`, hi 0,
    id `0x00010001`, flags `0x00031200`.
  `+0x900` reads `0x390` on the nine wrappers whose entry has `+0xc==0`
  and 0 on the other eight; `+0x800/+0x804` are 0 everywhere except
  entry 6's `+0x804` = 1;
* those three addresses are the holes our own probes touched:
  `0x18000010` is the chipcommon dump at level 7 (it read
  `ffffffff`), `0x1000` is the level 10 write test (the write did not
  take) and the level 9 spot read, and `0x130000` is in the level 9
  3 MB scan.  A wrapper latches the first fault, so the scan may have
  left more than these three;
* so `0x175690` finds the old status, clears it, calls `0xec0` with the
  old status, gets 0 from the stub and reports the error; `0x175864`
  ORs the return (nonzero) and `0x1a0610` aborts.  The firmware is
  right to expect zero status on a clean chip; the errors are ours.

`xnu/patches/0166-dreamlte-pcie-clear-wrapper-errors.patch` (5 282 B,
LF, SHA-256
`00CFA1AB9AE2E4DB5CDAAD50BBEB410CFF7C944A181925BB4D8BF09C48679013`)
adds `SweetPCIe::wraperr(tag, clear)` over the 17 known wrappers and
calls it at three points: before the level 7 chipcommon dump, after
the level 9 scan, and just before the CR4 release (with clear = true).
A wrapper is printed when status or log data is nonzero; with clear,
a status with bits 0-1 set gets the same clear as `0x175690` (write 3
to `+0x904`, poll `+0x908` up to 31 times with `IODelay(10)`, print
the result).  If the firmware then gets past the attach check, the
level 13 console should show how far it goes.

Not built yet; waiting for the user's go-ahead.
