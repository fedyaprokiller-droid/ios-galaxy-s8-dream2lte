# Galaxy S8+ (SM-G955F, dream2lte) - iOS 16.7.16 bring-up progress

Last updated: 2026-12-07. Branch `main`, commit `b32631f` (previous `1362720`).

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
- A 2 GiB DRAM window (`0x80000000`) boots the same userland, but a respring
  (Larger Text) dies in `write_pte_fast` with an unaligned PTE.
- 1984 MiB (`0x7C000000`) still panicked on reboot with the same
  `write_pte_fast` failure, so merely reducing the window by 64 MiB is not
  enough.
- 1792 MiB (`0x70000000`) is the new target: the managed window ends exactly
  at `0x8F000000`, so the trampoline page is outside managed RAM.
- 8-core bring-up is implemented (ADT layout + kernel patch `0125`); the
  separate 8-core kernel built in CI but has not run on hardware yet.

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

## Images in `out/`

All BOOT images are Samsung v0 images built from the stock dream2lte header/DT
(page 2048, loader 60416 B, DT 229376 B). The 1792 MiB 4-core payload is
16496160 B and the 8-core one is 16496208 B, so both images are 16789520 B.

| image | cores | DRAM | console | SHA-256 |
| --- | --- | --- | --- | --- |
| `BOOT-dream2lte-fts3-c4b-1792m.img` | 4 | 1792 MiB | `sweetfb_hz=30` | `59f4499c26d98c2c2f3ada910ecb4776d3b834672c1589c7d2d789121cbd0c2b` |
| `BOOT-dream2lte-fts3-c8-1792m.img` | 8 | 1792 MiB | `sweetfb_hz=30` | `ddb6487765ae943af1af516c5c2d31e858652efc67a34ee9419070c54efd02d6` |
| `BOOT-dream2lte-fts3-c4b-1984m.img` | 4 | 1984 MiB | `sweetfb_hz=30` | `e491f89727b8fe6e928073b9b225c4a8abe9d21bc758c3f8845b384b75b4a91e` |
| `BOOT-dream2lte-fts3-c4b-2g.img` | 4 | 2048 MiB | `sweetfb_hz=30` | `57766c7eb82c604ce905fac8f970175361d6c81d8017e9c651f4a0bef1fd90db` |
| `BOOT-dream2lte-fts3-c4b-1g.img` | 4 | 1024 MiB | `sweetfb_hz=30` | `f15b9d83960798b7a5e16bc1e82f82fe2cdce88252f6a7da9ad0dd994a7ec385` |
| `BOOT-dream2lte-fts3-c4b-2g-x.img` | 4 | 2048 MiB | `sweetfb_hz=30` | `250cee6bb4c6b117d62b5c0566a16c8ee9328742da405b9571f803f4a1ec42d1` |
| `BOOT-dream2lte-fts3-c4b.img` | 4 | 512 MiB | 60 Hz | `16acf26465265c9b34eb490c6ff8f16d644cfc3e716c48936143979f54125311` |
| `BOOT-dream2lte-fts3-c8.img` | 8 | 512 MiB | 60 Hz | `fb0b35e906a92af1234cce9938dd0bb52f114b790e3122335e7baeeb8ca7af97` |
| `BOOT-dream2lte-fts3-c8b.img` | 8 | 512 MiB | 60 Hz | `8e2da623f4acf38e12693eb891823d5d1dd7a56eaa1cb28cb7457d188b033d33` |
| `BOOT-dream2lte-fts3-c8-1984m.img` | 8 | 1984 MiB | `sweetfb_hz=30` | `3fbdde0edec221de6bda435b4c62b226e9430918631360b41b60fea11fbcfdb8` |

Status:

- `fts3-c4b-1792m` is flashed to `by-name/BOOT` (`sda7`) from TWRP and the
  16 789 520-byte readback matched SHA-256 `59f4499c…c0c2b`; it has not been
  booted yet. `fts3-c8-1792m` is built and verified locally, not flashed. Both
  use `dram-base=0x880000000`, `dram-size=0x70000000`, `sweetfb_hz=30` and
  `vm_compression_limit=1048576`; the 8-core one additionally uses the CI
  kernel from run `47821647485` (kernel SHA-256
  `5f4ef57a455162bd6f5cb96fcfbf44806a4ca2a5b6885520125a9bb275273e88`).
- `fts3-c4b-1984m` panicked on reboot (`write_pte_fast`,
  `ptep=0xffffff80a8136900`, `mem_sz=0x794c0000`, page 0 ppn `0x220c3b`).
  The 8-core 1984 MiB image `fts3-c8-1984m` is kept for reference but was not
  tried. Both 1984 MiB images include the `0x8F000000` trampoline page.
- `fts3-c4b-2g` booted the userland and later panicked on a respring;
  `fts3-c4b-1g` and `2g-x` are fallbacks.
- `fts3-c4b`/`fts3-c8`/`fts3-c8b` are the 512 MiB bring-up images from the
  previous boot sessions. `c8b` demonstrated the 8-core scheduler panic.
- The 8-core image uses the same ADT, `dram-base`/`dram-size` and boot args as
  the 4-core image; only `cpus=8`, the CI kernel and the hashes differ.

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

# payload: existing kernel for 4 cores, CI kernel for 8 cores
python tools/mkpayload.py KERNEL out/dream2lte-1792m.adt \
  out/payload-fts3-c4b-1792m.bin --cmdline "<boot args above>"

# Samsung BOOT image
python tools/dreamlte_mkboot.py BOOT-stock-dream2lte.img \
  shim/dreamlte/out/Image out/payload-fts3-c4b-1792m.bin \
  out/BOOT-dream2lte-fts3-c4b-1792m.img
```

The 8-core kernel comes from the `xnu` workflow (id `442758723`,
`macos_version=13.5`, `kernel_config=DEVELOPMENT`,
`machine_config=A5XELTE`). Two `macos-15` (arm64) attempts were cancelled
after 15 minutes with "The job was not acquired by Runner of type hosted" and
a GitHub notice about macOS arm64 capacity, so the workflow now has a `runner`
input that defaults to `macos-15-intel`; cross-building the arm64 kernel on
x86_64 is unaffected. The successful build is run `47821647485` on commit
`5cb1a21`; the `xnu-kernel` artifact contains `kernel.development.a5xelte`
(SHA-256 `5f4ef57a…3e88`) plus the LSE scan.

The LSE scan reports one hit in `<K256>`; the same hit is present in the
flashed `fts3` and older `fts2` kernels, so it predates `0125` and is treated
as a data-vs-code false positive rather than a new ARMv8.1 instruction.

Flashing (TWRP, one image at a time):

```sh
adb push out/BOOT-....img /tmp/BOOT.img
adb shell "dd if=/tmp/BOOT.img of=/dev/block/by-name/BOOT bs=1M && sync"
# readback: dd ... bs=2048 count=8199 | head -c <image size> | sha256sum
```

## Next stage

1. Boot the flashed 4-core 1792 MiB image. On the panel: confirm a normal boot,
   then a respring (Larger Text) and a few app launches. The PTE panic must not
   return. If it still does at 1792 MiB, the size theory is wrong and the next
   step is to symbolicate the new `pmap.c:621-623` site and inspect the PTE
   group arithmetic rather than shrinking RAM further.
2. Flash the 8-core 1792 MiB image. Confirm all eight CPUs check in
   (`startAll`/`ml_processor_register`), no ticket-lock panic, and that the
   Mongoose cluster power-up log line reports the expected QCH/CLKSTOP/DD4
   values. Test touch and a respring.
3. 720x1480 render target: this cannot be done payload/ADT-only. Rebuild the
   kernel for the smaller internal panel geometry and keep the displayed
   surface pixel-exact (`sweetfb_native=1` semantics, correct stride and
   scaling). Touch coordinates must stay pixel-exact after the change.
4. Mali-G71 MP20 GPU: evaluate Panfrost plus EAGL from
   `wardevsa/ios-a5xelte` branch `herolte`, or the mali-native path in
   `oosexgang/xnu-kernel-mtk-helio`. Both need a kernel-side DRM/GPU driver
   and userspace GLES; neither is wired up yet.
5. Record the run IDs, exact readback SHA-256 values and panel photographs in
   `DREAM2LTE_PROGRESS.md` after each hardware test.

## Not yet verified

- The 4-core 1792 MiB image is flashed and readback-verified, but it has not
  been booted/tested yet; the 8-core 1792 MiB image has not been flashed.
- The 8-core kernel builds successfully but has never run; the 8-core image has
  not been flashed.
- The Mongoose cluster-power and per-core DD sequence is from the vendor
  kernel and the loader probe; it has not been observed working.
- The exact PTE-group failure is still unexplained: the 2 GiB address had
  `ptep & 0x1f == 0x08`, while the reported 1984 MiB address
  `0xffffff80a8136900` is 32-byte aligned. The 1792 MiB window is a targeted
  experiment (trampoline page outside managed RAM), not a proven fix.
