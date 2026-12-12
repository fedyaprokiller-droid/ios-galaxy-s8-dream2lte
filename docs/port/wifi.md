# Wi-Fi: BCM4361 on Exynos 8895 (dreamlte)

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
- S8: the vendor tree carries `drivers/net/wireless/bcmdhd4361/` and the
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

## 4. What our S8 must supply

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
3. **Phone.** `wifi_pcie=3..4`: PHY tables + LTSSM, poll for L0. Log
   the LTSSM state history on failure; retry loop like Android (10).
4. **Phone.** `wifi_pcie=5`: endpoint `14e4:4361`, class, BAR sizes,
   BAR placement. Success is two log lines, nothing else changes.
5. **No phone, then phone.** Build brcmfmac through
   `mk-brcmfmac.sh`-style glue with the reference's Linux-compat layer;
   `brcmfmac=1` (ID via BAR0), `=2` (firmware request from the VENDOR
   copies), `=3` (download + CPU start), `=4` (first ring command).
6. **Phone.** `brcmfmac=5..7`: INTx (SPI 345), MAC, station up; then the
   Apple80211 surface so `wifid` creates `en0`, and DHCP + ping.
7. **Later.** Reconnection across boots, suspend/resume, regulatory CLM,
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
