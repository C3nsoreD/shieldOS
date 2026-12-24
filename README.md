# shieldOS — Linux on the NVIDIA SHIELD Tablet

Boot a native Linux distro on a 2014 NVIDIA SHIELD Tablet with our own second-stage bootloader (U-Boot), **without
downgrading or flashing anything**: the bootloader is loaded into RAM over USB and the OS lives on a microSD card.

## Target device

| Property         | Value |
|------------------|-------|
| Model            | SHIELD Tablet (2014 original, **not** the K1) |
| SoC              | Tegra K1 / Tegra124 (T124), 32-bit quad Cortex-A15, Kepler GPU |
| Variant          | Wi-Fi, North America (`wx_na_wf`) |
| Shipped firmware | Android 7.0 Nougat (`NRD90M.1928188_1065.2559`) |
| Bootloader       | Signed nvboot `4.00.2016.04-8b2413b7`; stays in place and starts ours |

## How it boots

```
NVIDIA nvboot ──fastboot boot──> shim ──> U-Boot ──extlinux.conf on microSD──> Linux 7.2 ──> Debian 13 (armhf)
```

- **shim/** runs wherever nvboot puts it, copies U-Boot to its link address and draws progress bars, as retail tablets
  have no serial port: white = shim running, green = starting U-Boot, red = bad copy.
- **u-boot/** is mainline plus a `shieldtablet` board. It runs in the non-secure world under NVIDIA's resident secure
  monitor, keeps the display nvboot left on, and stays out of firmware RAM (`0xfd800000` and up).
- It never writes to eMMC on its own: no saved environment, and fastboot flashing is compiled out.

## Build

```sh
./setup.sh           # host packages (Debian/Ubuntu)
./build.sh           # bootloader       -> out/shield-uboot.img
python3 test/test_boot.py    # runs that image on an emulated Cortex-A15 with mocked Tegra hardware
./kernel.sh          # Linux port       -> out/boot/
./rootfs-stage1.sh && ./rootfs-stage2.sh   # Debian; login goes to out/LOGIN.txt
./sdcard.sh          # everything above -> out/shieldos-sd.img(.xz)
```

Debian is configured inside an emulated ARM machine (about 20 minutes); run `test/fetch-vm-kernel.sh` once before
`rootfs-stage2.sh`. `test/vm.sh` boots the finished card in the same kind of machine, with SSH on localhost:2222.

## Try it

1. Write the card (**erases it**; check the device name twice). macOS: `diskutil list`, `diskutil unmountDisk /dev/diskN`,
   `sudo dd if=out/shieldos-sd.img of=/dev/rdiskN bs=4m`
2. Unlock the bootloader once. **This wipes the tablet**: `adb reboot bootloader`, `fastboot oem unlock`, confirm with
   Volume Down and Power.
3. Insert the card, boot to the bootloader (Volume Down + Power) and run `fastboot boot out/shield-uboot.img`
4. Hold Volume Down when the bars appear for the menu; otherwise Linux starts by itself.
5. On the PC, a serial port and a network link appear on the same cable: `ssh shield@192.168.76.1`

Going back is a reboot: hold Power for about ten seconds.

## Alternative: L4T R24.1 through MultiROM

This was the first plan. It needs the Lollipop bootloader, and thus a downgrade.

> **NVIDIA's release numbers are not Android versions.** Release **5.1.0 is Nougat** and contains the very bootloader the
> tablet already has, so flashing `nv-recovery-st-wx-na-wf-5.1.0.zip` wipes it without downgrading. The Lollipop (Android
> 5.1) release is **3.1.1**.

| Release | Android | Bootloader (EBT sha256) |
|---------|---------|-------------------------|
| 3.1.1   | 5.1 Lollipop    | `4cf17d457e2c…` |
| 4.4.0   | 6.0 Marshmallow | `c28290a0a2bc…` |
| 5.0.0, 5.1.0, 5.2.0 | 7.0 Nougat | `eb182d721730…` |

All three start a kernel at the same address, so the shim suits them all, and U-Boot offers nvboot's kernel arguments to
`extlinux.conf` as `${vendor_bootargs}`, which L4T kernels need. The Linux 7.2 port however expects the Nougat bootloader.

A `Linux_for_Tegra/` tree with `*-orin-*` configs is for Jetson Orin (Tegra234) and does not apply to this tablet.

## Put the project in git

Only our own files belong in git, about 100 KB. `out/` holds the login, `firmware/` is proprietary, and `u-boot/` is a
repository of its own whose changes are stored as a patch instead. Run this once from the project folder:

```sh
# Save our U-Boot changes as a patch
mkdir -p patches
git -C u-boot diff --binary 904d52b8cc8ae5e7983fc2a328a1fde200702c93 HEAD > patches/u-boot-shieldtablet.patch

cat > .gitignore <<'EOF'
/out/
/build/
/u-boot/
/linux/
/firmware/
/rootfs-config/
/reference/
__pycache__/
.DS_Store
LOGIN.txt
*.img
*.img.xz
EOF

cat > fetch-sources.sh <<'EOF'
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
EOF
chmod +x fetch-sources.sh

git init -b main
git add .
git status --short
```

Check that the list has no `out/`, `u-boot/`, `firmware/` or `LOGIN.txt`, then commit:

```sh
git commit -m "Boot Linux on the NVIDIA SHIELD Tablet with chainloaded U-Boot"
```

After changing U-Boot, commit inside `u-boot/` and run the `git -C u-boot diff` line again to refresh the patch. In a fresh
clone, run `./fetch-sources.sh` after `./setup.sh`.

## Status

- [x] Bootloader builds and boots Linux in emulation
- [x] The finished card boots to a Debian login in a VM (with a generic kernel, not the tablet's)
- [ ] First run on the tablet
- [ ] Not expected to work: touchscreen (needs proprietary userspace), suspend, camera, GPS

Kernel port, firmware and hardware facts: [JordanViknar](https://github.com/JordanViknar/linux-nvidia-shieldtablet).
