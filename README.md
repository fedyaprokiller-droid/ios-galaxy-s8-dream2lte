# iOS 16.7 on the Samsung Galaxy S8+ (SM-G955F, `dream2lte`)

**This repository is for the Samsung Galaxy S8+ (SM-G955F, Exynos 8895, `dream2lte`) only.**

This project ports Apple's open-source XNU kernel (xnu-8796, the iOS 16 generation) to the Galaxy S8+. On top of it runs the **unmodified iOS 16.7.16 (20H392) userland of the iPhone X**: launchd, the system daemons, backboardd and SpringBoard. The S8+ boots past Setup to the **SpringBoard desktop** on the full 1440×2960 panel, with all 8 cores and 1792 MiB of RAM.

> ⚠️ Experimental bring-up, not a usable phone OS. It is very slow and much is missing (see [Known bugs](#known-bugs)). Installing it **erases the USERDATA partition** (all Android data). Exynos **SM-G955F (Galaxy S8+)** only — not the Galaxy S8 (SM-G950F, `dreamlte`), Snapdragon models or any other phone. Some files and the base-port history keep the `dreamlte` name; the build tools default to `dream2lte`.

## What works

| Area | State |
| --- | --- |
| Boot | Stock Samsung S-Boot → our loader in the BOOT partition → XNU. Recovery (TWRP), EFS and the bootloaders are not touched |
| CPU | 8 cores: 4 Cortex-A53 (MPIDR 0x100–0x103) and 4 Mongoose M2 (0x0–0x3), both clusters started through the PMU + PSCI; the big cluster needs the QCH/CLKSTOP/DD4 sequence. 4 KiB pages, GIC-400, 26 MHz timer |
| Memory | 1792 MiB of the upper bank at `0x880000000` (`dram-size=0x70000000`) |
| Storage | Own Exynos UFS driver. The iOS root is HFS+ in USERDATA (`by-name/USERDATA`, `/dev/block/sda28` on the S8+), read/write |
| iOS userland | iPhone X 16.7.16 root filesystem and shared cache; launchd, daemons, backboardd, SpringBoard |
| Display | S-Boot framebuffer, 1440×2960 (DECON in command mode). `sweetfb_native=1` reports the whole panel and the compositor layers are copied 1:1; without it the iPhone X 1125×2436 canvas is centred. CoreAnimation renders on the CPU |
| GPU | Mali-G71 MP20 detected (`GPU_ID 0x60a00001`); the kernel probe and the `dreamgpu` user client work from NewTerm. No Metal or OpenGL ES driver yet |
| GUI | Apple logo, iOS lock screen, SpringBoard desktop (Setup marked finished offline) |
| Buttons | Power, volume up/down, Bixby (ALIVE GPIOs) → HID events (seen in the log) |
| Clock | Date and time from the S2MPS17 RTC, read by the loader |
| Touch | ST FingerTipS (FTS8CD56) at `0x49` on `hsi2c_23`: the loader sets up the bus and powers its rails (S2MPS17 LDO34/35 over SPEEDY), a polled kernel driver feeds HID touch events; taps and swipes reach SpringBoard, and `sweetfb_native=1` maps the whole panel |
| Logs | No need to film the screen: loader and kernel log in ramoops (pmsg) plus a 4 MiB ring at the end of USERDATA, read from TWRP |

## Known bugs

- **Very slow and laggy.** All rendering is on the CPU and the GPU has no iOS driver; a boot takes on the order of 15 minutes.
- The default canvas is the iPhone X 1125×2436 centred on the panel; `sweetfb_native=1` switches the framebuffer, the ADT canvas and the touch mapping to the full 1440×2960 at once.
- The Mongoose cluster runs, but the A53 clock is still ~1050 of 1690 MHz.
- No battery / charging readout (no fuel gauge driver).
- No Wi-Fi, Bluetooth, cellular, audio, cameras, sensors, GPS or SEP / Face ID.
- **No usable 3D acceleration.** The Mali-G71 is detected, and `dreamgpu` can read registers, map buffers and prepare a Bifrost descriptor from NewTerm, but a real job still needs MMU page tables, cache maintenance, the GPU IRQ and compiled shaders. Apps that need OpenGL ES or Metal exit at launch — Minecraft 1.1.5 is installed but does not start.
- Security is off: permissive AMFI/sandbox, stub AppleKeyStore. Do not put anything personal on it.

## Roadmap

- [x] ST FingerTipS (FTS) touch driver in XNU
- [x] Fix the 4-core stalls (physical timer)
- [x] Bring up the Mongoose cluster (8 cores total)
- [ ] Raise the A53 clock (now ~1050 of 1690 MHz)
- [x] Full 1440×2960 native presentation with the matching touch mapping
- [ ] Faster display path: zero-copy scanout through the DPU input DMA
  (measured: the 8 ms copy fits the 16.7 ms DECON frame; IDMA needs
  low contiguous memory, see [docs/port/gpu.md](docs/port/gpu.md))
- [x] RTC (date/time)
- [x] Skip the Setup assistant offline (`install-s8bench.ps1 -SetupDone`)
- [ ] Battery stub or driver (MAX77865 fuel gauge)
- [ ] More RAM (1792 MiB of 4 GiB today)
- [ ] OpenGL ES / Metal driver for Mali-G71 (games such as Minecraft) -
  plan and reference port in [docs/port/gpu.md](docs/port/gpu.md)
- [ ] Vibration motor, backlight brightness
- [ ] Wi-Fi (BCM4361) - plan and register map in
  [docs/port/wifi.md](docs/port/wifi.md)

Help is welcome: issues and pull requests.

## Installation

Step-by-step guide: **[docs/s8plus-install.md](docs/s8plus-install.md)**.

In short:
1. An unlocked **Galaxy S8+ SM-G955F** with TWRP and a full partition backup.
2. The XNU kernel is built on GitHub Actions (workflow `xnu`, `MACHINE_CONFIG=A5XELTE`).
3. The iOS root image is built from the iPhone X 16.7.16 IPSW, which you download yourself, and is written to USERDATA.
4. `tools/dreamlte/make-boot.sh` builds the BOOT image for the S8+ (`--device dream2lte`, the default: loader + XNU + Apple Device Tree), which is written to `sda7` (BOOT) from TWRP.
5. On Windows, `tools/dreamlte/repack-boot.ps1` + `flash-boot.ps1` do the same BOOT step for the S8+, `flash-chunks.ps1` writes USERDATA in verified chunks, and `install-s8bench.ps1 -SetupDone` finishes Setup offline.

## How it boots

```
S-Boot (stock Samsung bootloader, EL1, MMU off)
  -> BOOT partition: shim/dreamlte (our loader instead of a Linux Image)
     -> unmasks the DECON trigger, logs to ramoops, wakes UFS
     -> copies XNU + ADT from the ramdisk to 0x880000000, builds boot_args
        -> XNU (xnu-8796, A5XELTE config + patch 0124-dreamlte-s8, DREAM2LTE)
           -> UFS driver -> HFS+ root in USERDATA
              -> dyld + shared cache -> launchd -> backboardd + SpringBoard
```

## Layout

| Path | What it is |
| --- | --- |
| `shim/dreamlte/` | Loader for S-Boot (`BOARD=dream2lte` for the S8+; the directory name is inherited from the base port): `loader.c`, UFS / SMP / touch probes |
| `xnu/patches/` | XNU patches; the Exynos 8895 board patch is `0124-dreamlte-s8.patch` (defines `DREAM2LTE` for the S8+) |
| `tools/dreamlte/apply-dreamlte.py` | Generator of patch 0124 (defaults to `--device dream2lte`) |
| `tools/mkadt_dreamlte.py` | Apple Device Tree for the S8+ (`dream2lte` is the default) |
| `tools/dreamlte/make-boot.sh` | Kernel → BOOT image (`dream2lte` is the default) |
| `tools/dreamlte/repack-boot.ps1`, `flash-boot.ps1` | Kernel → BOOT and BOOT → `sda7` on Windows |
| `tools/dreamlte/install-s8bench.ps1` | Edits the iOS image offline (apps, Setup skip) |
| `tools/mkiosroot.sh`, `tools/dreamlte/finish-iosroot.sh` | iOS root image build |
| `tools/dreamlte/flash-chunks.ps1` | Writes an image to USERDATA in verified chunks |
| `tools/dreamlte/pull-sweetlog.ps1` | Pulls the boot logs from TWRP |
| `DREAM2LTE_PROGRESS.md` | S8+ port log: hardware facts, every boot |
| `DREAMLTE_PROGRESS.md` | History of the base Galaxy S8 port, kept for reference |

## Authors

- [@Floppikrob](https://github.com/Floppikrob): Galaxy S8 port (the base of this S8+ port)
- [@MakrSas](https://github.com/MakrSas): contributor, mainline Linux on the Galaxy S8 / Exynos 8895 ([LinuxS8](https://github.com/MakrSas/LinuxS8))

## Credits

- [orhunnx/ios-a5xelte](https://github.com/orhunnx/ios-a5xelte): the Galaxy A5 2016 port (4 KiB pages, Exynos, S-Boot) this project is based on
- [dipa-studio/ios-sweet](https://github.com/dipa-studio/ios-sweet): the original iOS 16 port to the Redmi Note 10 Pro (its README: [docs/upstream-README.md](docs/upstream-README.md))
- [MakrSas/LinuxS8](https://github.com/MakrSas/LinuxS8): mainline Linux on the Galaxy S8, the reference for touch, buttons and UFS
- Mainline Linux (Exynos 8895, HSI2C, S6SY761 and ST FingerTipS `stmfts` drivers), [uniLoader](https://github.com/ivoszbg/uniLoader)
- Apple's open-source releases (xnu, IOHIDFamily, hfs), [blacktop/darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build), [ipsw](https://github.com/blacktop/ipsw), [apfs-fuse](https://github.com/sgan81/apfs-fuse)

iOS belongs to Apple and is not distributed here: download the IPSW yourself.

## License

The XNU patches are derived from XNU and fall under the [APSL 2.0](https://opensource.apple.com/apsl/). Code written after Linux drivers (for example `shim/dreamlte/touch_probe.c`) is GPL-2.0, see the SPDX headers. The upstream projects ios-sweet and ios-a5xelte did not state an overall license, so the remaining files have no separate license yet.
