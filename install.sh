#!/bin/bash
# Installs Gentoo with Hyprland, OXWM or both. installer.py runs this as root with the settings in the
# environment and the passwords on stdin (the user's, then root's; without a second line root gets the same). Lines starting with "==> " drive its progress bar.
# install.sh FILE takes the settings from a file instead. MODE=resume continues an installation that stopped.
set -euo pipefail

here=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
mnt=/mnt/gentoo
mirror=https://distfiles.gentoo.org/releases/amd64/autobuilds
release=$(awk '/^sync-uri/ {print $3}' "$here/portage/binrepos.conf/hypr.conf")
min_gib=40
files=$here/files
conf=/etc/gentoo-auto-installer.conf # on the installed system
log=/var/log/gentoo-install.log # never holds a password, not even hashed
settings=(INIT KERNEL DESKTOP DESKTOP_SHELL GAMING USERNAME HOST TIMEZONE LOCALE XKB)

step() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# Reads KEY=value lines. Never sourced, so a file can only set these.
load_settings() {
	local key value
	while IFS='=' read -r key value || [[ -n $key ]]; do
		if [[ -z $key || $key == \#* ]]; then continue; fi
		[[ " DISK MODE PASSWORD_HASH ROOT_PASSWORD_HASH efi_id unpacked ${settings[*]} " == *" $key "* ]] ||
			die "Unknown setting in $1: $key"
		printf -v "$key" %s "$value"
	done <"$1"
}

check_settings() {
	local key
	for key in "${settings[@]}"; do [[ -v $key ]] || die "Missing setting: $key"; done
	[[ $MODE == erase || $MODE == free || $MODE == resume ]] || die "MODE must be erase, free or resume"
	[[ $INIT == systemd || $INIT == openrc ]] || die "INIT must be systemd or openrc"
	[[ $KERNEL == cachyos || $KERNEL == gentoo ]] || die "KERNEL must be cachyos or gentoo"
	[[ $DESKTOP == hyprland || $DESKTOP == oxwm || $DESKTOP == both ]] || die "DESKTOP must be hyprland, oxwm or both"
	[[ $DESKTOP_SHELL == noctalia || $DESKTOP_SHELL == darkshadow || $DESKTOP_SHELL == waybar ]] ||
		die "DESKTOP_SHELL must be noctalia, darkshadow or waybar"
	[[ $GAMING == yes || $GAMING == no ]] || die "GAMING must be yes or no"
	[[ $USERNAME =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || die "Invalid username: $USERNAME"
	[[ $HOST =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || die "Invalid computer name: $HOST"
	[[ $XKB =~ ^[a-z]+$ ]] || die "Invalid keyboard layout: $XKB"
	[[ $LOCALE =~ ^[A-Za-z_@]+\.UTF-8$ ]] || die "Invalid language: $LOCALE"
	[[ $TIMEZONE =~ ^[A-Za-z0-9_/+-]+$ && -f /usr/share/zoneinfo/$TIMEZONE ]] || die "Unknown timezone: $TIMEZONE"
}

# Unpacks the Hyprland and CachyOS recipes into $1, from the same build as the prebuilt packages so the
# two always match. Runs before the disk is touched, so an outage cannot leave a half-installed computer.
fetch_overlays() {
	curl -fsSL --retry 5 --retry-connrefused "$release/repos.tar.gz" | tar -xz -C "$1" ||
		die "Could not download the package recipes. Your disk was not changed. Check the connection and try again."
}

# DarkShadowShell has no Gentoo package: it lives in the home folder and updates itself from its own Settings.
fetch_darkshadow() {
	git clone --quiet --depth 1 https://github.com/shadowww-dev/DarkShadowShell.git "$1" ||
		die "Could not download DarkShadowShell. Your disk was not changed. Check the connection and try again."
}

check_disk() {
	[[ -b ${DISK:=} ]] || die "${DISK:-DISK} is not a disk"
	[[ -z $(lsblk -nro MOUNTPOINTS "$DISK" | tr -d '[:space:]') ]] || die "$DISK is in use. Unmount it first."
	if lsblk -nro TYPE "$DISK" | grep -qvE '^(disk|part|loop)$'; then
		die "$DISK has an unlocked encrypted, LVM or RAID volume. Close it first."
	fi
}

# Loads what the installation that stopped on $DISK had chosen. Only an unfinished one has the marker, so a
# working system is never touched.
find_unfinished() {
	local part top
	top=$(mktemp -d)
	for part in $(lsblk -nrpo NAME,TYPE "$DISK" | awk '$2 == "part" {print $1}'); do
		[[ $(blkid -p -s PART_ENTRY_NAME -o value "$part") == gentoo-root ]] || continue
		mount -o subvol=@ "$part" "$top" 2>/dev/null || continue
		if [[ -s $top/.unfinished ]]; then
			load_settings "$top/.unfinished"
			root_id=$(blkid -p -s PART_ENTRY_UUID -o value "$part")
		fi
		umount "$top"
	done
	[[ -v root_id ]] || die "There is no stopped installation on $DISK that can continue. Choose another way to install."
}

# Creates the EFI and root partitions in the largest free area of $DISK and never touches an
# existing partition. In erase mode the partition table is cleared first, so that area is the whole disk.
partition() {
	if [[ $MODE == erase ]]; then
		wipefs --all --force "$DISK"
		sgdisk --clear "$DISK"
	elif [[ $(blkid -p -s PTTYPE -o value "$DISK") != gpt ]]; then
		die "$DISK does not use a GPT partition table, so installing alongside is not possible"
	fi

	local sector first last align start efi_end
	sector=$(blockdev --getss "$DISK")
	first=$(sgdisk --first-in-largest "$DISK" | tail -n1)
	last=$(sgdisk --end-of-largest "$DISK" | tail -n1)
	(((last - first) * sector >= min_gib * 1024 ** 3)) ||
		die "The largest free area on $DISK is $(((last - first) * sector / 1024 ** 3)) GiB; $min_gib GiB is needed. Shrink a partition first."
	align=$((1024 ** 2 / sector))
	start=$(((first + align - 1) / align * align))
	efi_end=$((start + 1024 ** 3 / sector - 1))

	efi_id=$(uuidgen) root_id=$(uuidgen)
	sgdisk \
		--new "0:$start:$efi_end" --typecode 0:ef00 --change-name 0:gentoo-efi --partition-guid "0:$efi_id" \
		--new "0:$((efi_end + 1)):$last" --typecode 0:8304 --change-name 0:gentoo-root --partition-guid "0:$root_id" \
		"$DISK"
	partprobe "$DISK"
	udevadm settle
}

format() {
	# Looked up by the IDs just generated, so an existing partition can never be formatted by mistake.
	local efi=/dev/disk/by-partuuid/$efi_id root=/dev/disk/by-partuuid/$root_id sub key
	[[ -b $efi && -b $root ]] || die "The new partitions did not appear"
	mkfs.vfat -F 32 -n GENTOO-EFI "$efi"
	mkfs.btrfs --force --label gentoo "$root"

	mkdir -p "$mnt"
	mount "$root" "$mnt"
	for sub in @ @home @snapshots @cache; do btrfs subvolume create "$mnt/$sub"; done
	{
		for key in "${settings[@]}"; do echo "$key=${!key}"; done
		echo "efi_id=$efi_id"
	} >"$mnt/@/.unfinished"
	umount "$mnt"
}

mount_target() {
	local efi=/dev/disk/by-partuuid/$efi_id root=/dev/disk/by-partuuid/$root_id opts=noatime,compress=zstd:1
	mkdir -p "$mnt"
	mount -o "$opts,subvol=@" "$root" "$mnt"
	mkdir -p "$mnt"/{home,.snapshots,var/cache,efi}
	mount -o "$opts,subvol=@home" "$root" "$mnt/home"
	mount -o "$opts,subvol=@snapshots" "$root" "$mnt/.snapshots"
	mount -o "$opts,subvol=@cache" "$root" "$mnt/var/cache"
	mount -o umask=0077 "$efi" "$mnt/efi"

	local root_fs efi_fs
	root_fs=$(blkid -s UUID -o value "$root")
	efi_fs=$(blkid -s UUID -o value "$efi")
	mkdir -p "$mnt/etc"
	# "/" has no subvol= on purpose: the boot menu decides, so a snapshot can boot as "/".
	fstab="UUID=$root_fs / btrfs $opts 0 0
UUID=$root_fs /home btrfs $opts,subvol=@home 0 0
UUID=$root_fs /.snapshots btrfs $opts,subvol=@snapshots 0 0
UUID=$root_fs /var/cache btrfs $opts,subvol=@cache 0 0
UUID=$efi_fs /efi vfat umask=0077 0 2"
}

unpack_base() {
	local path
	path=$(curl -fsSL "$mirror/latest-stage3-amd64-desktop-$INIT.txt" | awk '/^[0-9].*\.tar\.xz /{print $1}')
	[[ -n $path ]] || die "Could not find the current Gentoo base system"
	curl -fsSL --retry 3 -o "$mnt/stage3.tar.xz" "$mirror/$path"
	curl -fsSL --retry 3 -o "$mnt/stage3.asc" "$mirror/$path.asc"

	GNUPGHOME=$(mktemp -d)
	export GNUPGHOME
	gpg --quiet --import /usr/share/openpgp-keys/gentoo-release.asc
	gpg --verify "$mnt/stage3.asc" "$mnt/stage3.tar.xz" || die "The base system failed its signature check"

	tar -xpf "$mnt/stage3.tar.xz" --xattrs-include='*.*' --numeric-owner -C "$mnt"
	rm "$mnt"/stage3.{tar.xz,asc}
	echo unpacked=yes >>"$mnt/.unfinished"
}

# Also when continuing, so a newer installer brings its fixes.
copy_settings() {
	local repos=$mnt/var/db/repos
	echo "$fstab" >"$mnt/etc/fstab"
	# arch-chroot only shares the live system's DNS settings if this file exists.
	rm -f "$mnt/etc/resolv.conf"
	cp -L /etc/resolv.conf "$mnt/etc/resolv.conf"
	cp -r "$here/portage/." "$mnt/etc/portage/"
	rm -rf "$repos"/{hyproverlay,CachyOS-kernels,guru,gentoo-auto-installer} "$mnt/var/tmp/darkshadowshell"
	mkdir -p "$repos"
	cp -r "$overlays/." "$repos/"
	# This repository is one too (OXWM), and updates keep it in sync with GitHub.
	cp -r "$here" "$repos/gentoo-auto-installer"
	if [[ -d $darkshadow ]]; then cp -r "$darkshadow" "$mnt/var/tmp/darkshadowshell"; fi
}

pkg() { emerge --quiet-build --jobs=4 --load-average="$(nproc)" "$@"; }

# Sets nvidia=none|legacy|current. Device IDs rise with each generation: 0x1340 is the first
# Maxwell (GTX 750/900), 0x1e00 the first Turing (RTX 20). Older than Maxwell uses the open nouveau driver.
detect_nvidia() {
	nvidia=none other_gpu=no
	local dev id
	for dev in "${PCI_ROOT:-/sys/bus/pci/devices}"/*; do
		[[ $(<"$dev/class") == 0x03* ]] || continue
		if [[ $(<"$dev/vendor") != 0x10de ]]; then other_gpu=yes; continue; fi
		id=$(($(<"$dev/device")))
		if ((id >= 0x1e00)); then nvidia=current; elif ((id >= 0x1340)); then nvidia=legacy; fi
	done
}

# The text console names some keyboard layouts differently. This is what systemd's table (kbd-model-map) says.
console_keymap() {
	local names=" de es fi fr hu ie il lv nl no be=be-latin1 br=br-abnt2 ca=cf ch=sg cz=cz-lat2 dk=dk-latin1 ee=et gb=uk \
hr=croat is=is-latin1 it=it2 jp=jp106 latam=la-latin1 lt=lt.baltic pl=pl2 pt=pt-latin1 ro=ro_std rs=sr-latin \
se=sv-latin1 si=slovene sk=sk-qwerty tj=tj_alt-UTF8 tr=trq "
	if [[ $names =~ " $XKB="([^ ]+) ]]; then echo "${BASH_REMATCH[1]}"
	elif [[ $names == *" $XKB "* ]]; then echo "$XKB"
	else echo us; fi
}

# service NAME ACTION, with either init system.
service() { if command -v systemctl >/dev/null; then systemctl "$2" "$1"; else rc-service "$1" "$2"; fi; }

# Also run by gentoo-setup, on a system that was installed without the gaming apps.
setup_gaming() {
	pkg --noreplace @gaming
	ln -sf "$files/gaming-setup" /usr/local/bin/
	if [[ $INIT == systemd ]]; then
		install -m644 "$files/gaming-setup.service" /etc/systemd/system/gaming-setup.service
		systemctl enable gaming-setup
	else
		install -m755 "$files/gaming-setup.initd" /etc/init.d/gaming-setup
		rc-update add gaming-setup default
	fi
	usermod --append --groups gamemode "$USERNAME"
}

# Runs DarkShadowShell's own installer as the user. It replaces our Hyprland settings, but keeps their keyboard layout.
setup_darkshadow() {
	local home=/home/$USERNAME
	install -d -o "$USERNAME" -g "$USERNAME" "$home"/.local{,/share}
	rm -rf "$home/.local/share/darkshadowshell"
	mv /var/tmp/darkshadowshell "$home/.local/share/"
	chown -R "$USERNAME:" "$home/.local"
	runuser -u "$USERNAME" -- env HOME="$home" USER="$USERNAME" SHELL=/bin/bash PATH="$home/.local/bin:$PATH" \
		bash "$home/.local/share/darkshadowshell/install.sh" --yes --no-packages --wm=hyprland \
		--skip=nautilus,calendar,mpvpaper </dev/null || true
	# Its exit code says nothing useful, so look at the result.
	grep -q rice- "$home/.config/hypr/hyprland.lua" || die "DarkShadowShell could not be set up"
	# Only once, also when the installation is continued: a key that is set twice moves the window twice.
	grep -q window.move "$home/.config/hypr/user.lua" || cat >>"$home/.config/hypr/user.lua" <<-'EOF'

		-- Move the window with SUPER + SHIFT + arrow keys
		for _, dir in ipairs({ "left", "right", "up", "down" }) do
		    hl.bind("SUPER + SHIFT + " .. dir, hl.dsp.window.move({ direction = dir }))
		end
	EOF
}

# Tony's settings have no license, so they come from his own repository. The first start downloads the add-ons, so do
# it now. Not worth stopping the installation for: Neovim works without them, and gets missing add-ons when it starts.
setup_neovim() {
	local home=/home/$USERNAME
	step "Setting up Neovim"
	[[ -e $home/.config/nvim ]] || runuser -u "$USERNAME" -- git clone --quiet --depth 1 https://github.com/tonybanters/nvim.git "$home/.config/nvim" &&
		runuser -u "$USERNAME" -- env HOME="$home" timeout 300 nvim --headless +qa </dev/null ||
		echo "Could not set up Neovim completely."
}

# What systemd does by itself or with a few "enable"s. Runs after everything is installed.
setup_openrc() {
	local service user=/home/$USERNAME/.config/rc/runlevels
	# Text consoles own the first six screens.
	sed -i 's/^vt = 1$/vt = 7/' /etc/greetd/config.toml
	sed -i 's/^DISPLAYMANAGER=.*/DISPLAYMANAGER="greetd"/' /etc/conf.d/display-manager
	# The same compressed memory that CachyOS's settings give systemd.
	cat >/etc/conf.d/zram-init <<-'EOF'
		load_on_start=yes
		unload_on_stop=yes
		num_devices=1
		type0=swap
		flag0=100
		size0=$(awk '/^MemTotal/ {print int($2 / 1024)}' /proc/meminfo)
		algo0=zstd
	EOF
	# CachyOS's settings hand DNS to systemd-resolved. A file with the same name here replaces theirs.
	install -D -m644 /dev/stdin /etc/NetworkManager/conf.d/dns.conf <<<$'[main]\ndns=default'
	# Without the cleanup, the scheduler it started keeps running when the service stops.
	printf '%s\n' rc_need=dbus rc_cgroup_cleanup=yes >/etc/conf.d/scx_loader
	# Gentoo unlocks the saved passwords before the login has its runtime folder, so no app finds them. Unlock them
	# after it, and only once: the user's services would start a second, locked copy.
	sed -i '/^session/d' /etc/pam.d/greetd
	printf '%s\n' 'session include system-login' 'session optional pam_gnome_keyring.so auto_start' >>/etc/pam.d/greetd
	sed -i 's/system-local-login/system-login/' /etc/pam.d/openrc-user
	rc-update add elogind boot
	for service in dbus sysklogd NetworkManager chronyd zram-init bluetooth power-profiles-daemon scx_loader ananicy-cpp.initd display-manager; do
		rc-update add "$service" default
	done
	# Nothing here is mounted over the network, and without Wi-Fi this would wait for it.
	rc-update --quiet delete netmount default || true

	# Sound and the desktop share one message bus per user. It is in "boot" because logging in waits for that.
	mkdir -p "$user"/{boot,default}
	ln -sf /etc/user/init.d/dbus "$user/boot/"
	ln -sf /etc/user/init.d/{pipewire,pipewire-pulse,wireplumber} "$user/default/"
	chown -R "$USERNAME:" "/home/$USERNAME/.config"
	# shellcheck disable=SC2016 # expanded at login
	echo '[ ! -S "$XDG_RUNTIME_DIR/bus" ] || export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"' >/etc/profile.d/session-bus.sh
}

# When an installation continues, all of this runs again, and Portage skips what is already installed.
in_chroot() {
	set +u; source /etc/profile; set -u

	step "Setting language, time and keyboard"
	ln -sf "../usr/share/zoneinfo/$TIMEZONE" /etc/localtime
	grep -qxF "$LOCALE UTF-8" /etc/locale.gen || echo "$LOCALE UTF-8" >>/etc/locale.gen
	locale-gen
	echo "$HOST" >/etc/hostname
	if [[ $INIT == systemd ]]; then
		echo "LANG=$LOCALE" >/etc/locale.conf
		echo "KEYMAP=$(console_keymap)" >/etc/vconsole.conf
		systemd-machine-id-setup
	else
		echo "LANG=$LOCALE" >/etc/env.d/02locale
		env-update
		sed -i "s/^keymap=.*/keymap=\"$(console_keymap)\"/" /etc/conf.d/keymaps
		dbus-uuidgen --ensure=/etc/machine-id
	fi

	# Compiling needs about 2 GB of memory per job. More jobs than that can make the computer run out.
	local jobs=$((($(awk '/^MemTotal/ {print $2}' /proc/meminfo) / 1024 ** 2 + 1) / 2)) threads
	threads=$(nproc)
	((jobs >= 1)) || jobs=1
	echo "MAKEOPTS=\"-j$((jobs < threads ? jobs : threads))\"" >>/etc/portage/make.conf

	step "Downloading the package list"
	getuto
	emerge-webrsync --quiet
	eselect news read --quiet all # only what is new from now on matters

	detect_nvidia
	if [[ $nvidia != none ]]; then
		echo 'x11-drivers/nvidia-drivers dist-kernel' >/etc/portage/package.use/nvidia
		# NVIDIA's driver lags behind new kernels, so stay on the long-term CachyOS kernel.
		printf '%s\n' '>=sys-kernel/cachyos-kernel-bin-6.19' '>=virtual/dist-kernel-6.19' >/etc/portage/package.mask/nvidia
		if [[ $nvidia == legacy ]]; then
			echo '>=x11-drivers/nvidia-drivers-581' >>/etc/portage/package.mask/nvidia
		fi
	fi
	if [[ $KERNEL == gentoo ]]; then
		rm -f /etc/portage/package.mask/cachyos-kernel
		echo 'virtual/dist-kernel::CachyOS-kernels' >/etc/portage/package.mask/gentoo-kernel
	fi

	step "Updating the base system"
	pkg --update --deep --newuse @world

	local sets=(@desktop-base)
	if [[ $DESKTOP != oxwm ]]; then sets+=(@desktop-hyprland "@shell-$DESKTOP_SHELL"); fi
	if [[ $DESKTOP != hyprland ]]; then sets+=(@desktop-oxwm); fi
	if [[ $DESKTOP != hyprland || $DESKTOP_SHELL != darkshadow ]]; then sets+=(@file-manager); fi # DarkShadowShell has its own
	if [[ $INIT == openrc ]]; then sets+=(@desktop-openrc); fi
	step "Installing the desktop"
	pkg --noreplace "${sets[@]}"
	if grep -q GenuineIntel /proc/cpuinfo; then pkg --noreplace sys-firmware/intel-microcode; fi # AMD's is in linux-firmware
	eix-update --quiet
	flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo ||
		echo "Flathub could not be added. Everything else works."

	step "Installing the boot menu"
	grep -q "Added by the installer" /etc/default/grub || cat >>/etc/default/grub <<-EOF

		# Added by the installer
		GRUB_TIMEOUT=3
		GRUB_DISABLE_OS_PROBER=false
		GRUB_CMDLINE_LINUX_DEFAULT="quiet nowatchdog zswap.enabled=0$([[ $nvidia != none ]] && echo ' nvidia-drm.modeset=1')"
	EOF
	# Links, because updates keep this repository in sync with GitHub, and so these get their fixes.
	ln -sf "$files/41_snapshots" /etc/grub.d/
	ln -sf "$files"/gentoo-{update,setup,hello} /usr/local/bin/
	mkdir -p /usr/local/share/applications
	ln -sf "$files"/gentoo-{optimize,hello}.desktop /usr/local/share/applications/
	if [[ $INIT == systemd ]]; then install -m644 "$files/gentoo-optimize.service" /etc/systemd/system/gentoo-optimize.service; fi
	grub-install --target=x86_64-efi --efi-directory=/efi --removable
	if [[ -d /sys/firmware/efi/efivars ]]; then
		grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=Gentoo
	fi

	step "Installing the $KERNEL kernel"
	if [[ $KERNEL == cachyos ]]; then pkg --noreplace sys-kernel/cachyos-kernel-bin; else pkg --noreplace sys-kernel/gentoo-kernel-bin; fi
	if [[ $nvidia != none ]]; then
		step "Building the NVIDIA driver"
		pkg --noreplace x11-drivers/nvidia-drivers
	fi
	grub-mkconfig -o /boot/grub/grub.cfg

	step "Creating your account"
	id "$USERNAME" &>/dev/null || useradd --create-home --groups wheel,video,audio,input,plugdev "$USERNAME" # plugdev may set up Wi-Fi
	# shellcheck disable=SC2016 # expanded by the user's shell
	grep -qs "exec fish" "/home/$USERNAME/.bashrc" || echo '[[ $- != *i* || -n ${BASH_EXECUTION_STRING-} || $(</proc/$PPID/comm) == fish ]] || exec fish # type bash to get bash' \
		>>"/home/$USERNAME/.bashrc"
	install -D -m440 /dev/stdin /etc/sudoers.d/wheel <<<'%wheel ALL=(ALL:ALL) ALL'
	# Password windows ask for root's password by default. This makes them take the user's own, like sudo.
	install -D -m644 /dev/stdin /etc/polkit-1/rules.d/49-wheel.rules <<<'polkit.addAdminRule(function() { return ["unix-group:wheel"]; });'
	local config=/home/$USERNAME/.config
	mkdir -p "$config"
	local login=start-hyprland
	if [[ $DESKTOP != oxwm ]]; then
		cp -r "$files/hypr" "$config/"
		sed -i "s/@XKB@/$XKB/" "$config/hypr/hyprland.lua"
		case $DESKTOP_SHELL in
			noctalia) cp -r "$files/noctalia" "$config/" ;;
			waybar)
				cp -r "$files/waybar" "$config/"
				cp /usr/share/hypr/{hyprlock,hypridle}.conf "$config/hypr/"
				if [[ $INIT == openrc ]]; then sed -i 's/systemctl suspend/loginctl suspend/' "$config/hypr/hypridle.conf"; fi
				;;
		esac
		if [[ $DESKTOP_SHELL != darkshadow ]]; then cp "$files/shell/$DESKTOP_SHELL.lua" "$config/hypr/shell.lua"; fi
		if [[ $nvidia != none && $other_gpu == no ]]; then
			printf '%s\n' '' 'hl.env("LIBVA_DRIVER_NAME", "nvidia")' 'hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")' >>"$config/hypr/hyprland.lua"
		fi
	else
		login="startx /usr/bin/oxwm"
	fi
	if [[ $DESKTOP != hyprland ]]; then
		# OXWM's own default config, which matches the installed version, plus autostart and hardware keys.
		mkdir -p "$config/oxwm"
		cat /usr/share/oxwm/config.lua "$files/oxwm-extra.lua" >"$config/oxwm/config.lua"
		mkdir -p /etc/X11/xorg.conf.d
		sed "s/@XKB@/$XKB/" "$files/00-keyboard.conf" >/etc/X11/xorg.conf.d/00-keyboard.conf
	fi
	chown -R "$USERNAME:" "$config"
	if [[ $DESKTOP != oxwm && $DESKTOP_SHELL == darkshadow ]]; then
		step "Setting up DarkShadowShell"
		setup_darkshadow
	fi
	setup_neovim
	if [[ $GAMING == yes ]]; then
		step "Setting up the gaming apps"
		setup_gaming
	fi

	cat >/etc/greetd/config.toml <<-EOF
		[terminal]
		vt = 1

		[default_session]
		command = "tuigreet --time --remember --remember-session --asterisks --sessions /usr/share/wayland-sessions --xsessions /usr/share/xsessions --cmd '$login'"
		user = "greetd"
	EOF
	install -d -o greetd -g greetd /var/cache/tuigreet
	if [[ $INIT == openrc ]]; then setup_openrc; return; fi
	# systemd points /etc/resolv.conf at systemd-resolved at every boot, so without it nothing resolves.
	# scx_loader only waits for scxctl; it changes nothing by itself.
	systemctl enable scx_loader greetd NetworkManager systemd-resolved bluetooth power-profiles-daemon ananicy-cpp systemd-timesyncd fstrim.timer
	systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service
	systemctl set-default graphical.target
}

main() {
	((EUID == 0)) || die "Run this as root"
	if (($#)); then load_settings "$1"; fi
	local password root_password hash root_hash key env=()
	check_disk
	if [[ ${MODE:=} == resume ]]; then find_unfinished; fi
	check_settings
	if [[ -v PASSWORD_HASH ]]; then
		hash=$PASSWORD_HASH root_hash=${ROOT_PASSWORD_HASH:-$PASSWORD_HASH}
		[[ $hash == \$6\$* && $root_hash == \$6\$* ]] || die "PASSWORD_HASH must be what 'openssl passwd -6' prints"
	elif [[ -t 0 ]]; then
		echo "Choose the password for $USERNAME and root."
		hash=$(openssl passwd -6)
		root_hash=$hash
	else
		IFS= read -r password || true
		[[ -n $password ]] || die "The password is empty"
		IFS= read -r root_password || true
		hash=$(openssl passwd -6 -stdin <<<"$password")
		root_hash=$(openssl passwd -6 -stdin <<<"${root_password:-$password}")
	fi
	exec > >(tee -a "$log") 2>&1

	step "Checking downloads"
	overlays=$(mktemp -d)
	fetch_overlays "$overlays"
	darkshadow=$(mktemp -d)/darkshadowshell
	if [[ $DESKTOP != oxwm && $DESKTOP_SHELL == darkshadow ]]; then fetch_darkshadow "$darkshadow"; fi

	trap 'umount -R "$mnt" 2>/dev/null || true' EXIT
	if [[ $MODE != resume ]]; then
		step "Preparing the disk"
		partition
		format
	fi
	mount_target
	# installer.py offers to continue from here on.
	step "Installing the Gentoo base system"
	if [[ ! -v unpacked ]]; then unpack_base; fi
	copy_settings
	for key in "${settings[@]}"; do env+=("$key=${!key}"); done
	# The live system may set XDG_CONFIG_HOME, and apps would then not look in the new home folder.
	arch-chroot "$mnt" env -u XDG_CONFIG_HOME "${env[@]}" bash /var/db/repos/gentoo-auto-installer/install.sh --chroot
	# Set last and already hashed, so the password itself is never on disk or in a process list.
	printf '%s\n' "$USERNAME:$hash" "root:$root_hash" | arch-chroot "$mnt" chpasswd --encrypted
	rm -f "$mnt/etc/resolv.conf" # NetworkManager writes it, or systemd-resolved
	if [[ $INIT == systemd ]]; then ln -s ../run/systemd/resolve/stub-resolv.conf "$mnt/etc/resolv.conf"; fi
	# Kept for the next computer: a settings file without the passwords and the disk.
	printf '%s\n' "${env[@]}" >"$mnt$conf"
	cp "$log" "$mnt/var/log/"
	rm "$mnt/.unfinished"
	# Never deleted, and in the boot menu like the ones before updates.
	btrfs subvolume snapshot "$mnt" "$mnt/.snapshots/fresh-install"
	arch-chroot "$mnt" grub-mkconfig -o /boot/grub/grub.cfg
	sync
	step "Done"
}

# Sourcing the file only loads the functions, which is how ci/test.sh tests them.
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
	if [[ ${1:-} == --chroot ]]; then in_chroot; else main "$@"; fi
fi
