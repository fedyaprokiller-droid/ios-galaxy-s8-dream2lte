#!/bin/bash
# Build the Galaxy S8 / S8+ XNU loader (Samsung S-Boot "kernel" Image).
# Optionally pack a BOOT image: build.sh STOCK_BOOT.img PAYLOAD.bin OUT.img
# (PAYLOAD from tools/mkpayload.py; STOCK_BOOT supplies header and DTBH).
# BOARD=dream2lte builds the Galaxy S8+ identity of the same Exynos 8895 shim
# (board.h); the default is BOARD=dreamlte, the S8.
set -euo pipefail
cd "$(dirname "$0")"
BOARD=${BOARD:-dreamlte}
case $BOARD in
	dreamlte)  BOARD_DEFINE= ;;
	dream2lte) BOARD_DEFINE=-DDREAM2LTE ;;
	*) echo "error: unknown BOARD=$BOARD" >&2; exit 1 ;;
esac
CC=aarch64-linux-gnu-gcc
OBJCOPY=aarch64-linux-gnu-objcopy
READELF=aarch64-linux-gnu-readelf
NM=${NM:-aarch64-linux-gnu-nm}
# A cross prefix without the -linux-gnu tuple works too, e.g. on Windows:
#   CROSS=aarch64-none-elf- bash shim/dreamlte/build.sh ...
if [ -n "${CROSS:-}" ]; then
	CC=${CROSS}gcc
	OBJCOPY=${CROSS}objcopy
	READELF=${CROSS}readelf
	NM=${CROSS}nm
fi
CFLAGS="-O2 -ffreestanding -nostdlib -fno-pic -mgeneral-regs-only -mstrict-align -fno-stack-protector -fno-tree-loop-distribute-patterns -march=armv8-a -Wall -Wextra -Werror $BOARD_DEFINE"
mkdir -p out
$CC $CFLAGS -c start.S -o out/start.o
$CC $CFLAGS -c loader.c -o out/loader.o
$CC $CFLAGS -c ../fdt.c -o out/fdt.o
$CC $CFLAGS -c ufs_probe.c -o out/ufs_probe.o
$CC $CFLAGS -c smp_probe.c -o out/smp_probe.o
$CC $CFLAGS -c touch_probe.c -o out/touch_probe.o
$CC $CFLAGS -c pmic.c -o out/pmic.o
$CC $CFLAGS -c display_probe.c -o out/display_probe.o
objs="out/loader.o out/fdt.o out/ufs_probe.o out/smp_probe.o out/touch_probe.o out/pmic.o out/display_probe.o"
$CC $CFLAGS -static -T loader.ld -Wl,--build-id=none -Wl,--no-warn-rwx-segments -Wl,-N \
	out/start.o $objs -o out/loader.elf
# Runs wherever S-Boot puts it with no relocation pass. The objects carry an
# R_AARCH64_ABS64 for the header's `.quad _end`; the linker resolves it, so
# check the linked image, not the individual objects.
abs=$($READELF -r out/loader.elf | grep -c ABS64 || true)
[ "$abs" = 0 ] || { echo "error: $abs absolute relocations" >&2; exit 1; }
$OBJCOPY -O binary out/loader.elf out/Image
size=$($NM out/loader.elf | awk '$3=="_end"{print strtonum("0x"$1)}')
truncate -s "$size" out/Image
echo "out/Image: $(stat -c %s out/Image) bytes"
if [ $# = 3 ]; then
	python3 ../../tools/dreamlte_mkboot.py "$1" out/Image "$2" "$3"
	sha256sum "$3"
fi
