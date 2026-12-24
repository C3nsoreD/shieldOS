#!/bin/sh
# Assembles out/shieldos-sd.img from build/rootfs.ext4 and out/boot.
set -eu
cd "$(dirname "$0")"
# cp --sparse has been seen to truncate large files on shared macOS folders
copy() {
	rm -f "$2"; truncate -s "$(stat -c %s "$1")" "$2"
	dd if="$1" of="$2" bs=1M conv=notrunc,sparse status=none
	cmp "$1" "$2"
}
ID=53484c44	# MBR disk id; root= uses it, so the kernel can only pick this card
P=$(mktemp /var/tmp/part.XXXXXX); trap 'rm -f "$P" "$P.conf" "$P.img"' EXIT
copy build/rootfs.ext4 "$P"
cat > "$P.conf" <<C
default shieldos
label shieldos
	menu label Debian 13, Linux 7.2
	kernel /boot/zImage
	initrd /boot/initramfs
	fdt /boot/shield.dtb
	append root=PARTUUID=$ID-01 rootfstype=ext4 rw rootwait console=tty0 panic=15
C
debugfs -w -f - "$P" >/dev/null 2>build/debugfs.log <<C
mkdir /boot/extlinux
write $P.conf /boot/extlinux/extlinux.conf
write out/boot/zImage /boot/zImage
write out/boot/initramfs /boot/initramfs
write out/boot/shield.dtb /boot/shield.dtb
C
e2fsck -fn "$P" >/dev/null
OUT=out/shieldos-sd.img
IMG=$P.img
S=$(stat -c %s "$P"); truncate -s $((S + 1048576)) $IMG
printf 'label: dos\nlabel-id: 0x%s\nstart=2048, type=83, bootable\n' $ID | /usr/sbin/sfdisk -q $IMG
dd if="$P" of=$IMG bs=1M seek=1 conv=notrunc,sparse status=none
copy $IMG $OUT
xz -T0 -1 -c $IMG > $OUT.xz
xz -dc $OUT.xz | cmp - $IMG
(cd out && sha256sum shieldos-sd.img.xz shield-uboot.img > SHA256SUMS)
ls -la out
