# Port plans: GPU and Wi-Fi (reached from the S9+ iOS 16.5 port)

Two long-term goals, both re-based on a working reference instead of
research:

- [`gpu.md`](gpu.md) - Mali-G71 MP20 running Panfrost, then GLES, then
  Metal for the system compositor.
- [`wifi.md`](wifi.md) - BCM4361 over the Exynos 8895 PCIe root
  complex, up to the Apple80211 surface `wifid` expects.

The reference is `danstronics/ios-s9plus-exynos` (SM-G965F, Exynos 9810,
Mali-G72, iOS 16.5), cloned for reading at
`hakios-work/refs/ios-s9plus-exynos`. Its architecture is the same as
ours (XNU + IOKit services + IOSurfaces + a kernel boot-arg gate per
subsystem), which is why whole layers can be reused with substitutions
rather than rewritten.

Our authoritative hardware source for 8895 is the vendor kernel tree
`exynos8895/android_kernel_samsung_universal8895` (lineage-19.1),
extracted pieces under `hakios-work/refs/exynos8895`:

- `exynos8895.dtsi` - `mali@13900000` (SPI 60/61/59, pd-g3d,
  `gpu_pmu_status_reg_offset 0x40E4`, DVFS 260-839 MHz) and
  `pcie0@116A0000` (ELBI/PHY/PCS/DBI/SYSREG/config windows);
- `exynos8895-dreamlte_common.dtsi` - the board's `wlan` node
  (`samsung,brcm-wlan`, WLAN_EN gpj1-3, host wake gpa0-7), PERST
  gpj1-2, `vdd_g3d` on the S2MPS17;
- `bcmdhd4361/` - the stock Broadcom driver for our exact chip.

## Honest status of the reference

- GLES: real, hardware, through Mesa/Panfrost. Not a daily driver:
  animation and touch latency, "sustained 60 FPS is not established".
- Metal: WIP. A discovery chain, a shader front end (AIR->NIR) and a
  `_MTLDevice` stub exist; the window server is deliberately kept on
  the GLES path. PosterBoard (wallpaper/lockscreen rendering) and games
  stay behind this.
- Wi-Fi: association, DHCP, gateway, DNS and SSH verified; reconnection
  and suspend/resume unfinished.

## Order of work

1. GPU kernel port (milestones 1-3 in `gpu.md`): build-only, then one
   probe boot. This is the risky-but-known part and it unlocks
   everything else graphical.
2. First GPU job and first IOSurface present (milestones 4-5).
3. Wi-Fi PCIe bring-up (milestones 1-4 in `wifi.md`): independent of
   the GPU, can be developed while waiting for GPU test boots.
4. Panfrost userspace, GLES interposition, then Metal.

Nothing here is committed to flash the phone: every step lands as a
boot-arg-gated kernel patch plus a BOOT image, with the previous image
kept as rollback.
