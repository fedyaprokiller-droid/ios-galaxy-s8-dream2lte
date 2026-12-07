# Galaxy S8+ (SM-G955F, dream2lte) - iOS 16.7.16 bring-up progress

Last updated: 2026-12-07. Branch `main`, commit `c3512a7` (previous `edec4af`).

Derivative of the Galaxy S8 port (`Floppikrob/ios-galaxy-s8`). The phone is an
Exynos 8895 (4x Cortex-A53 + 4x Mongoose M2), 4 GiB LPDDR4, UFS 2.1, GIC-400,
26 MHz timer, 1440x2960 panel. The running iOS userland is the iPhone X
(D22AP) iOS 16.7.16 (20H392) rootfs. Only `by-name/BOOT` (sda7) and
`by-name/USERDATA` (sda28) are written; EFS, recovery and the bootloaders are
untouched. Observations and plans are kept apart below.

## Where the port stands

- Boot CPU is the Cortex-A53 at MPIDR `0x100`. S-Boot hands over at EL1 with
  the MMU off and `CNTFRQ_EL0 = 0`; XNU takes the 26 MHz timer from the ADT.
- The 4-core A53 configuration is stable: Safari, App Store and the App Library
  run, and touch is pixel-exact on the full 1440x2960 panel.
- A 2 GiB DRAM window (`dram-size=0x80000000`) boots the same userland, but a
  respring (Larger Text) dies in `write_pte_fast` with an unaligned PTE.
- 1984 MiB (`0x7C000000`) and 1792 MiB (`0x70000000`) panic on boot with the
  same `write_pte_fast` failure. The 1792 MiB trampoline theory is dead.
- Root cause: above 1 GiB `arm_init.c` selects 16 KiB software pages while
  A5XELTE keeps 4 KiB page tables (`__ARM_16K_PG__` is not defined), so
  `PAGE_RATIO == 4` and `write_pte_fast()` writes a 4-PTE group. Any VA that is
  4 KiB but not 16 KiB aligned panics; at <=1 GiB it is a single PTE.
- `0126-dreamlte-kernel-va-alignment.patch` rounds the boot-derived kernel VAs,
  fixes the startup `io_map()` reservation and prints the offending `v`/`virt`.
  CI run `47852577893` built it; kernel SHA-256
  `88a09548e7141e668aeff3a2d15b08cc33ad8c7d4ae11d052af313f574455904`.
- `0127-dreamlte-fb-handoff.patch` stops the kernel text console at the
  framebuffer handoff: `AppleCLCD::start` honours both `a5fb_noconsole` and
  `sweetfb_noconsole`, sets `sweet_console_muted`, clears the panel to black,
  and clears once more on the first present. Panics still draw
  (`panic_active()`). CI run `47900990551` built it; kernel SHA-256
  `8624a0b9d6399ab5241bd7d94f6b9ad90bd8fc7a13feeafd79c6d3e19a24a8be`.
- The 1792 MiB window boots the same userland with the 0126 alignment fix. The
  0127 kernel mutes the console and clears the panel, and that is visible on
  hardware: the text is gone. The panel is still black after the clear because
  USERDATA is stuck in iPhone X **Display Zoom**: backboardd renders at
  960x2079 and hands over a 2-plane 1440x2960 surface, so `present()` never gets
  a BGRA layer to copy (0 swap lines, vs 16 in the working Dec 6 log). This is a
  userland preference, not a kernel regression; a clean USERDATA fixes it.
- 8-core bring-up is implemented (ADT layout + `0125`) and the 0127 kernel
  contains it; the 8-core image is built and waiting for the 4-core display to
  be recovered.

## DRAM window

| item | value |
| --- | --- |
| `dram-base` | `0x880000000` |
| `dram-size` (1792 MiB) | `0x70000000` |
| managed range | `0x880000000` - `0x8EFFFFFF` |
| trampoline page | `0x8F000000` (outside the window) |
| compression cap | `vm_compression_limit=1048576` (1 GiB) |

The panics that forced this choice:

```
panic: write_pte_fast: unaligned ptep
2 GiB:    ptep=0xffffff80a8532a08   (ptep & 0x1f == 0x08)
1984 MiB: ptep=0xffffff80a8136900   mem_sz=0x794c0000, page 0, ppn 0x220c3b
osfmk/arm/pmap/pmap.c:621-623
```

`write_pte_fast()` writes a 4-PTE group. Both the 2 GiB and the 1984 MiB
windows reproduce the failure, so stepping down by 64 MiB is not sufficient.
The 1792 MiB window is the next candidate: `0x880000000 + 0x70000000` ends
exactly at `0x8F000000`, so the `SweetCPU::startCPU` trampoline page is no
longer inside managed RAM. `dram-size` is always 32 MiB aligned, and the ADT
`chosen` node and the payload's `phys_base`/`mem_size` fields carry the same
values.

## Mixed 16 KiB / 4 KiB paging (0126)

`osfmk/arm/arm_init.c` switches `PAGE_SHIFT_CONST` to `PAGE_MAX_SHIFT` (16 KiB)
when `args->memSize > 1 GiB`. `A5XELTE.h` does not define `__ARM_16K_PG__`
(unlike `SWEET.h`), so the pmap stays on 4 KiB page tables and
`PAGE_RATIO = 4` (`osfmk/arm/pmap/pmap.h`). `write_pte_fast()` then writes a
4-PTE group and requires the first PTE to be 32-byte aligned. At <=1 GiB the
same address is a single 4 KiB PTE, which is why the 1 GiB images never hit
the check. A 4 KiB-but-not-16 KiB aligned VA is therefore enough to panic.

The boot chain only guarantees 4 KiB: `shim/dreamlte/loader.c` sets
`topOfKernelData = ba_pa + 0x1000`, and `arm_vm_init()` derives `physmap_base`,
`avail_start` and the early `io_map()` window from it. Patch
`0126-dreamlte-kernel-va-alignment.patch`:

- rounds `topOfKernelData` to `PAGE_SIZE` when `PAGE_SIZE > ARM_PGBYTES`;
- rounds `pmap_bootstrap()`'s `vstart` before `virtual_space_start`;
- makes startup `io_map()` reserve `alloc_size` (it reserved `round_page(size)`,
  so a mapping with a non-zero offset overlapped its successor);
- panics in `pmap_enter()`, `pmap_map()` and `pmap_map_bd()` with the offending
  `v`/`virt` when `TEST_PAGE_RATIO_4` and the VA is not `PAGE_SIZE` aligned.

CI run `47852577893` built it successfully on `macos-15-intel` (commit
`06034c1`, kernel SHA-256
`88a09548e7141e668aeff3a2d15b08cc33ad8c7d4ae11d052af313f574455904`; the
string `is not PAGE_SIZE aligned` is present in the Mach-O). The next boot of
the 0126 images must distinguish "fixed" from a new panic site, which will now
print the exact `v`/`virt`.

## Framebuffer handoff (0127)

The DECON keeps scanning out the buffer the loader's text console drew into.
`a5fb_noconsole=1` only stopped *new* kprintf lines from the first swap on, and
on the S8 the first swap can arrive with an empty layer mask, so the boot log
stayed painted over SpringBoard (`SWEET SURF: backboardd create id 4
1440x2960`).

`0127-dreamlte-fb-handoff.patch` (3 hunks, 40 insertions in
`iokit/Kernel/arm/SweetFramebuffer.cpp`):

- `AppleCLCD::start()` parses `a5fb_noconsole` and `sweetfb_noconsole`, and on
  either sets `sweet_console_muted = 1` before any swap;
- clears the whole mapped panel (`fPixels`, `fRowBytes * fHeight`) to black
  there and once more on the first `present` (`fFirstPresent`);
- leaves `panic_active()` alone, so a panic still prints.

Validated against the authoritative post-0124 file: the reconstructed base has
git blob `ec6b9da`, exactly the post-image hash `0124` declares, and the patch
applies with `git apply --check --whitespace=error-all` and reproduces the
696-line target byte for byte. The built kernel contains the new
`PE_parse_boot_argn("sweetfb_noconsole")` literal, which the 0126 kernel does
not - proof the patch was applied rather than skipped.

## Black screen after 0127: stuck Display Zoom

The 0127 c4b image was flashed and booted. The console is gone (the patch
works), but the panel is black. The persistent kernel log (`logs/sweetlog-0127c4b.txt`,
flush #48, 3502 lines) shows a fully running userland: SpringBoard, Spotlight,
maild, InCallService, locationd, touch and key events, and repeated
`SWEET FB: display on`. It is not a panic.

The comparison that matters:

| | working boot `sweetlog-boot3` (Dec 6) | this boot `sweetlog-0127c4b` |
| --- | --- | --- |
| panel | 1440x2960 | 1440x2960 |
| backboardd surfaces | 1440x2960 BGRA bpr 5888, 1 plane | 960x2079 BGRA + 1440x2960 **2-plane** |
| `SWEET FB: swap` lines | 16 (layer 0, surfaces 2/3) | **0** |
| swap counter | 1000, 2000 | never |

`960x2079` is exactly iPhone X **Display Zoom** (320x693 @3x) instead of the
native 375x812 @3x. In that mode CoreAnimation produces a 2-plane 1440x2960
surface and enables no BGRA layer, so `AppleCLCD::present()` has nothing it can
copy (it only copies `bpe == 4`, single-plane surfaces) and the panel correctly
stays at the black the handoff clear left. boot3 had the same kernel reports
(`sweetfb_native=1`, presented as 1440x2960) and presented full-screen BGRA
layers, so the difference is the USERDATA preference state, not the kernel.

The pristine `E:\hakios\ios16-root.img` has **no** `com.apple.UIKit.plist` and
no `com.apple.Accessibility.plist` in `/private/var/mobile/Library/Preferences`,
so flashing a clean root (base + S8Bench) is guaranteed to clear whichever
domain holds the zoom. Volume geometry matches: HFSX, 1 MiB blocks, 16384
blocks (16 GiB) on both the phone and the base image. The partition itself is
50.6 GiB; the HFS+ volume uses the first 16 GiB.

A 32 MiB chunk manifest of the pristine base is 512 chunks, 374 with data
(11.7 GiB), so the write + verification is about 23 GiB of USB traffic.

## Images in `out/`

All BOOT images are Samsung v0 images built from the stock dream2lte header/DT
(page 2048, loader 60416 B, DT 229376 B). The first 0126 payload is 16496288 B,
so both new images are 16789520 B.

| image | cores | DRAM | kernel | SHA-256 |
| --- | --- | --- | --- | --- |
| `BOOT-dream2lte-0127-c4b-1792m.img` | 4 | 1792 MiB | CI `47900990551` + 0127 | `c5003d147159368c51daf23af6f65834099dc1704a49a9e76c749735e7e8d2a8` |
| `BOOT-dream2lte-0127-c8-1792m.img` | 8 | 1792 MiB | CI `47900990551` + 0127 | `4379dabf6be8209721a8f06a01d5965e55baf6795a0313f900a6045ab58fe7ca` |
| `BOOT-dream2lte-0126-c4b-1792m.img` | 4 | 1792 MiB | CI `47852577893` + 0126 | `cc53f798be5f4a49da7b64de19fb9f16821453309b4dabd00830cb42820efeba` |
| `BOOT-dream2lte-0126-c8-1792m.img` | 8 | 1792 MiB | CI `47852577893` + 0126 | `fc07260576ecb8273cce9e9cd9db27d19091a2bd6328cbaffb827aa9cb7bd23e` |
| `BOOT-dream2lte-fts3-c4b-1792m.img` | 4 | 1792 MiB | old `fts3`, superseded | `59f4499c26d98c2c2f3ada910ecb4776d3b834672c1589c7d2d789121cbd0c2b` |
| `BOOT-dream2lte-fts3-c8-1792m.img` | 8 | 1792 MiB | old CI `47821647485` | `ddb6487765ae943af1af516c5c2d31e858652efc67a34ee9419070c54efd02d6` |
| `BOOT-dream2lte-fts3-c4b-1984m.img` | 4 | 1984 MiB | old `fts3` | `e491f89727b8fe6e928073b9b225c4a8abe9d21bc758c3f8845b384b75b4a91e` |
| `BOOT-dream2lte-fts3-c4b-2g.img` | 4 | 2048 MiB | old `fts3` | `57766c7eb82c604ce905fac8f970175361d6c81d8017e9c651f4a0bef1fd90db` |
| `BOOT-dream2lte-fts3-c4b-1g.img` | 4 | 1024 MiB | old `fts3` | `f15b9d83960798b7a5e16bc1e82f82fe2cdce88252f6a7da9ad0dd994a7ec385` |
| `BOOT-dream2lte-fts3-c4b-2g-x.img` | 4 | 2048 MiB | old `fts3` | `250cee6bb4c6b117d62b5c0566a16c8ee9328742da405b9571f803f4a1ec42d1` |
| `BOOT-dream2lte-fts3-c4b.img` | 4 | 512 MiB | old `fts3`, 60 Hz | `16acf26465265c9b34eb490c6ff8f16d644cfc3e716c48936143979f54125311` |
| `BOOT-dream2lte-fts3-c8.img` | 8 | 512 MiB | old CI, 60 Hz | `fb0b35e906a92af1234cce9938dd0bb52f114b790e3122335e7baeeb8ca7af97` |
| `BOOT-dream2lte-fts3-c8b.img` | 8 | 512 MiB | old CI, 60 Hz | `8e2da623f4acf38e12693eb891823d5d1dd7a56eaa1cb28cb7457d188b033d33` |
| `BOOT-dream2lte-fts3-c8-1984m.img` | 8 | 1984 MiB | old CI | `3fbdde0edec221de6bda435b4c62b226e9430918631360b41b60fea11fbcfdb8` |

Status:

- `fts3-c4b-1792m` was flashed to `by-name/BOOT` (`sda7`) from TWRP and the
  16 789 520-byte readback matched SHA-256 `59f4499c26d98c2c2f3ada910ecb4776d3b834672c1589c7d2d789121cbd0c2b`. It **panicked at
  boot** in `write_pte_fast` (`ptep=0xffffff80a763d28`, `ptep & 0x1f == 8`,
  `mem_sz=0x6d4e0000`), so the 0x8F000000 trampoline theory is dead.
- `BOOT-dream2lte-0127-c4b-1792m.img` was pushed and `dd`'d to
  `by-name/BOOT` (`sda7`) from TWRP 3.7.1; the 16 789 520-byte readback
  matched `c5003d147159368c51daf23af6f65834099dc1704a49a9e76c749735e7e8d2a8`.
  The image it replaced was `BOOT-dream2lte-fts3-c4b.img` (512 MiB,
  `16acf26465265c9b34eb490c6ff8f16d644cfc3e716c48936143979f54125311`), so this
  is the first 1792 MiB 0126+0127 image on the phone. It uses
  `dram-base=0x880000000`, `dram-size=0x70000000`, `sweetfb_hz=30`,
  `vm_compression_limit=1048576` and `cpus=4`.
- The 0127 c4b boot was observed: the console is gone (0127 works), but the
  panel is black. The log shows the full userland running with zero
  `SWEET FB: swap` layer copies, and backboardd creating 960x2079 (Display
  Zoom) surfaces instead of the 1440x2960 BGRA surfaces the working Dec 6 boot
  presented. Recovering the display is a USERDATA preference reset, not a
  kernel change.
- `BOOT-dream2lte-0127-c8-1792m.img` is built and not flashed yet; it goes on
  after the 4-core display is recovered.
- `fts3-c4b-2g` booted the userland and later panicked on a respring;
  `fts3-c4b-1g` and `2g-x` are the known-good fallbacks.
- `fts3-c4b-1984m` panicked on reboot (`write_pte_fast`,
  `ptep=0xffffff80a8136900`, `mem_sz=0x794c0000`, page 0 ppn `0x220c3b`).
  `fts3-c8-1984m` was never tried. Both include the `0x8F000000` page.
- `fts3-c4b`/`fts3-c8`/`fts3-c8b` are the 512 MiB bring-up images from the
  previous boot sessions. `c8b` demonstrated the 8-core scheduler panic.
- The 8-core image uses the same ADT and boot args as the 4-core image; only
  `cpus=8`, the kernel patch set and the hashes differ.

Exact boot arguments (4 core; 8 core is identical with `cpus=8`):

```
debug=0xc serial=3 cpus=4 keepsyms=1 -enable_kprintf_spam -noprogress
rd=ufsroot0 ufsroot=USERDATA unentitled_ios_sim_launch=1 ignition_level=1
wdt_test=no_user_checkin ufsrw=1 rootrw=1 launchd_unsecure_cache=1 wdt=-1
a5touchprobe=0 a5fb_keep_on=1 a5fb_noconsole=1 sweetfb_native=1
vm_compression_limit=1048576 sweetfb_hz=30
```

## 8-core bring-up

### ADT (`tools/mkadt_dreamlte.py`)

Logical CPUs are a prefix of one ordered list, so `cpus=N` still selects the
first N:

| logical | core | MPIDR | `cluster-id` | `die-cluster-id` | `cluster-core-id` | `l2-cache-id` |
| --- | --- | --- | --- | --- | --- | --- |
| 0-3 | Cortex-A53 | `0x100`-`0x103` | 0 | 0 | 0-3 | 0 |
| 4-7 | Mongoose M2 | `0`-`3` | 1 | 1 | 0-3 | 1 |

- A53 first, because S-Boot starts at `0x100` and only cpu0 has
  `state = "running"`; `ml_is_boot_cpu()` keys on that property.
- Mongoose nodes carry `samsung,mongoose-m2` first and `arm,cortex-a53` second;
  the SweetCPU personality matches only `arm,cortex-a53`, so without the second
  entry the big-core nubs never appear and `startAll` times out.
- Both clusters use `cluster-type=0` (SMP); the ADT `die-cluster-id` is
  informational and is not used by the scheduler.

### Kernel: `xnu/patches/0125-dreamlte-8core.patch`

This is a separate patch applied after `0124-dreamlte-s8.patch`. It changes
two files:

1. `osfmk/arm64/machine_routines.c`, topology parse:
   - forces `cpu->cluster_id = 0` for every `DREAMLTE` CPU after the MPIDR
     derivation, so Mongoose and A53 share logical cluster 0;
   - records the physical cluster in `cluster_phys_to_logical[]` even when it
     reuses an existing logical cluster, keeping `cluster_offsets` and the
     max-physical-id bookkeeping correct.
2. `iokit/Kernel/arm/SweetCPU.cpp`:
   - one-time Mongoose cluster power-up before the first big core;
   - per-core `DD<aff0>` write between the PMU power-up and the second
     `PSCI CPU_ON`.

### Scheduler / pset

`A5XELTE.h` (also used by this board) does not define `__ARM_AMP__`, so XNU is
a CLUTCH build, not EDGE. In that configuration each logical cluster becomes
its own `PSET_SMP` in `pset_node0`. With the original two-cluster ADT the
second pset makes the CLUTCH scheduler re-take `pset0`'s ticket lock on the
boot CPU while `startAll` waits for the first secondary:

```
panic: Ticket lock owned by thread
pset0 = 0xfffffff007b74780, sched_lock = 0xfffffff007b74880
osfmk/kern/lock_ticket.c:143
```

The `cpu_signal failed in DebuggerXCallEnter` lines are effects of that
deadlock, not the cause. Forcing logical cluster 0 gives
`topology_info.num_clusters == 1`, `max_cluster_id == 0`, one `pset0`, and a
shared `cluster->cpu_mask`; `pset_find(0)` reuses `pset0` for all eight CPUs.

### Mongoose power sequence

From Samsung's `pmucal_cpu_exynos8895.h` `cluster0_on` (also reproduced in
Floppikrob's `shim/dreamlte/smp_probe.c`):

| step | register | action |
| --- | --- | --- |
| cluster Q-channel | PMU `0x16480000` + `0x3c20` | set bit0; poll `0x3c24` bit0 |
| cluster clock stop | PMU + `0x45c0` | set bit0; poll `0x45c4` bit0 |
| cluster DD4 | `0x16840000` + `4 * 0x400` | set bit0 |
| sequencer option | PMU + `0x2488` | clear bit0 |
| core power | PMU + `0x2000 + ((Aff1 << 2 | Aff0) * 0x80)` | `LOCAL_PWR_CFG = 0xF`; poll status +4 |
| core DD | `0x16840000` + `Aff0 * 0x400` | set bit0 |
| start | PSCI `CPU_ON` (`0xC4000003`) | second call, after the steps above |

`SweetCPU` already performs the first `CPU_ON`, the PMU `LOCAL_PWR_CFG`
`0 -> 0xF` edge and the second `CPU_ON`; `0125` adds the cluster steps and the
per-core DD write. The donor probe never successfully started a Mongoose core,
so hardware confirmation is still missing.

### GIC / IPI

- GIC-400: distributor `0x10201000`, CPU interface `0x10202000`.
- Virtual timer PPI 11 = INTID 27 (ADT `interrupts` on the timer node).
- `A5_BOOT_MPIDR = 0x100`, `SWEET_SMP_MAX_CPUS = 8`.
- SGIs are routed with the physical MPIDR: `ml_cpu_signal_type()` compares
  `MPIDR_AFF1` and writes `S3_5_C15_C0_0` (same cluster) or the cluster-target
  form (different cluster). Forcing the logical `cluster_id` to 0 does not
  change this routing; IPIs still reach the right physical cluster.
- `ml_get_cluster_number()`/`ml_get_cluster_number_local()` return the logical
  cluster used for `cluster_offsets`; `cpu_signal`/`ml_cpu_signal` keep using
  the physical MPIDR.

## Build recipe

```sh
# ADT (1792 MiB; same ADT works for cpus=4 and cpus=8)
python tools/mkadt_dreamlte.py --device dream2lte --canvas 1440x2960 \
  --dram-mib 1792 out/dream2lte-1792m.adt

# payload: the 0127 CI kernel is used for both 4- and 8-core images
python tools/mkpayload.py out/ci-xnu-47900990551/kernel.development.a5xelte \
  out/dream2lte-1792m.adt out/payload-0127-c4b-1792m.bin \
  --cmdline "<boot args above, cpus=4>"
python tools/mkpayload.py out/ci-xnu-47900990551/kernel.development.a5xelte \
  out/dream2lte-1792m.adt out/payload-0127-c8-1792m.bin \
  --cmdline "<boot args above, cpus=8>"

# Samsung BOOT image
python tools/dreamlte_mkboot.py BOOT-stock-dream2lte.img \
  shim/dreamlte/out/Image out/payload-0127-c4b-1792m.bin \
  out/BOOT-dream2lte-0127-c4b-1792m.img
```

Kernels come from the `xnu` workflow (id `442758723`, `macos_version=13.5`,
`kernel_config=DEVELOPMENT`, `machine_config=A5XELTE`). On 2026-12-07 the
`macos-15-intel` pool stopped starting jobs: every run, push or dispatch, ended
`startup_failure` with zero jobs after 1-2 minutes, while `shim` (Linux) and
`xnu` on `macos-15` (arm64) ran normally, and Actions permissions still read
`enabled`. So dispatch with `-f runner=macos-15`; arm64 waits ~2.5 minutes for a
runner and builds in ~10 minutes. The current build is run `47900990551` on
commit `c3512a7`; its `xnu-kernel` artifact is `kernel.development.a5xelte`
(SHA-256 `8624a0b9d6399ab5241bd7d94f6b9ad90bd8fc7a13feeafd79c6d3e19a24a8be`)
plus the LSE scan. The 0126 kernel is in `out/ci-xnu-47852577893/`.
The older 8-core-only build was run `47821647485` on commit `5cb1a21`
(`kernel.development.a5xelte`, SHA-256
`5f4ef57a455162bd6f5cb96fcfbf44806a4ca2a5b6885520125a9bb275273e88`).

The LSE scan reports one hit in `<K256>`; the same hit is present in the
flashed `fts3` and older `fts2` kernels, so it predates `0125` and is treated
as a data-vs-code false positive rather than a new ARMv8.1 instruction.

Flashing (TWRP, one image at a time):

```sh
adb push out/BOOT-....img /tmp/BOOT.img
adb shell "dd if=/tmp/BOOT.img of=/dev/block/by-name/BOOT bs=1M && sync"
# readback: dd ... bs=2048 count=8199 | head -c <image size> | sha256sum
```

## S8Bench.app (diagnostics + IPA installer)

Source: `tools/s8bench/main.m` (Objective-C, no `.xcodeproj`),
`Info.plist`, `entitlements.plist`; CI: `.github/workflows/build-s8bench.yml`.
Workflow run `47858680961` on `macos-15-intel` succeeded (job
`146766519361`). Artifacts were copied to `out/apps/`:

| file | SHA-256 |
| --- | --- |
| `out/apps/S8Bench.ipa` | `b8c0bee35d69e6489f7dd7aef32c8c3fc60e561855ac4c3aa43d9dced64fb52b` |
| `out/apps/S8Bench.app.zip` | `b2e4007a7ead3555146d1f219b41f54835ba32673e5de5e68c668ca09cf44f9a` |
| `out/apps/S8Bench.app/S8Bench` (arm64 `MH_EXECUTE`) | `2a43adf9f84a18a2c56b3db82b340de951790c858820213563e130a0b5a3085f` |

Tabs: System (per-core `host_processor_info`, RAM/compression, uptime, panel,
Metal), UI & Render (CADisplayLink FPS, gradient/blur/20 shadow cards/texture),
Touch & Metal (full-screen multitouch grid with coordinates and trails, MTKView
triangle), Hardware & I/O (battery + IOPS, en0/network/Wi-Fi, volume and lock
notifications, camera discovery/preview), IPA Installer (document picker or
`/var/mobile/Documents/IPA`, built-in zip extractor, copy to `/Applications`,
`chmod 0755`, ad-hoc `codesign`, `LSApplicationWorkspace` + `uicache`).

TWRP 3.7.1 (kernel 4.4.302) has no `hfsplus` driver, so the app cannot be
copied while the phone is in recovery. `tools/dreamlte/install-s8bench.ps1`
edits the root image offline in the ASoftware helper VM (Linux `hfsplus`),
then the image is flashed back to `USERDATA`. It also deletes
`com.apple.Accessibility.plist` and `com.apple.UIKit.plist` from
`/private/var/mobile/Library/Preferences` (the stuck Larger Text state) and
renames the LaunchServices csstore so SpringBoard registers the icon.

```powershell
# 1. copy the pristine root, then install S8Bench.app and reset the prefs
tools\dreamlte\install-s8bench.ps1 -From E:\hakios\ios16-root.img -Image E:\hakios\ios16-s8bench.img

# 2. per-chunk manifest of the edited image
python tools\dreamlte\chunk-manifest.py E:\hakios\ios16-s8bench.img E:\hakios\s8b.json 32

# 3. flash USERDATA only (TWRP; each 32 MiB chunk is SHA-256 verified)
tools\dreamlte\flash-chunks.ps1 -Image E:\hakios\ios16-s8bench.img -Manifest E:\hakios\s8b.json
```

Step 1 needs 16 GiB free next to the target; it never writes `-From`. (~20 GiB
is comfortable: the pristine base has 374 of 512 32-MiB chunks with data, so
the write is 11.7 GiB plus the readback verification.) It also clears the
stuck Display Zoom, because the clean root has no
`com.apple.UIKit.plist`/`com.apple.Accessibility.plist`. The helper job was
tested end to end on a 512 MiB synthetic HFS+ image: the app lands at
`/Applications/S8Bench.app` (directory 0775 root:admin, binary 0755, files
644), both pref files are gone, the csstore is renamed `*.stale`, and
`fsck.hfsplus -n` is clean before and after. Reflashing `USERDATA` resets the
current iOS state, so confirm before step 3.

## Next stage

1. Recover the display: reset the stuck Display Zoom by flashing a clean
   USERDATA (pristine base + S8Bench) once there is space for the 16 GiB image.
   Then boot `out/BOOT-dream2lte-0127-c4b-1792m.img` and confirm the 1440x2960
   BGRA path presents. After that flash `out/BOOT-dream2lte-0127-c8-1792m.img`
   and confirm all eight CPUs check in (`startAll`/`ml_processor_register`), no
   ticket-lock panic, and the Mongoose cluster QCH/CLKSTOP/DD4/sequencer log
   values.
2. Test a respring (Larger Text), app launches and touch on the 4-core image;
   then retry the 2 GiB window to see whether the respring panic is gone.
3. Install S8Bench: confirm the USERDATA reflash is acceptable, run
   `tools\dreamlte\install-s8bench.ps1` on a copy of `E:\hakios\ios16-root.img`
   and flash it with `flash-chunks.ps1`. Check the icon, that it launches, and
   that the Larger Text prefs are back at defaults.
4. 720x1480 render target: rebuild the kernel for the smaller internal panel
   geometry and keep the surface pixel-exact (`sweetfb_native=1` semantics,
   correct stride and scaling); touch must remain pixel-exact.
5. Mali-G71 MP20 GPU: evaluate Panfrost plus EAGL from
   `wardevsa/ios-a5xelte` branch `herolte`, or the mali-native path in
   `oosexgang/xnu-kernel-mtk-helio`.
6. Record run IDs, readback SHA-256 values and panel photographs in
   `DREAM2LTE_PROGRESS.md` after each hardware test.

## Not yet verified

- `BOOT-dream2lte-0127-c4b-1792m.img` is flashed and read back byte-identical.
  Its boot was observed: the console is muted (0127 works) but the panel is
  black because USERDATA is stuck in Display Zoom, so no BGRA layer is
  presented.
- The 8-core 0127 image is built but not flashed. The Mongoose cluster power
  and per-core DD sequence is still vendor-derived.
- The 0126 alignment fix is in the flashed kernel; a respring under the 1792
  MiB window has not been repeated since.
- The S8Bench helper job is tested on a synthetic image, not yet on the real
  16 GiB root (that step needs the destructive `USERDATA` reflash).
