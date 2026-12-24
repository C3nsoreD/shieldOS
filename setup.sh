#!/bin/sh
# Installs everything needed to build and test (Debian/Ubuntu hosts).
set -eu
sudo apt-get update -qq
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
	gcc-arm-linux-gnueabihf libc6-dev-armhf-cross device-tree-compiler bison flex bc \
	libssl-dev libgnutls28-dev libelf-dev swig python3-dev python3-setuptools \
	python3-pyelftools cpio kmod file mkbootimg fastboot e2fsprogs fdisk xz-utils zstd \
	python3-unicorn python3-pil debootstrap fakeroot qemu-system-arm curl openssh-client debian-archive-keyring
