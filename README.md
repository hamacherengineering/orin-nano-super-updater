# Jetson Orin Nano Super Updater

Unofficial helper script for enabling the NVIDIA Jetson Orin Nano Developer Kit "Super" bootloader state from the Jetson itself, without an x86 Ubuntu host.

This repository is for the narrow case where Jetson Linux already boots on the Jetson and NVIDIA's Super QSPI capsule is present locally, but the device is still reported as the non-Super Orin Nano Developer Kit. It is not a replacement for NVIDIA SDK Manager, Force Recovery flashing, or the official JetPack 5.1.3 bridge flow for factory-firmware devices.

## Why this exists

NVIDIA refreshed the Jetson Orin Nano Developer Kit as the Jetson Orin Nano Super Developer Kit through software. NVIDIA states that existing Jetson Orin Nano Developer Kits can receive the Super performance uplift with a software upgrade. On the 8GB kit, Super raises the published AI performance from 40 to 67 sparse INT8 TOPS, memory bandwidth from 68 GB/s to 102 GB/s, and adds higher power modes including `25W` and `MAXN SUPER`.

The boot firmware matters because the Jetson Orin Nano Developer Kit stores Jetson UEFI firmware in QSPI-NOR flash. The firmware must match the JetPack release being booted. Older factory firmware cannot boot newer JetPack 6.x or JetPack 7.2 media until the QSPI firmware has been updated.

NVIDIA now documents hostless setup paths:

- JetPack 7.2: create a Jetson ISO USB stick from Windows, macOS, or Linux, then install Jetson Linux to microSD or NVMe on the Jetson. JetPack 7.2 requires JetPack 6.x-generation QSPI firmware before booting the ISO.
- JetPack 6.x: use the microSD-only update path when no Ubuntu x86_64 host is available. For older factory firmware, this uses a JetPack 5.1.3 bridge SD image and the `nvidia-l4t-jetson-orin-nano-qspi-updater` package.

## What the script does

`scripts/enable_jetson_orin_nano_super.sh`:

1. Verifies that it is running on a Jetson Orin Nano Developer Kit.
2. Prints and logs the current device tree, boot-control, UEFI variable, `nvpmodel`, and clock state.
3. Backs up `/etc/nv_boot_control.conf`.
4. Rewrites `TNSPEC` and `COMPATIBLE_SPEC` from `jetson-orin-nano-devkit-` to `jetson-orin-nano-devkit-super-`.
5. Runs NVIDIA's local bootloader config helper.
6. Stages NVIDIA's local Super QSPI capsule:

   ```text
   /opt/ota_package/t23x/TEGRA_BL_3767_super.Cap
   ```

7. Tells you to reboot so UEFI can apply the capsule update.
8. Optionally selects `MAXN SUPER` with `nvpmodel -m 2` after the board is already in Super state.

## Requirements

- NVIDIA Jetson Orin Nano Developer Kit, tested target: module `P3767-0005`.
- Jetson Linux that already boots on the Jetson.
- NVIDIA Super capsule and helper scripts already installed:
  - `/opt/ota_package/t23x/TEGRA_BL_3767_super.Cap`
  - `/opt/nvidia/l4t-bootloader-config/nv-l4t-bootloader-config.sh`
  - `/usr/sbin/nv_bootloader_capsule_updater.sh`
- Stable power from the official 19 V DC supply.
- Working cooling. Do not use `MAXN SUPER` until the fan and heatsink are confirmed.

If any required NVIDIA file is missing, stop and follow NVIDIA's official update path for your JetPack version.

## Quick start

Clone the repository on the Jetson:

```bash
git clone https://github.com/hamacherengineering/orin-nano-super-updater.git
cd orin-nano-super-updater
```

Inspect the current state first:

```bash
sudo ./scripts/enable_jetson_orin_nano_super.sh --verify-only
```

Stage the Super capsule:

```bash
sudo ./scripts/enable_jetson_orin_nano_super.sh --yes
sudo reboot
```

After the reboot, verify the state:

```bash
sudo ./scripts/enable_jetson_orin_nano_super.sh --verify-only
```

If the board now reports Super state, switch to MAXN SUPER:

```bash
sudo ./scripts/enable_jetson_orin_nano_super.sh --verify-only --set-maxn
```

Logs are written to:

```text
/var/log/jetson-orin-nano-super/<timestamp>/
```

## Official hostless paths

Use NVIDIA's official path instead of this script when:

- the Jetson still has factory firmware older than UEFI/QSPI `36.0`;
- the target JetPack image does not boot;
- the display stays black or drops into UEFI shell;
- the Super capsule file is not present on the Jetson;
- you need a clean reinstall, NVMe flashing, or recovery.

For JetPack 7.2, NVIDIA's recommended first-time no-Ubuntu-host path is Jetson ISO on a USB stick. Starting with JetPack 7.2, SD-card images are not supported for that release; the ISO must be written to USB and installs Jetson Linux to microSD or NVMe.

For older factory firmware, NVIDIA documents a JetPack 6.x update path:

1. Check the UEFI/QSPI firmware version.
2. If it is older than `36.0`, boot the updated JetPack 5.1.3 microSD image.
3. Let the first firmware update schedule and complete.
4. Install `nvidia-l4t-jetson-orin-nano-qspi-updater`.
5. Reboot and let the QSPI update complete.
6. Power off, insert the target JetPack media, and boot the target release.
7. Complete any final firmware update.
8. Select `MAXN SUPER` when the setup is complete.

## Risks

- QSPI/UEFI updates are firmware updates. Do not remove power while an update is running.
- The official update flow can involve several reboots. Wait until firmware update screens complete.
- JetPack 7.2's ISO installer may prompt for a QSPI capsule update and waits only briefly for confirmation. Missing that prompt can cause a later install failure.
- `MAXN SUPER` is uncapped. If the module exceeds thermal or power limits, it can throttle. Validate thermals with `tegrastats` under your real workload.
- The Jetson Orin Nano Developer Kit USB-C port is for data/recovery, not display. Use DisplayPort for local display.
- Installer flows can erase the selected target storage. Confirm microSD/NVMe selection before starting an install.
- If the board no longer boots, use NVIDIA's Force Recovery and SDK Manager/flash-script path from an Ubuntu x86_64 host.

## Useful checks

Power mode:

```bash
sudo nvpmodel -q
```

Thermals and power:

```bash
sudo tegrastats
```

Bootloader slots:

```bash
sudo nvbootctrl dump-slots-info
```

UEFI firmware version can also be checked from the UEFI setup menu by pressing `Esc` during boot, or over the serial console.

## Sources

- [NVIDIA Jetson Orin Nano Super Developer Kit product page](https://www.nvidia.com/en-us/autonomous-machines/embedded-systems/jetson-orin/nano-super-developer-kit/)
- [NVIDIA Technical Blog: Jetson Orin Nano Developer Kit Gets a "Super" Boost](https://developer.nvidia.com/blog/nvidia-jetson-orin-nano-developer-kit-gets-a-super-boost/)
- [NVIDIA Technical Blog: JetPack 6.2 Brings Super Mode](https://developer.nvidia.com/blog/nvidia-jetpack-6-2-brings-super-mode-to-nvidia-jetson-orin-nano-and-jetson-orin-nx-modules/)
- [NVIDIA Jetson Orin Nano Developer Kit Quick Start Guide](https://docs.nvidia.com/jetson/orin-nano-devkit/user-guide/latest/quick_start.html)
- [NVIDIA JetPack 6.x Update Path](https://docs.nvidia.com/jetson/orin-nano-devkit/user-guide/latest/update_firmware.html)
- [NVIDIA BSP Setup](https://docs.nvidia.com/jetson/orin-nano-devkit/user-guide/latest/setup_bsp.html)
- [NVIDIA How-to Guides](https://docs.nvidia.com/jetson/orin-nano-devkit/user-guide/latest/howto.html)
- [NVIDIA Troubleshooting Guide](https://docs.nvidia.com/jetson/orin-nano-devkit/user-guide/latest/troubleshoot.html)

## Disclaimer

This project is not affiliated with or endorsed by NVIDIA. It only orchestrates files and tools that NVIDIA ships on Jetson Linux. Use it at your own risk and keep a recovery path available.
