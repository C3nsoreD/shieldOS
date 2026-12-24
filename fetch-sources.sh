#!/bin/sh
# Downloads the pinned third-party sources and applies our U-Boot patch.
set -eu
cd "$(dirname "$0")"
get() {
[ -d "$1" ] && return
git init -q "$1"
git -C "$1" remote add origin "$2"
git -C "$1" fetch -q --depth 1 origin "$3"
git -C "$1" checkout -q FETCH_HEAD
}
if [ ! -d u-boot ]; then
get u-boot https://github.com/u-boot/u-boot.git 904d52b8cc8ae5e7983fc2a328a1fde200702c93
git -C u-boot apply ../patches/u-boot-shieldtablet.patch
fi
get firmware https://github.com/JordanViknar/linux-shieldtablet-firmware.git 4342e1b2767f7e34b9ffe19db5a769e1e5af51db
get rootfs-config https://github.com/JordanViknar/linux-shieldtablet-rootfs.git b5951227f971d54b856c7eb7709acd6e5705b8e6
