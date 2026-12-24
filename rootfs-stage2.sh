#!/bin/sh
# Configures the unpacked Debian inside an emulated ARM machine and leaves the
# result in build/rootfs.ext4. The login goes to out/LOGIN.txt.
set -eu
cd "$(dirname "$0")"
# cp --sparse has been seen to truncate large files on shared macOS folders
copy() {
	rm -f "$2"; truncate -s "$(stat -c %s "$1")" "$2"
	dd if="$1" of="$2" bs=1M conv=notrunc,sparse status=none
	cmp "$1" "$2"
}
KVER=6.12.117+deb13-armmp
V=${VMK:-/var/tmp/vmk}; K=$V/x-linux-image-$KVER
W=$(mktemp -d /var/tmp/stage2.XXXXXX); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/irfs/mod" "$W/irfs/bin" "$W/irfs/dev" "$W/irfs/proc" "$W/irfs/sys" "$W/irfs/new" out
cp "$V/x-busybox-static/usr/bin/busybox" "$W/irfs/bin/"
n=10
for m in virtio_blk virtio_mmio virtio_net ext4; do
	modprobe -d "$K" -S $KVER --show-depends $m | awk '/^insmod/{print $2}'
done | awk '!s[$0]++' > "$W/mods"
while read -r f; do cp "$f" "$W/irfs/mod/$n-$(basename "$f")"; n=$((n + 1)); done < "$W/mods"
cat > "$W/irfs/init" <<'I'
#!/bin/busybox sh
/bin/busybox --install -s /bin; export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t devtmpfs d /dev
for m in /mod/*; do case $m in *.xz) xz -dc $m > /m.ko; insmod /m.ko;; *) insmod $m;; esac; done
i=0; while [ ! -b /dev/vda ] && [ $i -lt 50 ]; do sleep 0.2; i=$((i+1)); done
mount -t ext4 /dev/vda /new || { echo MOUNT-FAILED; poweroff -f; }
mount -t proc p /new/proc; mount -t sysfs s /new/sys; mount -t devtmpfs d /new/dev; mount -t tmpfs t /new/run
cp /stage2.sh /new/run/stage2.sh
chroot /new /bin/sh /run/stage2.sh || echo STAGE2-FAILED
umount /new/run /new/dev /new/sys /new/proc; umount /new && echo UNMOUNTED; sync; poweroff -f
I
chmod +x "$W/irfs/init"; cp stage2-guest.sh "$W/irfs/stage2.sh"
(cd "$W/irfs" && find . | cpio -o -H newc --quiet -R 0:0 | gzip -1) > "$W/initrd"

PW=$(LC_ALL=C tr -dc 'a-hjkmnp-z2-9' < /dev/urandom | head -c 12)
export PW W
fakeroot sh -eu -c '
	mkdir "$W/r"; tar -C "$W/r" --numeric-owner -xpf build/rootfs-stage1.tar
	cp -r --no-preserve=ownership overlay/. "$W/r/"
	mkdir -p "$W/r/usr/lib/firmware"; cp -r firmware/lib/firmware/. "$W/r/usr/lib/firmware/"
	cp -r rootfs-config/etc rootfs-config/usr "$W/r/"
	( umask 077; echo "shield:$PW" > "$W/r/root/.chpasswd" )
	chown -R 0:0 "$W/r/etc/systemd" "$W/r/usr/local" "$W/r/usr/lib/firmware" "$W/r/root"
	mkfs.ext4 -q -F -L shieldos -O ^metadata_csum,^64bit -d "$W/r" "$W/rootfs.ext4" 3G'
qemu-system-arm -M virt,highmem=off -cpu cortex-a15 -smp 4 -accel tcg,thread=multi -m 2048 -nographic -no-reboot \
	-kernel "$K/boot/vmlinuz-$KVER" -initrd "$W/initrd" -append "console=ttyAMA0 panic=-1 quiet" \
	-drive file="$W/rootfs.ext4",format=raw,if=none,id=d,cache=unsafe -device virtio-blk-device,drive=d \
	-netdev user,id=n -device virtio-net-device,netdev=n </dev/null > build/stage2.log 2>&1
grep -q STAGE2-OK build/stage2.log && grep -q UNMOUNTED build/stage2.log || { tail -20 build/stage2.log; exit 1; }
e2fsck -fn "$W/rootfs.ext4"
copy "$W/rootfs.ext4" build/rootfs.ext4
( umask 077; printf 'user: shield\npassword: %s\n' "$PW" > out/LOGIN.txt )
echo done
