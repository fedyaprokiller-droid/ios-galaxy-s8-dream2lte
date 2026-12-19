# Wi-Fi: BCM4361 on the Galaxy S8+ (SM-G955F, Exynos 8895, `dream2lte`)

Status: plan, written 2026-12-12. Reference: the S9+ port
(`refs/ios-s9plus-exynos`, G965F / Exynos 9810 / BCM4361), which reports
association, DHCP, gateway traffic, DNS and SSH working (reconnection
across boots unfinished). Our device facts come from the vendor 8895
kernel tree (`refs/exynos8895`, lineage-19.1).

## 1. The chip and the bus

Both phones use a **Broadcom BCM4361** FullMAC over **PCIe**:

- S9+: endpoint `14e4:441f` (also 0x4361/0x4420/0x4421 accepted by the
  reference), PCIe root complex channel 0, one lane, MSI disabled,
  INTx through the RC's latch.
- Exynos 8895 boards (S8 and S8+): the vendor tree carries `drivers/net/wireless/bcmdhd4361/` and the
  board DT has `wlan { compatible = "samsung,brcm-wlan"; }` on
  `pcie0@116A0000` - the same chip family and the same bus.

So the reference's stage 1 (root complex) and stage 2 (brcmfmac) are the
right base; what changes is the SoC register block and the GPIO pins.

## 2. Exynos 8895 hardware map (from the vendor DT)

`arch/arm64/boot/dts/exynos/exynos8895.dtsi`, node
`pcie0@116A0000`:

| block | address | size | note |
| --- | --- | --- | --- |
| ELBI | `0x116A0000` | `0x1000` | Samsung glue: LTSSM enable, link state, PCS/PMA/MAC resets, Q-channel |
| PHY (PMA) | `0x116D0000` | `0x1000` | common block, transceiver from `+0xC0` |
| PCS | `0x116C0000` | `0x1FC` | PHY PCS |
| SYSREG_FSYS1 | `0x11421044` | `0x30` | PCIe words; the whole sysreg block is `0x11420000` + `0x1200` |
| DBI | `0x11700000` | `0x1000` | DesignWare core, iATU viewport at `+0x900` |
| config window | `0x11BFF000` | `0x1000` | type-0 config requests |
| memory window | `0x11800000` | `0x400000` | endpoint BARs, identity-mapped |
| IRQ | SPI 345 (DT entry) | | INTx, level high |
| lanes / MSI | 1 lane, `use-msi = "false"`, `use-sicd = "true"` | | `ip-ver = 0x889500` |

Pins (board DT `exynos8895-dreamlte_common.dtsi`):

- `PERST#` = **gpj1-2**, active low;
- `WLAN_REG_ON` = **gpj1-3**, high = on;
- `WLAN_HOST_WAKE` = **gpa0-7** (read only);
- the `wlan` node has **no regulator**: both supplies are always-on
  rails, as the reference found on the S9+ ("nothing here writes a
  PMIC").

Differences from the reference's 9810 map that must be substituted:

| item | 9810 (reference) | 8895 (ours) |
| --- | --- | --- |
| config window | `0x127FE000` | `0x11BFF000` |
| SYSREG PCIe words | `0x11411044` | `0x11421044` |
| PHY out of isolation | PMU `0x14060000` + `0x71C` bit 0 | PMU `0x16480000`; the 8895 pmucal has the equivalent sequence - to be located in `pmucal_local_exynos8895.h` |
| `WLAN_REG_ON` | gpg0-5 (PERIC0 `0x10430080`) | gpj1-3 |
| `PERST#` | gpf2-2 (FSYS1 `0x11430020`) | gpj1-2 |
| INTx | SPI 253 | SPI 345 (DT) |
| RC clocks | `CMU_FSYS1 0x11400000` | same block address, verify gate list in `cmucal` |

GPIO controller bases: the 8895 pin banks live in PERIC0/PERIC1/FSYS1;
gpj1 is a PERIC1 bank, gpa0 is ALIVE (`0x14050000` range). The exact
register offsets must be read from the vendor pinctrl DT before the
first write - a wrong GPIO base write is harmless, a wrong *pad* write
is not.

## 3. Reference stack, bottom to top

1. `core/drivers/wifi/hakios.exynos_pcie.c` - stage 1. Brings the RC up
   in steps, all gated behind `wifi_pcie=N`:
   1 read-only look (PMU isolation, CMU gates, Q-channels, pins);
   2 pins as Android sets them (PERST low, CLKREQ to the controller,
   WLAN_REG_ON high, 200 ms);
   3 PHY out of isolation/power-down, core soft reset, PERST high,
   PHY tables (26 MHz ref, Gen2), PCS/PMA/MAC resets, DBI identity, PLL
   lock;
   4 RC setup, LTSSM enabled, poll for L0 (up to `wifi_pcie_tries`);
   5 endpoint through the iATU: vendor/device, class, capabilities, BAR
   sizes, BARs placed - memory decoding off;
   6 memory decoding on and the endpoint handed to stage 2.
   Failure path puts the link back (PERST low, LTSSM off, REG_ON low);
   `hakios_exynos_pcie_quiesce()` on the way back to the loader.
2. `core/drivers/wifi/hakios.brcmfmac.c` - stage 2. Builds Linux's
   brcmfmac object (`core/tools/mk-brcmfmac.sh`, `core/wifi/lx/`) and
   runs `brcmfmac=1..8`: probe/ID, ask for firmware/NVRAM/CLM, download
   to the chip's RAM through BAR1 and start its CPU, first ring command,
   INTx (SPI 253 there), MAC address, station up.
3. `core/drivers/wifi/hakios.sta.c` + `hakios.apple80211.c` +
   `hakios.wlan.cpp` - the station and the Apple80211/IO80211 surface
   that Darwin's `wifid` talks to. This is the part that makes iOS see
   an interface (`en0`) and run its own supplicant.

The reference loads firmware in this order: `fw/brcmfmac4361b2-pcie.bin`
+ `.txt` (NVRAM) + `.clm_blob`, or bcmdhd's names from
`devices/starlte/firmware/wifi`, or **from the phone's own VENDOR
partition at run time** (`hakios_wifi_driver_file()`, `ufs=2`). The MAC
comes from `wifi_mac` or `fw/mac.info` (Android's `/efs/wifi/.mac.info`).

## 4. What our S8+ must supply

- Firmware set from our own phone: mount VENDOR in TWRP and copy
  `/vendor/firmware/*` (bcmdhd4361 names: `fw_bcmdhd*.bin`,
  `nvram*.txt`, `*.clm_blob`, plus `nvram_mfg.txt`). Names must be read
  from the phone, not guessed; keep them out of git (they are
  Broadcom's) and stage them like `install-s8bench.ps1` already does.
- MAC: `/efs/wifi/.mac.info` (EFS is never written, only read) - or
  leave the firmware's own MAC for the first bring-up.
- The 8895 bcmdhd driver tree (`refs/exynos8895/...bcmdhd4361`) is the
  authoritative source for ring layout, firmware names and the
  `dhd_custom_exynos.c` power hooks; use it to check the reference's
  brcmfmac assumptions.

## 5. Milestones

1. **No phone.** Write `SweetPCIe` (IOKit service, `wifi_pcie=N`
   gated): map ELBI/PHY/PCS/DBI/config/memory, read the CMU_FSYS1 gates
   and the PMU isolation bit, log only. This is the 8895 equivalent of
   `wifi_pcie=1` and cannot hang the bus if the gates are closed - it
   must check them before touching ELBI.
2. **Phone.** `wifi_pcie=2`: pins (PERST low, REG_ON high, 200 ms),
   log the pin reads back. A wrong pad can only fail the link.
3. **Phone.** `wifi_pcie=3`: PHY tables + LTSSM, poll for L0. Log
   the LTSSM state history on failure.
4. **Phone.** `wifi_pcie=4`: the endpoint through the iATU (region 0,
   bus 1/dev 0/fn 0): vendor/device (`14e4:441f` on this phone), class,
   header, the BARs as left, capabilities. Read only.
5. **Phone.** `wifi_pcie=5`: size BAR0/BAR2 (all ones, read the mask),
   place them in the 3 MB window at `0x11800000` (the last 1 MB holds
   the config page), decoding still off. Success is one line per BAR.
6. **No phone, then phone.** Build brcmfmac through
   `mk-brcmfmac.sh`-style glue with the reference's Linux-compat layer;
   `brcmfmac=1` (ID via BAR0), `=2` (firmware request from the VENDOR
   copies), `=3` (download + CPU start), `=4` (first ring command).
7. **Phone.** `brcmfmac=5..7`: INTx (SPI 345), MAC, station up; then the
   Apple80211 surface so `wifid` creates `en0`, and DHCP + ping.
8. **Later.** Reconnection across boots, suspend/resume, regulatory CLM,
   then Bluetooth on the same chip (the reference has
   `hakios.bcm4361_bt.c`; our chip is the same combo).

## 6. Risks

- **Bus hang**: reading a closed PCIe block or a powered-down PHY can
  stall the AXI bus, exactly like the GPU. Step 1 must read only gates
  and status, and every later step stays behind `wifi_pcie=N`.
- **DMA/IOMMU**: the 9810 reference clocks its PCIe SysMMU
  (`0x11420000`) and, by default, sets it to pass addresses through
  (`wifi_pcie_mmu_probe` exists because bypass is not always right).
  On 8895 the same block is `sysreg_fsys1` at `0x11420000`; confirm
  whether the BCM4361 sees identity addresses or needs the sysmmu.
- **Firmware ownership**: download through BAR1 must match the chip's
  RAM layout; a wrong image leaves the chip alive but mute.
- **Coherency**: the reference enables I/O coherency bits in
  SYSREG_FSYS1 (`+0x700`) behind `wifi_pcie_coherent=1`; without it,
  ring descriptors need explicit cache maintenance.
- **No regulator**: never write the PMIC for this path; the wlan node
  has none, and the rails are shared.

## 7. Licensing

Reference Wi-Fi drivers are APSL 2.0 (their `drivers/`), the
Linux-compat layer and tools MIT, brcmfmac comes from Linux (GPLv2 /
dual-licensed Broadcom code) and is *linked as an object built outside
the tree* by the reference - keep that separation for us too. Firmware
blobs stay out of the repository.

## Appendix A: the vendor 8895 driver, extracted (2026-12-12)

Source: `refs/exynos8895/pci-exynos.c`, `pci-exynos.h`,
`pci-exynos8895_cal.c` (all from
`exynos8895/android_kernel_samsung_universal8895`, lineage-19.1).  These
are the values our port must use; the reference port guessed the 9810
equivalents.

### PMU, and the happy surprise

`pci-exynos.h` defines `PCIE_PHY_CONTROL 0x071C`,
`PCIE_PHY_CONTROL_MASK 0x1`, applied per channel as
`PCIE_PHY_CONTROL + ch * 4` through the PMU regmap: **the same `0x71C`
offset the S9+ reference uses**, only our PMU base is `0x16480000`
instead of `0x14060000`.  So "PHY out of isolation/power-down" is one
read-modify-write at `0x1648071C`, bit 0 = 1, for channel 0.

`WAKEUP_MASK 0x610`, bit `5 + ch` (`WAKEUP_MASK_PCIE_WIFI`), is the
host-wakeup mask, cleared before power-on and set after power-off.

### ELBI (0x116A0000) registers we will use

| offset | name | use |
| --- | --- | --- |
| `0x000` | `PCIE_IRQ_PULSE` | INTx latch (INTA..INTD in bits 0/2/4/6) |
| `0x02C` | `PCIE_APP_LTSSM_ENABLE` | 1 = train the link |
| `0x074` | `PCIE_ELBI_RDLH_LINKUP` | link-up bit |
| `0x138 + i*4` | `PCIE_HISTORY_REG(i)` | 32-entry LTSSM history, `LTSSM_STATE = (v >> 16) & 0x3f` |
| `0x274` | `PCIE_STATE_HISTORY_CHECK` | bit 0 enable, bit 1 clear |
| `0x288` | `pcs_g_rst` | PCS reset, pulsed 1-0-1 |
| `0x28C` | PHY PCS/PMA(CMN) reset | 0 then 1 around the tables |
| `0x290` | PCIe MAC reset | 0 then 1 around the tables |

### SYSREG (0x11421044, via `sysreg_fsys1_controller` 0x11420000)

The vendor `exynos_pcie_phy_config()` starts with:

```
writel(readl(sysreg) & ~(1 << 1), sysreg);                       /* +0x00 */
writel((((readl(sysreg + 0xC) & ~(0xF << 4)) & ~(0xF << 2)) | (3 << 2)) & ~(1 << 1), sysreg + 0xC);
```

i.e. `+0x00` bit 1 cleared and `+0x0C` bits [5:2] = 0b0011 with bit 1
cleared: channel 0, one lane, PCS reference from the PHY.

### The PHY: Gen1 at 26 MHz, with the vendor's tables

`pci-exynos8895_cal.c` carries the real init tables - 48 words for the
common block (PHY `+0x00`) and 156 words for the transceiver (PHY
`+0x30`), explicitly commented "26MHz gen1" (the S9+ reference runs
Gen2; **do not copy its tables**).  After the tables: `phy+0x170 = 0x14`
(tx amplitude), `pcs+0xF8 = 0x70`, `pcs+0x100 = 0x87`, `pcs+0x104 =
0x50`, and `pcs+0x0C` bit 1 cleared / bit 4 set.  The whole file is
105 lines of C and must be transcribed word for word.

Power-down/up helpers for channel 0 use `phy+0x15C = 0xFE` and
`phy+0x080 = 0xC1`, cleared by `phy+0x080 = 0xC0` and `phy+0x29C = 0x7E`
- the vendor's "all power down" / "clear" pair, applied before the
first pin touch and after the PMU isolation bit.

### Clocks: nothing to do for channel 0

The `pcie0` node has **no** `clocks` property and `pcie-clk-num = 0`,
so `exynos_pcie_clock_enable()` is a no-op for our channel, and
`exynos_100Mhz_from_socpll_off()` is `#if 0` with the comment "already
set in bootloader".  Unlike the 9810 port we do not write CMU_FSYS1 at
all in the first bring-up.  (Channel 1, the second slot, has
`gate_pciewifi1`; not ours.)

### Coherency is ON in the vendor tree

`pcie0` has `use-cache-coherency = "true"`, and the driver calls
`enable_cache_cohernecy(pp, 1)` at probe.  So on the S8+ the ring
descriptors can be coherent from the start; the reference's opt-in
`wifi_pcie_coherent=1` should become the default, with the same
`SYSREG_FSYS1 +0x700` bits it sets.

### Broadcom quirks in our own vendor driver

`pci-exynos8895_cal.c` ends with two fixups that exist **for our exact
card** - `quirk_brcm_header`: BAR2 is advertised as 4 MB but is 3 MB;
`quirk_brcm_enable`: BAR0 is rewritten to the channel's memory window
base by hand.  Both are evidence of what the BCM4361 expects from the
8895 root complex; our stage 2 must do the same, and stage 1 should log
the BAR sizes before and after.

## Progress log

- **2026-12-12** - patch `xnu/patches/0145-dreamlte-pcie-look.patch`:
  `SweetPCIe`, an IOKit service on `IOResources` (no ADT node needed),
  gated behind `wifi_pcie=N`.  Level 1 maps and reads **only blocks
  that have no power domain on this SoC** - PMU `0x71C` (PHY
  isolation) and `0x610` (wakeup mask), SYSREG_FSYS1 `+0x44`/`+0x50`,
  and the pin state of gpj1 (CLKREQ/PERST/WLAN_EN) and gpa0-7 (host
  wake) - decoded into function/pull/drive/level.  Level 2 additionally
  reads ELBI: link-up bit, LTSSM enable, and eight entries of the LTSSM
  history.  No register is written in either level.  Compile check is
  queued behind the 0144 kernel build.

- **2026-12-12** - patch `xnu/patches/0146-dreamlte-pcie-link.patch`:
  `wifi_pcie=3` takes the vendor driver's power-on sequence as written:
  the five pins (CLKREQ alt-2 pull-up drive 3, PERST# output high only
  after the core's soft reset, WLAN_EN output high, host wake as EINT
  pull-up), 100 ms for the radio's supply, PMU `0x610` bit 5 released
  and `0x71C` bit 0 set, the all-power-down clear (`phy+0x80=0xC0`,
  `phy+0x29C=0x7E`), the history buffer, the core's soft reset,
  PERST# high + 20 ms, L1 exit in hardware, the link-down reset by
  hand, the Q-channel gating cleared, then `phy_config`: the SYSREG
  words, MAC/PMA/PCS resets in the vendor order, the 48+156 Gen1
  tables twice, tx amplitude and latency, the PCS timeout/L1SS word;
  then the root complex for one lane at 2.5 GT/s (Samsung IDs, INTA,
  class 0604, LNKCAP, LNKCTL2 target 1, the `SYSREG+0xC` lane 0 bits),
  the LTSSM enabled and the link state polled every 10 us for 20 ms.
  DBI accesses while unlinked are guarded with PCS `+0xEC` bit 3, as
  `exynos_phy_check_rx_elecidle()` does.  No link: PERST# low, LTSSM
  off, WLAN_EN low, and the 32 LTSSM history states are printed.
  Nothing runs unless the boot arg is 3.

- **2026-12-15** - patch
  `xnu/patches/0159-dreamlte-pcie-shared-info.patch`: level 13 reads
  the block the BCM4361 firmware publishes once it runs - protocol
  version 5..7, the firmware's own console ring (replayed the way
  `brcmf_pcie_bus_console_read()` does), the message-ring pointers
  and maxima, the PCIe2 mailbox registers and the CR4 state.  Read-only,
  bounds-checked against `rambase + ramsize`; booted with
  `wifi_pcie=13`.  Staged on top of 0158 and not built yet (no macOS
  runner).  The running log stays in `DREAM2LTE_PROGRESS.md`.

- **2026-12-15** - patch
  `xnu/patches/0160-dreamlte-pcie-dma-mask.patch`: level 14 allocates
  the host side of the rings with
  `IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task, ...,
  0xFFFFFFFFULL)` - the mask is what keeps the pages under 4 GiB with
  the SMMU off (`IOKernelAllocateWithPhysicalRestrict()`), a 4 KB probe
  page always, and the DMA index buffer when the firmware's shared
  flags offer one.  One segment, the whole size, pattern checked before
  use; nothing is sent to the device yet.  `wifi_pcie=14`.  Not built
  (no runner).

- **2026-12-16** - 0160 on the phone: level 10 proved the CR4 order of
  0158 (halted, clocked, out of reset) and mapped BAR2: the RAM is
  writable only from `0x170000` to `0x2BFFFF` (1344 KB), while
  `0x2C0000` and up read all ones, so the old base `0x180000` put the
  shared-RAM marker at `0x2CFFFC`, outside the RAM.  Patch
  `xnu/patches/0161-dreamlte-pcie-rambase.patch` sets `BRCM_TCM_RAMBASE`
  to `0x170000` (marker `0x2BFFFC`, NVRAM `0x2BE6E9`) and polls the
  marker against the baseline read after the NVRAM copy, as
  `brcmf_pcie_download_fw_nvram()` does.  `wifi_pcie=14`.

- **2026-12-17/18** - 0161 booted the BCM4361 firmware to its own
  console (`RTE ... ThreadX v5.6 initialized`, `FWID 01-2c4297ff`);
  it then halted through a failed core reset in `0x175690`, with the
  message hidden by the firmware's printf lock (`0x19fcfa: strb
  r1,[r3]` -> flag `0x1fc921`, checked at `0x176030`).  0162 NOPed
  the wrong offset (`fTcm` is BAR2, so the write went to `0x2fcfa`),
  as the boot log showed (`f04f` readback); the trap repeated, and
  level 15 decoded the messages at `0x119f86`/`0x119fbe`.  Patch
  `xnu/patches/0163-dreamlte-pcie-printf-address.patch` writes the
  NOP at the absolute `0x19fcfa` and extends level 15 with the reset
  strings and the core-entry list reached from `0x170e18`.

- **2026-12-19** - 0163 landed the NOP at `0x19fcfa` (readback `bf00`)
  and the firmware printed its full startup console; the trap dump
  now shows the AXI errors with CoreIDs `83e`/`135`/`fff` and the
  `wlan_thread` stack ending at `0x1a0615`.  The fatal message is
  still blocked because the lock byte `0x1fc921` has two stores:
  `0x19fc2a` (inside `0x19fbe8`, called by the trap printer at
  `0x19ff38`) and `0x19fcfa`.  Patch
  `xnu/patches/0164-dreamlte-pcie-printf-trap-lock.patch` NOPs both
  and dumps all 17 core entries (the 0163 loop stopped at 16).

- **2026-12-19** - 0164 landed both NOPs (`bf00` at `0x19fcfa` and
  `0x19fc2a`); the console printed unlocked.  The halt's three AXI
  errors (`CoreID 0x83e`, `0x135`, `0xfff`, errlog status `5`, `5`,
  `7`) are printed by `0x175690` when the ROM helper `0xec0` returns
  0; its return value (2/4) is ORed by `0x175864` and takes `0x1a0610`
  to the abort at `0x3a678`.  All 17 core entries printed; the nine
  with `+0xc == 0` are wrappers `0x18108000..0x1810b000`,
  `0x1810c000`, `0x1810d000`, `0x18112000..0x18114000`.  Level 14's
  probe page landed above 4 GiB again (`0x883b68000`), so the ring
  allocation will need another low-memory answer.  Patch
  `xnu/patches/0165-dreamlte-pcie-wrapper-regs.patch` dumps the ROM
  code around `0xec0`/`0x115c5c` and the `+0x800/+0x804/+0x900..+0x93f`
  registers of all 17 wrappers at level 15.

- **2026-12-19** - 0165's dump showed the ROM helper at `0xec0` is
  `movs r0, #0; bx lr`, so any error the firmware finds is fatal; the
  three latched AXI errors (`lo 0x1000`, `0x18000010`, `0x130000`) are
  in the address holes our own probes (chipcommon dump, level 9 scan,
  level 10 write test) touched, and the wrappers had already been
  cleared (status 0 at the halt; the log words are sticky).  Patch
  `xnu/patches/0166-dreamlte-pcie-clear-wrapper-errors.patch` prints
  the wrapper error log at three points and clears it right before the
  CR4 release, mirroring the firmware's write-3/poll at `+0x904/+0x908`,
  so the attach check sees a clean `+0x908`.
