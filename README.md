# shieldOS — Linux on the NVIDIA SHIELD Tablet

Experiment: boot a native Linux distro on an NVIDIA SHIELD Tablet.

## Target device

| Property            | Value                                          |
|---------------------|------------------------------------------------|
| Model               | SHIELD Tablet (2014 original, **not** the K1)  |
| SoC                 | Tegra K1 / **Tegra124 (T124)** — 32-bit quad Cortex-A15, Kepler GPU |
| Variant             | Wi-Fi, North America (`ro.product.name=wx_na_wf`) |
| Codename            | `shieldtablet`                                 |
| Shipped firmware    | Android 7.0 Nougat (SDK 24, `NRD90M.1928188_1065.2559`) |
| Bootloader          | Signed nvboot (cannot be trivially replaced with mainline U-Boot) |

## Chosen build

**NVIDIA Linux-for-Tegra (L4T) R24.1 — Ubuntu**, the XDA community build.
Picked over mainline/postmarketOS for being proven and lower-effort, with working
GPU/display, at the cost of an ancient userspace.

- L4T runs as a **MultiROM secondary launched via kexec** (not a raw fastboot flash).
- Reference thread: <https://xdaforums.com/t/linux4tegra-r23-1-r24-1-beta-for-the-shield-tablet.2985238/>
  (XDA blocks automated fetch; its 2016-era download links are likely rotted.)

## Hard constraints / gotchas

1. **`Linux_for_Tegra/` in this tree is the WRONG hardware.** It is the
   Seeed-Studio fork of L4T for **Jetson Orin (Tegra234 / T23x, 64-bit ARMv8)** —
   all board configs are `*-orin-*.conf`, bootloader blobs are `tegra234-*`.
   None of it applies to the Tegra124 SHIELD Tablet. Candidate for deletion.

2. **L4T R23/R24 only boots on the old Lollipop-era bootloader.** This tablet
   shipped on Nougat, so it must be downgraded to the stock **5.1.0 Lollipop**
   image first. The Lollipop **staging `blob`** partition is what actually rolls
   the bootloader back. No known anti-rollback hard-brick on this device.

## Procedure

### Phase 0 — Firmware downgrade (Nougat → Lollipop 5.1.0)

1. Download `nv-recovery-st-wx-na-wf-5.1.0.zip` (~2.3 GB) from NVIDIA's
   [SHIELD developer OS images](https://developer.nvidia.com/shield-developer-os-images)
   (free dev account). Unzip → `recovery.img boot.img system.img userdata.img blob`.
   Use **only** `wx-na-wf` builds; do **not** use 6.0/7.0 (keeps the new bootloader).
2. Unlock the bootloader (**wipes the device**):
   ```bash
   adb reboot bootloader
   fastboot oem unlock          # Volume Down to select, Power to confirm
   ```
3. Flash the Lollipop image (NVIDIA's verbatim sequence):
   ```bash
   fastboot flash recovery recovery.img
   fastboot flash boot     boot.img
   fastboot flash system   system.img
   fastboot flash userdata userdata.img
   fastboot flash staging  blob
   fastboot reboot
   ```
   The `staging blob` flash applies the bootloader downgrade during reboot — the
   tablet may reboot several times / sit on the logo for minutes. **Do not interrupt.**
4. Verify: `adb shell getprop ro.build.version.release` → `5.1`.
   **Do not relock** — the later steps need an unlocked bootloader.

### Phase 1 — TWRP + MultiROM + kexec  *(pending download links)*

1. `fastboot flash recovery twrp-multirom-*-shieldtablet.img`, reboot to recovery
2. TWRP: install `kexec_patch_stock_*.zip`, reboot to recovery
3. TWRP: install `multirom_shieldtablet_touch_support.zip`, reboot to recovery

### Phase 2 — Install & boot L4T R24.1  *(pending download links)*

Add the L4T R24.1 image as a MultiROM ROM, then select it from the MultiROM boot menu.

## Status

- [x] Identified device: 2014 SHIELD Tablet, Wi-Fi NA (`wx_na_wf`), Tegra124
- [x] Confirmed firmware: Android 7.0 Nougat → downgrade required
- [ ] Phase 0: downgrade to Lollipop 5.1.0
- [ ] Phase 1: TWRP + MultiROM + kexec
- [ ] Phase 2: install & boot L4T R24.1
