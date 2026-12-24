#!/bin/sh
# Builds the mainline Linux port for the tablet: out/boot/{zImage,shield.dtb,initramfs}
# The source must live on a case-sensitive filesystem (not a default macOS one).
set -eu
cd "$(dirname "$0")"
TOP=$PWD
SRC=${KERNEL_SRC:-/var/tmp/shield-linux}
REV=db81eff699fb66f7c09f38b254dcda3f0166bf47
export ARCH=arm CROSS_COMPILE="${CROSS_COMPILE:-arm-linux-gnueabihf-}"
[ -d "$SRC/.git" ] || {
	git init -q "$SRC"
	git -C "$SRC" remote add origin https://github.com/JordanViknar/linux-nvidia-shieldtablet.git
}
git -C "$SRC" cat-file -e "$REV" 2>/dev/null || git -C "$SRC" fetch -q --depth 1 origin "$REV"
git -C "$SRC" checkout -q "$REV"
B=$SRC-build
make -s -C "$SRC" O="$B" shieldtablet_defconfig </dev/null
make -s -C "$SRC" O="$B" -j"$(nproc)" KCFLAGS="-march=armv7ve -mtune=cortex-a15" \
	zImage nvidia/tegra124-nvidia-shieldtablet-vendor.dtb </dev/null
mkdir -p out/boot
cp "$B/arch/arm/boot/zImage" out/boot/
cp "$B/arch/arm/boot/dts/nvidia/tegra124-nvidia-shieldtablet-vendor.dtb" out/boot/shield.dtb
# Drivers are built in and want firmware before the root filesystem is mounted.
# There is no /init in here, so the kernel goes on to mount root= itself.
( cd firmware && find lib | LC_ALL=C sort | cpio -o -H newc --quiet -R 0:0 | xz --check=crc32 ) > out/boot/initramfs
ls -la "$TOP/out/boot"
