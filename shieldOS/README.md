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

`rootfs-stage2.sh` needs a Debian ARM kernel and static busybox unpacked in `/var/tmp/vmk`.

## Try it

1. Write the card (**erases it**; check the device name twice). macOS: `diskutil list`, `diskutil unmountDisk /dev/diskN`,
   `xzcat out/shieldos-sd.img.xz | sudo dd of=/dev/rdiskN bs=4m`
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
> 5.1.1) release is **3.1.1**.

| Release | Android | Bootloader (EBT sha256) |
|---------|---------|-------------------------|
| 3.1.1   | 5.1 Lollipop    | `4cf17d457e2c…` |
| 4.4.0   | 6.0 Marshmallow | `c28290a0a2bc…` |
| 5.0.0, 5.1.0, 5.2.0 | 7.0 Nougat | `eb182d721730…` |

All three start a kernel at the same address, so the shim suits them all, and U-Boot offers nvboot's kernel arguments to
`extlinux.conf` as `${vendor_bootargs}`, which L4T kernels need. The Linux 7.2 port however expects the Nougat bootloader.

A `Linux_for_Tegra/` tree with `*-orin-*` configs is for Jetson Orin (Tegra234) and does not apply to this tablet.

## Status

- [x] Bootloader builds and boots Linux in emulation
- [ ] First run on the tablet
- [ ] Not expected to work: touchscreen (needs proprietary userspace), suspend, camera, GPS

Kernel port, firmware and hardware facts: [JordanViknar](https://github.com/JordanViknar/linux-nvidia-shieldtablet).
