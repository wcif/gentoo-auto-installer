#!/bin/bash
# Tests the parts of install.sh that could destroy data or pick the wrong driver. Needs root for loop devices.
set -euo pipefail
cd "$(dirname "$0")/.."
source ./install.sh
# The kernel's view of the partitions does not matter here, only what is on the disk.
partprobe() { :; }
udevadm() { :; }

tmp=$(mktemp -d) links=()
trap 'partx --delete "$DISK" 2>/dev/null; losetup -j "$tmp/disk" -O NAME -n | xargs -r losetup -d; rm -rf "$tmp" "${links[@]}"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
new_disk() {
	losetup -j "$tmp/disk" -O NAME -n | xargs -r losetup -d
	rm -f "$tmp/disk"; truncate -s "$1" "$tmp/disk"
	DISK=$(losetup --find --show "$tmp/disk")
}
# Runs in a subshell because die exits.
attempt() { (check_disk; partition) >"$tmp/log" 2>&1; }
table() { sgdisk -p "$DISK" | grep -E '^ +[0-9]'; }
sum() { dd if="$DISK" bs=1M skip="$1" count="$2" status=none | sha256sum; }

# Layout: 1 MiB..10 GiB used, 60 GiB free, 10 GiB used, 30 GiB free at the end.
dual_boot_disk() {
	new_disk 110G
	sgdisk -n 1:0:+10G -c 1:windows -n 2:71G:+10G -c 2:nixos "$DISK" >/dev/null
	dd if=/dev/urandom of="$DISK" bs=1M seek=5 count=20 conv=notrunc status=none
	dd if=/dev/urandom of="$DISK" bs=1M seek=$((71 * 1024)) count=20 conv=notrunc status=none
}

dual_boot_disk; MODE=free
before=$(table) data="$(sum 1 30) $(sum $((71 * 1024)) 30)"
attempt || { cat "$tmp/log"; fail "free mode did not work"; }
[[ $(table | head -n2) == "$before" ]] || fail "free mode changed existing partitions"
[[ "$(sum 1 30) $(sum $((71 * 1024)) 30)" == "$data" ]] || fail "free mode changed existing data"
[[ $(table | wc -l) == 4 ]] || fail "free mode should add exactly two partitions"
read -r _ start _ < <(table | sed -n 3p); read -r _ _ end _ < <(table | sed -n 4p)
((start > 10 * 2097152 && end < 71 * 2097152)) || fail "new partitions are outside the largest free area"
sgdisk -v "$DISK" | grep -q 'No problems found' || fail "free mode left a damaged partition table"
echo "ok: installs in free space, existing partitions untouched"

before=$(table)
if attempt; then fail "installed into too little space"; fi
[[ $(table) == "$before" ]] || fail "a refused install changed the disk"
echo "ok: refuses when there is too little free space"

new_disk 100G; echo 'type=83' | sfdisk -q "$DISK"
if attempt; then fail "accepted a non-GPT disk in free mode"; fi
echo "ok: refuses to install alongside on a non-GPT disk"

dual_boot_disk; MODE=erase
attempt || { cat "$tmp/log"; fail "erase mode did not work"; }
[[ $(table | wc -l) == 2 ]] || fail "erase mode should leave exactly two partitions"
echo "ok: erase uses the whole disk"

new_disk 60G; mkfs.ext4 -q "$DISK"; mkdir "$tmp/m"; mount "$DISK" "$tmp/m"
if attempt; then umount "$tmp/m"; fail "erased a mounted disk"; fi
umount "$tmp/m"
echo "ok: refuses a disk that is in use"

INIT=openrc KERNEL=cachyos DESKTOP=both DESKTOP_SHELL=waybar GAMING=no USERNAME=sam HOST=laptop TIMEZONE=UTC LOCALE=en_US.UTF-8 XKB=de
new_disk 60G; MODE=erase; partition >/dev/null
partx --update "$DISK"
mnt=$tmp/m
# udev is not needed for the names if we make them ourselves
efi_dev=${DISK}p1 root_dev=${DISK}p2
mkdir -p /dev/disk/by-partuuid
links=("/dev/disk/by-partuuid/$efi_id" "/dev/disk/by-partuuid/$root_id")
ln -sf "$efi_dev" "${links[0]}"; ln -sf "$root_dev" "${links[1]}"
(format) >"$tmp/log" 2>&1 || { cat "$tmp/log"; fail "could not format"; }
old_efi=$efi_id old_root=$root_id
unset efi_id root_id unpacked XKB USERNAME
find_unfinished
[[ $efi_id == "$old_efi" && $root_id == "$old_root" && $USERNAME == sam && $XKB == de && ! -v unpacked ]] || fail "did not find the stopped installation"
mount "$root_dev" "$mnt"; echo unpacked=yes >>"$mnt/@/.unfinished"; umount "$mnt"
find_unfinished; [[ $unpacked == yes ]] || fail "would unpack the base system twice"
echo "ok: finds an installation that stopped, with its settings"
mount "$root_dev" "$mnt"; rm "$mnt/@/.unfinished"; umount "$mnt"; unset root_id
if (find_unfinished) >/dev/null 2>&1; then fail "would continue on top of a finished system"; fi
echo "ok: leaves a finished system alone"

# shellcheck disable=SC2016
printf '%s\n' '# my laptop' '' 'HOST=from-file' 'PASSWORD_HASH=$6$a$b=c' >"$tmp/conf"
load_settings "$tmp/conf"
# shellcheck disable=SC2016
[[ $HOST == from-file && $PASSWORD_HASH == '$6$a$b=c' ]] || fail "settings file was read wrong"
echo 'PATH=/tmp' >"$tmp/conf"
if (load_settings "$tmp/conf") 2>/dev/null; then fail "a settings file could set anything"; fi
echo "ok: reads a settings file"

mkdir -p "$tmp/src/hyproverlay" "$tmp/repos"; tar -czf "$tmp/repos.tar.gz" -C "$tmp/src" hyproverlay
(release=file://$tmp; fetch_overlays "$tmp/repos"); [[ -d $tmp/repos/hyproverlay ]] || fail "recipes were not unpacked"
if (release=file://$tmp/missing; fetch_overlays "$tmp/repos") >/dev/null 2>&1; then fail "ignored a failed download"; fi
echo "ok: gets the recipes, and stops before the disk if it cannot"

keymaps=$(for XKB in us de gb tr ru e; do console_keymap; done)
[[ $keymaps == $'us\nde\nuk\ntrq\nus\nus' ]] || fail "wrong console keyboards: $keymaps"
echo "ok: knows the console's keyboard names"

PCI_ROOT=$tmp/pci
gpu() { # expected-driver expected-other vendor:device...
	local want="$1 $2" i=0 g; shift 2; rm -rf "$PCI_ROOT"
	for g; do mkdir -p "$PCI_ROOT/$((++i))"; echo 0x030000 >"$PCI_ROOT/$i/class"; echo "0x${g%:*}" >"$PCI_ROOT/$i/vendor"; echo "0x${g#*:}" >"$PCI_ROOT/$i/device"; done
	detect_nvidia
	[[ "$nvidia $other_gpu" == "$want" ]] || fail "GPUs $*: got $nvidia $other_gpu, wanted $want"
}
gpu none yes 1002:1636        # ThinkPad L14 Gen 1 AMD (Renoir)
gpu legacy no 10de:1b81       # GTX 1070
gpu current no 10de:2684      # RTX 4090
gpu none no 10de:1187         # GTX 760, too old for a supported driver
gpu legacy yes 1002:1636 10de:1b81
echo "ok: picks the right NVIDIA driver"
