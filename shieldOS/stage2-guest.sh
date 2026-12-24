#!/bin/sh
# Runs as PID 1's child inside the build VM, chrooted into the new system.
set -eux
export DEBIAN_FRONTEND=noninteractive LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
if [ -d /debootstrap ]; then /debootstrap/debootstrap --second-stage; fi
cat > /etc/apt/sources.list <<S
deb https://deb.debian.org/debian trixie main
deb https://deb.debian.org/debian trixie-updates main
deb https://security.debian.org/debian-security trixie-security main
S
ip link set lo up; ip link set eth0 up; ip addr add 10.0.2.15/24 dev eth0; ip route add default via 10.0.2.2
rm -f /etc/resolv.conf; echo nameserver 10.0.2.3 > /etc/resolv.conf
apt-get update && apt-get -y dist-upgrade
apt-get clean; rm -rf /var/lib/apt/lists/*

echo shieldos > /etc/hostname
printf '127.0.0.1 localhost\n127.0.1.1 shieldos\n::1 localhost\n' > /etc/hosts
echo 'LABEL=shieldos / ext4 defaults,noatime 0 1' > /etc/fstab
useradd -m -s /bin/bash -G sudo,audio,video,netdev,input,dialout shield
chpasswd < /root/.chpasswd; rm /root/.chpasswd
passwd -l root
systemctl enable shield-usb-gadget shield-first-boot systemd-networkd systemd-resolved NetworkManager ssh serial-getty@ttyGS0
systemctl disable systemd-networkd-wait-online NetworkManager-wait-online || true
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
rm -f /etc/ssh/ssh_host_*; : > /etc/machine-id
sync; echo STAGE2-OK
