#!/bin/bash
# Kernel Mach-O -> Galaxy S8+ (SM-G955F, dream2lte) BOOT image.
#   make-boot.sh [--device dream2lte|dreamlte] KERNEL STOCK_BOOT.img OUT.img [boot-args...]
# dream2lte (the S8+) is the default; dreamlte is the base Galaxy S8 variant.
# Default boot-args: one CPU, verbose console, no watchdog; no root device
# yet, so the first trials end in a root-mount panic by design.
set -euo pipefail
device=dream2lte
if [ "${1:-}" = "--device" ]; then
	device=$2
	shift 2
fi
case $device in
	dreamlte|dream2lte) ;;
	*) echo "error: unknown device $device (dreamlte|dream2lte)" >&2; exit 1 ;;
esac
repo=$(cd "$(dirname "$0")/../.." && pwd)
kernel=$(realpath "$1"); stock=$(realpath "$2"); out=$(realpath -m "$3")
shift 3
# a5touchprobe=0: the A5 touch probe maps Exynos7580 I2C/GPIO; on the Exynos
# 8895 boards its first read is a synchronous external abort (boot 8,
# a5xelte_touch_probe).
args=${*:-debug=0xc serial=3 cpus=1 keepsyms=1 -enable_kprintf_spam -noprogress wdt=-1 wdt_test=no_user_checkin a5touchprobe=0}
work=$repo/shim/dreamlte/out
mkdir -p "$work"
# The ADT canvas must match the size the kernel presents (SweetFramebuffer).
canvas=1125x2436
[[ " $args " == *" sweetfb_native=1 "* ]] && canvas=1440x2960
python3 "$repo/tools/mkadt_dreamlte.py" "$work/$device.adt" --canvas "$canvas" --device "$device"
python3 "$repo/tools/mkpayload.py" "$kernel" "$work/$device.adt" "$work/payload.bin" --cmdline "$args"
BOARD=$device bash "$repo/shim/dreamlte/build.sh" "$stock" "$work/payload.bin" "$out"
python3 "$repo/tools/dreamlte_bootimg_info.py" "$out" | head -4
