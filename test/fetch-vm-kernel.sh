#!/bin/sh
# Debian's generic ARM kernel and a static busybox, for the build and test VMs.
set -eu
KVER=6.12.117+deb13-armmp; V=${VMK:-/var/tmp/vmk}; M=https://deb.debian.org/debian
mkdir -p "$V"; cd "$V"
curl -sf $M/dists/trixie/main/binary-armhf/Packages.xz | xz -dc > Packages
for p in linux-image-$KVER busybox-static; do
	set -- $(awk -v n="$p" '$0=="Package: " n{p=1} p&&/^Filename/{f=$2} p&&/^SHA256/{s=$2} /^$/{if(p){print f,s; exit}}' Packages)
	curl -sfL -o "$p.deb" "$M/$1"; echo "$2  $p.deb" | sha256sum -c
	rm -rf "x-$p"; mkdir "x-$p"; dpkg-deb -x "$p.deb" "x-$p"
done
ln -s usr/lib "x-linux-image-$KVER/lib"; /usr/sbin/depmod -b "x-linux-image-$KVER" $KVER
