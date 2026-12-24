#!/bin/sh
# Builds out/shield-uboot.img, which NVIDIA's bootloader can start with
# "fastboot boot". Needs arm-linux-gnueabihf-gcc, dtc, bison, flex, mkbootimg.
set -eu
cd "$(dirname "$0")"
export CROSS_COMPILE="${CROSS_COMPILE:-arm-linux-gnueabihf-}"
B=build/u-boot
TEXT_BASE=$(sed -n 's/^CONFIG_TEXT_BASE=//p' u-boot/configs/shieldtablet_defconfig)

# stdin is closed so that an unset Kconfig symbol fails instead of prompting
make -s -C u-boot O=../$B shieldtablet_defconfig </dev/null
make -s -C u-boot O=../$B -j"$(nproc)" </dev/null

mkdir -p out
"${CROSS_COMPILE}gcc" -c -nostdlib -DTEXT_BASE="$TEXT_BASE" \
	-DPAYLOAD="\"$B/u-boot-dtb.bin\"" shim/shim.S -o build/shim.o
"${CROSS_COMPILE}ld" -Ttext=0 -e _start build/shim.o -o build/shim.elf
"${CROSS_COMPILE}objcopy" -O binary -j .text build/shim.elf out/shim-uboot.bin

# The vendor bootloader ignores the addresses; these match what it does.
# A dummy ramdisk is included because some fastboot versions insist on one.
printf 'none' > build/ramdisk
mkbootimg --kernel out/shim-uboot.bin --ramdisk build/ramdisk \
	--base 0x80000000 --kernel_offset 0x80000 --ramdisk_offset 0x2580000 \
	--pagesize 2048 --header_version 0 -o out/shield-uboot.img

size=$(stat -c %s out/shield-uboot.img)
[ "$size" -le 16777216 ] || { echo "image exceeds the 16 MiB LNX partition" >&2; exit 1; }
echo "out/shield-uboot.img: $size bytes"
