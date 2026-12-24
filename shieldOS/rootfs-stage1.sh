#!/bin/sh
# Downloads and unpacks Debian armhf into build/rootfs.tar. Signatures are
# checked by debootstrap; packages get configured by rootfs-stage2 (in QEMU).
set -eu
cd "$(dirname "$0")"
W=$(mktemp -d /var/tmp/shieldroot.XXXXXX)
mkdir -p build
fakeroot sh -eu -c '
/usr/sbin/debootstrap --foreign --arch=armhf --variant=minbase \
	--keyring=/usr/share/keyrings/debian-archive-trixie-stable.gpg \
	--include=systemd,systemd-sysv,systemd-resolved,systemd-timesyncd,udev,dbus,kmod,login,passwd,sudo,openssh-server,iproute2,iputils-ping,network-manager,wpasupplicant,wireless-regdb,ca-certificates,nano,less,e2fsprogs,fdisk,cloud-guest-utils,alsa-utils,alsa-ucm-conf,bash-completion,locales,tzdata \
	trixie "$1" https://deb.debian.org/debian
tar -C "$1" --numeric-owner -cf build/rootfs-stage1.tar .
' sh "$W"
rm -rf "$W"
ls -la build/rootfs-stage1.tar
