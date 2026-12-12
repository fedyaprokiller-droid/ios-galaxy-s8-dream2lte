# GPU Stage 3: Mali-G71 on Exynos 8895 through Panfrost

Status: plan, written 2026-12-12 after reading the S9+ reference port
(`refs/ios-s9plus-exynos`, `danstronics/ios-s9plus-exynos`, G965F /
Exynos 9810 / Mali-G72) and the vendor 8895 kernel tree
(`refs/exynos8895`, `exynos8895/android_kernel_samsung_universal8895`,
lineage-19.1, `arch/arm64/boot/dts/exynos/exynos8895*.dtsi`).

## 1. What we already have

Our kernel (`iokit/Kernel/arm/SweetMaliGPU.cpp`, patches 0135/0136):

- gated behind `dreamgpu=1`; a normal boot never touches the GPU block;
- forces the G3D clock gates open, runs Samsung's pmucal `g3d_on[]`
  sequence, waits for the power-switch ack, reads the ID/feature
  registers, then restores the bootloader's power state;
- user client selectors: 0 read32, 1 write32, 2 powerOn, 3 powerOff,
  4 mapCmd, 5 info, 6 cmdPage over a 64 KiB shared buffer.

Measured on the phone (0135):

| item | value | meaning |
| --- | --- | --- |
| GPU_ID | `0x60a00001` | arch 6, rev 0xA, product 0 = Mali-G71 (Bifrost gen1) |
| L2_FEATURES | `0x07130206` | |
| TILER_FEATURES | `0x00000809` | |
| MEM_FEATURES | `0x00000301` | |
| MMU_FEATURES | `0x00002830` | VA 48 bits, PA 40 bits |
| JS_PRESENT | `0x00000007` | 3 job slots |
| pd-g3d | `cfg 0xf status 0xf` at first boot | the loader usually leaves it on |

Display: DECON scans out IDMA0 from the panel buffer at `0xcc000000`
(0142), and `present()` copies each full-screen layer there in 8.0 ms of
a 16.7 ms frame (0143). There is no GPU-to-panel path yet.

## 2. The reference architecture

`core/drivers/gpu/hakios.mali.c` (97 KB) brings the GPU up and hands it
to `core/drivers/gpu/hakios.mali.cpp` (32 KB), an IOKit service named
`HakiosMali` that **speaks Linux panfrost's DRM request interface**:
a request number is the user-client selector, the structure is passed
in and back. A userspace program that knows panfrost's DRM ioctls needs
only the service name changed.

Reference pluses that matter for porting:

- it is a rename of `RedwoodMali` from `oosexgang/hakios-mt6768`
  (Mali-G52, MediaTek MT6768), i.e. already one port away from another
  SoC, and its G52/G72 split is exactly the "GPU-generic vs SoC" line
  we need for G71;
- the GPU-generic half is Panfrost's own bring-up: reset, L2 power,
  tiler power, shader cores, address space 0 and the GPU page tables,
  job chains, waits - all keyed to `panfrost_regs.h` and the same on
  G71 as on G72 for what it uses;
- no firmware, no shader compiler in the kernel;
- coherency is off (`COHERENCY_ENABLE = 31` after every reset): the CPU
  cleans its cache around job pages and page tables, and program
  buffers are wired and write-combined (`hakios.mali_cpu_cache.h`).

Known limits of the reference (do not expect more from a first port):

- no per-program address space, no interrupts (polling with 200 us
  sleeps), no fd-shared buffers;
- jobs run one at a time from a kernel thread;
- it reports real GLES through Mesa/Panfrost, but "sustained 60 FPS is
  not established" and heavy blur/widget scenes stall.

## 3. SoC numbers: 9810 (reference) vs 8895 (ours)

| block | 9810 / star2lte | 8895 / dream2lte | source |
| --- | --- | --- | --- |
| GPU registers | `0x17500000`, `0x5000` | `0x13900000`, `0x5000` | vendor DT `mali@13900000` |
| JOB / MMU / GPU IRQ | SPI 282 / 281 / 283 | SPI 60 / 61 / 59 | vendor DT `interrupts` |
| CMU_G3D | `0x17400000` | `0x13800000`, `0x8000` | 0135, `SFR_BLOCK(G3D, 0x13800000)` |
| PMU config / status | `+0x4040` / `+0x4044` of `0x14060000` | `+0x40e0` / `+0x40e4` of `0x16480000` | 0135, `pmucal_local_exynos8895.h` |
| power mask | `0xF` | `0xF` | both |
| supply | S2MPS18 BUCK6 via ACPM | S2MPS17 BUCK6 `vdd_g3d` via ACPM | vendor DT |
| DVFS table | 572/546/455/338/299/260 MHz | 839/764/683/572/546/455/385/338/260 MHz | vendor DT |
| SYSMMU | none used (GPU MMU only) | none used (GPU MMU only) | both DT |

Consequences:

1. **Power and gates are already solved** in our 0135 code - reuse it
   verbatim instead of the reference's 9810 ACPM/BUCK6 code.
2. **Clock rates**: the reference programs PLL_G3D (PLL_1018X) because
   S-Boot leaves the GPU at 260 MHz and panfrost faulted below 955 mV.
   On our phone the 0135 probe found the domain already on; the first
   bring-up should **not touch PLL or voltage at all** and run at
   whatever S-Boot set, then add a rate step only if the GPU proves it
   needs one. That removes the most dangerous part (two 9810 kernels
   hung when they touched the rail before reading the GPU).
3. **Interrupts stay off** in the first port: the reference polls, and
   our existing service has no IRQ plumbing. GIC SPI 60/61/59 are for
   later (they would also let us drop the 200 us sleeps).

## 4. What to change in the reference kernel code

GPU-generic, copy with at most a register-name check:

- reset / L2 / tiler / core power-on sequence (`GPU_CMD`, `L2_CONFIG`,
  `SHADER_PWRON`, `TILER_PWRON`, `PWR_KEY`, `PWR_STATUS`);
- address space 0 and the GPU's own page tables (`MMU_AS0`,
  `MMU_DTE_ADDR`, `MMU_COMMAND`, `MMU_PAGE_FAULT_*`), `hakios.mali_va.h`;
- buffer bookkeeping, job chain queue, the "one job at a time" thread,
  fences and waits;
- the DRM request surface in `hakios.mali.cpp` and its structures.

SoC-specific, replace:

- MMIO base/size and the `ml_io_map` call: `0x13900000` / `0x5000`;
- the power-on: call our existing `pmucal` g3d sequence instead of the
  9810 PMU/ACPM code, keep it behind the same boot arg;
- clock setup: **delete** it for the first port (see 3.2);
- IRQ numbers: 60/61/59 if interrupts are ever added;
- the IOSurface-type requests 0x7c-0x7f: our surfaces are `IOSurface`
  objects from `SweetSurface`, not the reference's; map them the same
  way `SweetFramebuffer` already gets `kernelAddress()`/`offset`.

G71 vs G72 checks (all inside panfrost's own knowledge, but verify):
`JS_PRESENT = 7` gives 3 job slots on both; tiler heap and
`TILER_FEATURES` differ in the low bits (`0x809` here) and G71 needs
panfrost's "bifrost gen1" quirks; `MMU_FEATURES = 0x2830` matches the
reference's 9810 value at the same field widths, so the page-table
layout is unchanged.

## 5. Milestones

1. **No phone.** Extract the GPU-generic half of `hakios.mali.c` into
   our tree as `iokit/Kernel/arm/SweetMali.cpp` (+ `SweetMali.h`),
   with the 8895 numbers above and our 0135 power sequence. Keep it
   behind `dreamgpu=1`; refuse to start if `GPU_ID` is not
   `0x60a00001`.
2. **No phone.** Implement only the read-only subset of panfrost's
   requests first: `GET_PARAM`, `GET_BO_OFFSET` for a buffer we create
   ourselves, `MMAP_BO` of a wired buffer. Verify by building and
   booting; no jobs yet.
3. **Phone.** Probe boot: service starts, logs params, powers the
   domain off on unload (`clientClose`). If the domain or a gate write
   is wrong the boot hangs - that is the one known risk; flash 0143
   (no `dreamgpu`) to recover.
4. **Phone.** First job: a `CLEAR`/`WRITE_VALUE`-class job into a
   256x256 RGBA buffer, waited by the fence with a timeout, then read
   back by the CPU with `CleanPoC_DcacheRegion` + `Invalidate` around
   the buffer. Success = expected pattern in the buffer, no fault bits
   in `GPU_FAULT_STATUS`.
5. **Phone.** Triangle into an `IOSurface` (Bifrost shader binaries are
   produced offline by Mesa; for this step use a precompiled blob),
   then present it through the existing DECON path (IDMA0 base + 1472
   stride + cache clean) and photograph the screen.
6. **No phone, then phone.** Build Mesa 26 panfrost for arm64 iOS
   userland with the reference patches (`panfrost-darwin.patch`,
   `panfrost-pack-pointer.patch`, `mali-drmshim`) and run their
   `starlte-g72-tri`-style test against our service.
7. **Later.** GLES interposition for SpringBoard/backboardd (EAGL shim),
   then the AIR->NIR front end and a `_MTLDevice` bundle for the
   compositor (the reference's part A/B). PosterBoard, lockscreen and
   Minecraft all sit behind this step.

## 6. Risks

- Touching a powered-off Mali or a closed CMU gate stalls the APB/AXI
  bus (documented in the reference and in our 0135): every step stays
  behind `dreamgpu=1` and reads the power status first.
- Cache coherency: the GPU does not snoop; forgetting a clean before a
  job or an invalidate after it produces plausible garbage, not a
  crash. Always log a checksum of the read-back.
- Job timeout must be bounded (the reference polls with a limit); a
  stuck job otherwise needs a forced reboot.
- 9810's "raise the rail before the first register read" lesson: keep
  our proven power sequence, do not copy theirs.

## 7. Licensing

The reference kernel files are under APSL 2.0 (derived from Apple's XNU
via HakiOS), its tools/scripts under MIT; Mesa/Panfrost is MIT. Keep
the NOTICE text of `hakios.mali.c`/`hakios.mali.cpp` in any file we
derive from them, and list the origin in `DREAM2LTE_PROGRESS.md`.

## Appendix: function map of the reference `hakios.mali.c`

69 top-level functions; the split below is what milestone 1 has to
respect (line numbers are from the reference file at
`refs/ios-s9plus-exynos/core/drivers/gpu/hakios.mali.c`).

**SoC-specific, replace with our 0135 code (do not copy):**

| function | line | what it does on 9810 |
| --- | --- | --- |
| `pll_say` / `pll_is` / `pll_switch` | 798-880 | PLL_G3D rate programming (P/M/S, lock) |
| `rail_read` / `rail_set` / `smc` | 882-948 | vdd_g3d through ACPM/SMC |
| `g3d_off` | 950 | domain off on unload |
| `step_look` / `step_power` / `step_dtzpc` | 1019-1170 | gates, PMU domain, DTZPC handshake |

**GPU-generic, candidate for direct reuse (Bifrost):**

| function | line | what it does |
| --- | --- | --- |
| `rd` / `wr` / `wait_for` / `pause_us` | 397-436 | MMIO helpers, bounded polling |
| `gpu_reset` | 512 | soft reset of the GPU core |
| `gpu_cores_on` | 535 | L2/tiler/shader power-on and `PWR_STATUS` wait |
| `run_write_job` | 566 | the first, self-checking "write value" job |
| `as0_update` | 599 | MMU address space 0 config |
| `pt_four_levels` / `pt_transcfg` / `table_of` / `pt_page` / `pt_below` | 657-732 | page-table format helpers |
| `map_page` / `unmap_pages` | 733-797 | page table population and TLB |
| `step_gpu` / `step_reset` / `step_cores` | 1171-1275 | the bring-up steps around them |
| `step_job_identity` / `step_job_tables` / `step_serve` | 1276-1354 | identity job, table jobs, handing over to the service |
| `wait_job` | 1355 | fence wait with a timeout |
| `hakios_mali_map` / `_ready` / `_parameter` / `_address` / `_unmap` / `_mapped` | 1474-1624 | the API `hakios.mali.cpp` calls |
| `walk_tables` / `hakios_mali_submit` | 1625-1719 | job chain submit and table walk for logging |

**Policy, our choice to keep or drop:**

| function | line | note |
| --- | --- | --- |
| `gov_*` (frame/level/window), `pll_mhz` | 1720-1907 | DVFS governor; not needed for the first port |
| `mali_worker` / `mali_thread` / `hakios_mali_enqueue` / `_wait` | 1933-2147 | one-job-at-a-time worker thread and queue |
| `hakios_mali_init` | 2148 | wires the above together |

Reading order for the port: `step_look` -> `step_power` -> `step_gpu`
-> `gpu_reset` -> `gpu_cores_on` -> `as0_update` -> `map_page` ->
`run_write_job` -> `step_serve` -> `hakios_mali_submit`.

## Progress log

- **2026-12-12** - milestone 1 partly done as patch 0144
  (`xnu/patches/0144-dreamlte-mali-first-job.patch`): `maliSelfTest()`
  in `SweetMaliGPU.cpp`, `dreamgpu=1 sweetmali=1`.  It does the reset,
  the L2/shader/tiler power-on, address space 0 in identity mode and one
  `WRITE_VALUE` job into a physically contiguous 16 KB page, with every
  wait bounded; the job descriptor is copied from the reference's
  `run_write_job`.  No PLL/voltage write.  Compile check running on CI.
