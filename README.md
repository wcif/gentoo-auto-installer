# gentoo-auto-installer

Installs Gentoo with Hyprland and the CachyOS kernel from a graphical window. Almost everything is downloaded ready-made instead of compiled.

## Install

1. In the firmware settings, turn **Secure Boot off** and make sure UEFI boot is on.
2. Write the [Gentoo LiveGUI USB image](https://www.gentoo.org/downloads/) to a USB stick of 8 GB or more and start from it.
3. Connect to the internet, open **Konsole** and run:

   ```bash
   git clone https://github.com/wcif/gentoo-auto-installer && ./gentoo-auto-installer/installer.py
   ```

To keep Windows or another Linux, back up first, then shrink one of its partitions from that system to leave at least 40 GB unallocated. Choose "Install next to other systems". The installer only creates new partitions in that free space. If the other system is missing from Gentoo's boot menu, pick it in the firmware boot menu (F12 on a ThinkPad).

Needs a processor with AVX2 (Intel from 2013, AMD from 2015).

## Use

| Keys | Action |
|---|---|
| Super + Q | Terminal |
| Super + R | App launcher |
| Super + E | Files |
| Super + C | Close window |
| Super + L | Lock |
| Super + M | Log out |
| Print | Copy a screenshot of an area |

Settings are in `~/.config/hypr/hyprland.lua`.

## Update, and undo an update

```bash
gentoo-update
```

This takes a snapshot of the system first, and the last five are kept. If an update breaks something, restart, choose **Undo an update** in the boot menu, and pick a snapshot. To make it permanent, run this from there and restart:

```bash
gentoo-update rollback
```

Your files in `/home` are not part of snapshots, so undoing an update never removes them. This also means snapshots are not a backup.

## What comes from where

- **Gentoo stable**: almost everything, prebuilt for modern processors (x86-64-v3) by Gentoo.
- **[hyproverlay](https://codeberg.org/hyproverlay/hyproverlay)**: Hyprland, which Gentoo no longer packages itself.
- **[CachyOS-kernels](https://github.com/Szowisz/CachyOS-kernels)**: the CachyOS kernel and its performance settings.
- **This repository's `binhost` release**: prebuilt copies of what Gentoo does not prebuild. GitHub Actions refreshes it daily. If a package is missing there, it is compiled on your computer instead.

NVIDIA cards use CachyOS's long-term kernel, because NVIDIA's driver is slow to support new ones. The driver is compiled during the install. Cards older than the GTX 750 use the open nouveau driver.
