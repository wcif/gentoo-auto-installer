# gentoo-auto-installer

[![Tests](https://github.com/wcif/gentoo-auto-installer/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/wcif/gentoo-auto-installer/actions/workflows/ci.yml)

**Gentoo with a finished desktop and the CachyOS kernel, in about 11 minutes.**

Installing Gentoo by hand often takes a day of typing commands and compiling. Here you fill in one window and press **Install**. Almost everything is downloaded ready-made, and you still get a real Gentoo with `emerge`, where you can compile whatever you like.

| DarkShadowShell | Noctalia |
|---|---|
| ![Hyprland with DarkShadowShell and its control center](docs/darkshadow.jpg) | ![Hyprland with Noctalia and its Wi-Fi menu](docs/noctalia.jpg) |
| **Waybar** | **Gentoo Hello** |
| ![Hyprland with Waybar](docs/waybar.jpg) | ![The Gentoo Hello app with buttons to update and optimize](docs/hello.jpg) |

## What you get

- **A desktop that is ready to use:** [Hyprland](https://hypr.land) with a choice of three shells, [OXWM](https://github.com/tonybanters/oxwm), or both. Wi-Fi, Bluetooth, sound, notifications and a lock screen are set up.
- **Speed:** the CachyOS kernel and its settings, and programs built for modern processors.
- **Your choice of systemd or OpenRC.**
- **Updates you can undo:** every update takes a snapshot first, which you can start from the boot menu.
- **Gaming in one switch:** Steam, CachyOS Proton, Lutris, Heroic, Discord, MangoHud and GameMode.
- **Buttons instead of commands:** Gentoo Hello updates, optimizes and changes the kernel for you.
- **An installer that does not give up:** if the internet or the power goes away, it continues where it stopped.

## How long it takes

| | Time |
|---|---|
| Installing | 9 to 14 minutes, 11 on average |
| Gaming apps | downloaded in the background after the first start |
| "Optimize my system" (optional) | about an hour, in the background |

Measured over 24 test installs on virtual computers with 4 processor cores and fast internet. Slower internet or an NVIDIA card, whose driver is compiled, makes it longer.

## How it is tested

Every day, GitHub builds the packages and does six complete installs: each shell with systemd and with OpenRC. Each one starts the desktop and checks the internet, sound, passwords, updating and undoing an update.

It also runs on a real AMD ThinkPad, where Wi-Fi, sound and sleep work. **Not tried on a real computer yet:** NVIDIA cards, installing next to Windows, and playing games. If you try one of those, please [say how it went](https://github.com/wcif/gentoo-auto-installer/issues).

## Install

1. In the firmware settings, turn **Secure Boot off** and make sure UEFI boot is on.
2. Write the [Gentoo LiveGUI USB image](https://www.gentoo.org/downloads/) to a USB stick of 8 GB or more and start from it.
3. Connect to the internet, open **Konsole** and run:

   ```bash
   git clone https://github.com/wcif/gentoo-auto-installer && ./gentoo-auto-installer/installer.py
   ```

4. Fill in the window and press **Install**. "Erase the whole disk" deletes everything on the disk you pick. Restart when it is done.

   <img src="docs/installer.png" alt="The installer window, with the disk, account, region and system settings on one page" width="380">

If the installation stops, for example because the internet went away, press **Try again**. After a restart, open the installer again and choose **Continue an installation that stopped**. What is already installed is kept. The log is `/var/log/gentoo-install.log` and never holds your password.

To keep Windows or another Linux, back up first, then shrink one of its partitions from that system to leave at least 40 GB unallocated. Choose "Install next to other systems". The installer only creates new partitions in that free space. If the other system is missing from Gentoo's boot menu, pick it in the firmware boot menu (F12 on a ThinkPad).

Needs a processor with AVX2 (Intel from 2013, AMD from 2015).

### systemd or OpenRC

The init system starts everything when the computer turns on. **systemd** is the default and the best tested. **OpenRC** is Gentoo's own, simpler one. Everything here works with both, and both are downloaded ready-made. It cannot be changed after installing.

### Install without the window

The installer keeps your choices in `/etc/gentoo-auto-installer.conf` on the installed system. Copy that file and add these lines, and another computer installs without any questions. **`MODE=erase` deletes everything on that disk without asking.**

```
DISK=/dev/nvme0n1
MODE=erase
PASSWORD_HASH=what "openssl passwd -6" prints
```

`MODE` can also be `free` (use free space) or `resume` (continue). `ROOT_PASSWORD_HASH` gives root its own password. Without `PASSWORD_HASH`, it asks for a password. Then run:

```bash
sudo ./gentoo-auto-installer/install.sh my-settings.conf
```

## Use

| Action | Hyprland | OXWM |
|---|---|---|
| Terminal | Super + Enter | Super + Enter |
| App launcher | Super + R | Super + D |
| Close window | Super + Q | Super + Q |
| Move window | Super + Shift + arrow keys | Super + Shift + J or K |
| Lock | Super + L | Super + Shift + L |
| Log out | Super + M | Super + Shift + Q |
| Copy a screenshot of an area | Print | Super + S |
| Files | Super + E | Super + E |
| Show all keys | | Super + Shift + / |
| Settings | `~/.config/hypr/hyprland.lua` | `~/.config/oxwm/config.lua` |

Terminals open fish, which suggests commands as you type. Type `bash` for bash. `eix NAME` finds packages, and Flathub is set up for `flatpak install`.

Files opens [Yazi](https://yazi-rs.github.io), a fast file manager in the terminal: move with the arrow keys, open with Enter, quit with Q, and press F1 or ~ for all keys. To open a USB stick, find its name with `lsblk` and run `udisksctl mount -b /dev/NAME`. DarkShadowShell has its own file manager with a window instead.

[Neovim](https://neovim.io) comes with [Tony's settings](https://github.com/tonybanters/nvim): type `nvim` in the terminal. Space is its main key: Space, F, F finds files. Type `:q` and press Enter to quit. His page lists all the keys.

For Wi-Fi, click the network icon in the bar. `nmtui` in a terminal always works too.

If you installed both, press F3 on the login screen to switch. It remembers your choice.

### The shell around Hyprland

The installer asks which one you want. It is the bar, app launcher, Wi-Fi menu, notifications and lock screen.

- **[Noctalia](https://github.com/noctalia-dev/noctalia)**: updated together with the rest of the system. Its settings are at Super + comma, and Super + A opens the control center.
- **[DarkShadowShell](https://github.com/shadowww-dev/DarkShadowShell)**: brings its own Hyprland settings and keys (Super + / lists them, Super + U opens its settings). Put your own changes in `~/.config/hypr/user.lua`. It lives in your home folder, updates from its own settings, and undoing a system update does not undo those.
- **Waybar**: a plain bar with small separate apps.

For the first and last, the keys are in `~/.config/hypr/hyprland.lua` and `shell.lua` next to it.

## Gentoo Hello

Open **Gentoo Hello** from the app launcher to update, optimize, choose the kernel and scheduler, see your graphics driver and add the gaming apps. It runs `gentoo-update` and `gentoo-setup`, which you can also use in a terminal.

The kernel you did not choose stays installed as a spare: in the boot menu, pick **Advanced options**. With an NVIDIA card the kernel cannot be switched. If you replace an NVIDIA card with an AMD or Intel one, press **Remove the driver**.

## Gaming

Turn on **Gaming apps** in the installer, or add them later in Gentoo Hello, to get Steam, CachyOS Proton, Lutris, Heroic, Discord, MangoHud and GameMode. They download in the background after the first start and can take a while. To see whether it is done, open Gentoo Hello or run `flatpak list`.

- **CachyOS Proton:** in Steam, open Settings, Compatibility, and pick **Proton-CachyOS** as the default.
- **GameMode and the MangoHud overlay:** put this in a game's launch options: `gamemoderun mangohud %command%`
- **Controllers:** Xbox and PlayStation controllers work by cable. For Bluetooth, click the Bluetooth icon in the bar.

## Update, and undo an update

```bash
gentoo-update
```

This shows Gentoo's news, updates everything including your Flatpak apps, asks about settings files that both you and the update changed, offers to remove what is no longer needed, and clears old kernels out of the boot menu. It takes a snapshot of the system first, and the last five are kept, plus one of the fresh install that is never deleted. If an update breaks something, restart, choose **Undo an update** in the boot menu, and pick a snapshot. To make it permanent, run this from there and restart:

```bash
gentoo-update rollback
```

Your files in `/home` are not part of snapshots, so undoing an update never removes them. This also means snapshots are not a backup.

## Speed

These are on from the start: the CachyOS kernel, prebuilt programs for modern processors, compressed memory, CachyOS's disk and memory settings, and priorities that keep the program you are using smooth. Two more are up to you:

- **Optimize my system**, in the app launcher, compiles Python, zstd, xz, Mesa, FFmpeg and Hyprland for exactly your processor, in the background. It can take an hour or more. Updates do the same for the ones they replace, while the charger is plugged in. It takes a snapshot first, so you can undo it like an update. After it, do not move the disk to a computer with a different processor.
- **Another scheduler**, which decides what the processor works on. Choose one in Gentoo Hello, and it is used at every start.

## What comes from where

- **Gentoo stable**: almost everything, prebuilt for modern processors (x86-64-v3) by Gentoo.
- **[hyproverlay](https://codeberg.org/hyproverlay/hyproverlay)**: Hyprland, which Gentoo no longer packages itself.
- **[GURU](https://github.com/gentoo/guru)**, Gentoo's user repository: Noctalia, Yazi and what DarkShadowShell needs. Nothing else is taken from it.
- **This repository's `x11-wm/oxwm`**: the recipe for OXWM, built from its official release.
- **[CachyOS-kernels](https://github.com/Szowisz/CachyOS-kernels)**: the CachyOS kernel and its performance settings.
- **This repository's `binhost` release**: prebuilt copies of what Gentoo does not prebuild. GitHub Actions refreshes it daily. If a package is missing there, it is compiled on your computer instead.

NVIDIA cards use CachyOS's long-term kernel, because NVIDIA's driver is slow to support new ones. The driver is compiled during the install. Cards older than the GTX 750 use the open nouveau driver.

## Planned

- A USB image of its own that starts straight into the installer.
