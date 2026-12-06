/* SPDX-License-Identifier: GPL-2.0-only
 * Board facts for the Exynos 8895 shim: Galaxy S8 (SM-G950F, dreamlte) and
 * Galaxy S8+ (SM-G955F, dream2lte).
 *
 * The two phones share the SoC, S-Boot handoff, GIC-400, 26 MHz timer, UFS
 * controller, touch controller (S6SY761 on hsi2c_23) and a 1440x2960 panel,
 * so the loader is one binary with two identities. Build with -DDREAM2LTE
 * for the S8+.
 *
 * Values marked VERIFY are the S8's until measured on a G955F
 * (collect-s8plus-facts.ps1 / TWRP /proc/device-tree, /proc/iomem).
 */
#ifndef DREAMLTE_BOARD_H
#define DREAMLTE_BOARD_H

#ifdef DREAM2LTE
#define BOARD_TITLE		"Galaxy S8+ (SM-G955F, dream2lte)"
#define BOARD_SHORT		"dream2lte"
/* The S8+ panel is driven by ST FingerTipS (stm,fts_touch) at I2C 0x49, not
 * by the S8's Samsung S6SY761 at 0x48: the loader's probe would only time out
 * on the wrong address, so it is off until an FTS driver exists. */
#define BOARD_TOUCH_PROBE	0
#else
#define BOARD_TITLE		"Galaxy S8 (SM-G950F, dreamlte)"
#define BOARD_SHORT		"dreamlte"
#define BOARD_TOUCH_PROBE	1
#endif

/* S-Boot framebuffer, s3cfb.bootloaderfb. Same DECON and same panel size on
 * both phones, so the same address is expected; VERIFY on dream2lte. */
#define BOARD_FB_BASE		0xcc000000UL
#define BOARD_FB_W		1440
#define BOARD_FB_H		2960

/* TWRP ramoops zones (its own device tree reserved-memory). VERIFY. */
#define BOARD_RAMOOPS_CONSOLE	0x92080000UL
#define BOARD_RAMOOPS_PMSG	0x92180000UL
#define BOARD_RAMOOPS_SIZE	0x80000UL

/* XNU_RAM: the 2 GiB bank above 4 GiB, free of firmware carve-outs. Same
 * memory map on both phones (4 GiB LPDDR4X). */
#define BOARD_XNU_RAM_BASE	0x880000000UL
#define BOARD_XNU_RAM_END	0x900000000UL

/* Marker slot inside the ramoops console zone; must equal
 * A5_ENTRY_MARKER_PHYS in tools/dreamlte/apply-dreamlte.py. */
#define BOARD_XNU_MARKER	0x920ff000UL

/* DECON_F HW_SW_TRIG_CONTROL, SoC level (both phones). */
#define BOARD_DECON_TRIG	0x12860070UL
#define BOARD_DECON_TRIG_UNMASK	0x1281U

#endif /* DREAMLTE_BOARD_H */
