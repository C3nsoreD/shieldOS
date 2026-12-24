#!/bin/sh
# Boots the finished card in a generic ARM VM (Debian's kernel, not the
# tablet's) without modifying it. SSH is forwarded to localhost:2222.
set -eu
cd "$(dirname "$0")/.."
KVER=6.12.117+deb13-armmp; V=${VMK:-/var/tmp/vmk}; K=$V/x-linux-image-$KVER
W=$(mktemp -d /var/tmp/vm.XXXXXX); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/i/mod" "$W/i/bin" "$W/i/dev" "$W/i/proc" "$W/i/sys" "$W/i/new"
cp "$V/x-busybox-static/usr/bin/busybox" "$W/i/bin/"
n=10; for f in $(for m in virtio_blk virtio_mmio virtio_net ext4; do modprobe -d "$K" -S $KVER --show-depends $m | awk '/^insmod/{print $2}'; done | awk '!s[$0]++'); do cp "$f" "$W/i/mod/$n-$(basename "$f")"; n=$((n+1)); done
cat > "$W/i/init" <<'I'
#!/bin/busybox sh
/bin/busybox --install -s /bin; export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t devtmpfs d /dev
for m in /mod/*; do xz -dc $m > /m.ko; insmod /m.ko 2>/dev/null; done
while [ ! -b /dev/vda1 ]; do sleep 0.2; done
mount /dev/vda1 /new; mount -t tmpfs t /new/run; touch /new/run/shield-in-vm
umount /proc /sys /dev; exec switch_root /new /sbin/init
I
chmod +x "$W/i/init"; (cd "$W/i" && find . | cpio -o -H newc --quiet -R 0:0 | gzip -1) > "$W/initrd"
qemu-system-arm -M virt,highmem=off -cpu cortex-a15 -smp 4 -accel tcg,thread=multi -m 2048 -nographic -no-reboot \
	-kernel "$K/boot/vmlinuz-$KVER" -initrd "$W/initrd" -append "console=ttyAMA0 panic=-1" -snapshot \
	-drive file=out/shieldos-sd.img,format=raw,if=none,id=d -device virtio-blk-device,drive=d \
	-netdev user,id=n,hostfwd=tcp:127.0.0.1:2222-:22 -device virtio-net-device,netdev=n </dev/null
