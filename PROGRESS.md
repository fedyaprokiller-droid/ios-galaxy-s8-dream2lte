# Galaxy S8+ (SM-G955F, dream2lte) - iOS 16.7.16 bring-up progress

Last updated: 2026-12-07. Branch `main`, commit `2fc83d0` (previous `f3c7ca3`).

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
  CI run `47852577893` built it; the two 1792 MiB images have been rebuilt but
  not yet flashed.
- 8-core bring-up is implemented (ADT layout + `0125`); the new kernel also
  contains 0126, but no 8-core configuration has run on hardware yet.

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

## Images in `out/`

All BOOT images are Samsung v0 images built from the stock dream2lte header/DT
(page 2048, loader 60416 B, DT 229376 B). The first 0126 payload is 16496288 B,
so both new images are 16789520 B.

| image | cores | DRAM | kernel | SHA-256 |
| --- | --- | --- | --- | --- |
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
  16 789 520-byte readback matched SHA-256 `59f4499c…c0c2b`. It **panicked at
  boot** in `write_pte_fast` (`ptep=0xffffff80a763d28`, `ptep & 0x1f == 8`,
  `mem_sz=0x6d4e0000`), so the 0x8F000000 trampoline theory is dead.
- `BOOT-dream2lte-0126-c4b-1792m.img` and `…-0126-c8-1792m.img` were rebuilt
  from the successful `xnu` run `47852577893` (kernel SHA-256
  `88a09548e7141e668aeff3a2d15b08cc33ad8c7d4ae11d052af313f574455904`) and are
  **built, not yet flashed**. They use `dram-base=0x880000000`,
  `dram-size=0x70000000`, `sweetfb_hz=30` and
  `vm_compression_limit=1048576`; the only difference is `cpus=4` vs `cpus=8`.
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

# payload: the 0126 CI kernel is used for both 4- and 8-core images
python tools/mkpayload.py out/ci-xnu-47852577893/kernel.development.a5xelte \
  out/dream2lte-1792m.adt out/payload-0126-c4b-1792m.bin \
  --cmdline "<boot args above, cpus=4>"
python tools/mkpayload.py out/ci-xnu-47852577893/kernel.development.a5xelte \
  out/dream2lte-1792m.adt out/payload-0126-c8-1792m.bin \
  --cmdline "<boot args above, cpus=8>"

# Samsung BOOT image
python tools/dreamlte_mkboot.py BOOT-stock-dream2lte.img \
  shim/dreamlte/out/Image out/payload-0126-c4b-1792m.bin \
  out/BOOT-dream2lte-0126-c4b-1792m.img
```

Kernels come from the `xnu` workflow (id `442758723`, `macos_version=13.5`,
`kernel_config=DEVELOPMENT`, `machine_config=A5XELTE`). Two `macos-15` (arm64)
attempts were cancelled for lack of hosted runners, so the workflow defaults to
`macos-15-intel`; cross-building the arm64 kernel on x86_64 is unaffected. The
current build is run `47852577893` on commit `06034c1`; its `xnu-kernel`
artifact is `kernel.development.a5xelte` plus the LSE scan.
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

Install through TWRP while the iOS root is unmounted (only `USERDATA`/`sda28`):

```sh
# 1. push the signed bundle
adb push out/apps/S8Bench.app /tmp/S8Bench.app

# 2. mount the iOS HFS+ root, copy, fix ownership/mode, sync
adb shell "mount -t hfsplus -o rw /dev/block/by-name/USERDATA /mnt && mkdir -p /mnt/Applications && rm -rf /mnt/Applications/S8Bench.app && cp -a /tmp/S8Bench.app /mnt/Applications/ && chown -R 0:0 /mnt/Applications/S8Bench.app && chmod 0755 /mnt/Applications/S8Bench.app/S8Bench && sync && umount /mnt"

# 3. boot iOS; installd/SpringBoard scans /Applications and registers the icon
adb reboot
```

If TWRP has no `hfsplus` driver, use `mount -t auto -o rw …` instead. If the
icon is still missing after boot, run `uicache -a` from the iOS root shell;
`S8Bench`'s fifth tab performs the same registration for every IPA it installs.

## Next stage

1. Flash `out/BOOT-dream2lte-0126-c4b-1792m.img` to `sda7`, boot, and record
   the first `write_pte_fast` line (if any). The 0126 checks now print the
   offending VA, so a remaining failure identifies the exact caller.
2. If the 4-core 1792 MiB image boots, test a respring (Larger Text), app
   launches and touch. Then retry the 2 GiB window to see whether the respring
   panic is gone.
3. Flash `out/BOOT-dream2lte-0126-c8-1792m.img`. Confirm all eight CPUs check in
   (`startAll`/`ml_processor_register`), no ticket-lock panic, and the
   Mongoose cluster QCH/CLKSTOP/DD4/sequencer log values. Test touch and a
   respring.
4. 720x1480 render target: rebuild the kernel for the smaller internal panel
   geometry and keep the surface pixel-exact (`sweetfb_native=1` semantics,
   correct stride and scaling); touch must remain pixel-exact.
5. Mali-G71 MP20 GPU: evaluate Panfrost plus EAGL from
   `wardevsa/ios-a5xelte` branch `herolte`, or the mali-native path in
   `oosexgang/xnu-kernel-mtk-helio`.
6. Record run IDs, readback SHA-256 values and panel photographs in
   `DREAM2LTE_PROGRESS.md` after each hardware test.

## Not yet verified

- Neither 0126 BOOT image has been flashed; both are built from the successful
  kernel run and local payloads.
- The 8-core kernel builds and is embedded in `…-0126-c8-1792m.img`, but no
  8-core configuration has ever run on hardware. The Mongoose cluster-power and
  per-core DD sequence is still vendor-derived.
- The PTE-group root cause is established in source (16 KiB software pages over
  4 KiB tables -> `PAGE_RATIO=4`), but the 0126 alignment fix has not been
  tested on the phone yet.
- `S8Bench.app` is ad-hoc signed with platform entitlements for the writable
  iOS root; installation into `/Applications` and icon registration have not
  been exercised on the device.
