#!/bin/bash
# Runs at every boot of the test VM and prints to the second serial port. First boot: check the desktop, take a
# snapshot, change the system and boot the snapshot. Second: roll back. Third: check that the change is gone,
# run a real update and switch the automatic login to OXWM. Fourth: check OXWM, on the updated system.
# State lives in /home because that is not part of snapshots.
check() {
	if "${@:2}" >/home/ci-check.log 2>&1; then echo "ok: $1"; return; fi
	echo "FAIL: $1"; touch /home/ci-failed
	tail -n 40 /home/ci-check.log | cut -c1-300
}
end() { if [[ -e /home/ci-failed ]]; then echo "CI-RESULT: fail"; else echo "CI-RESULT: pass"; fi; exit; }
# Leaves boot-test.sh, which looks every five seconds, time to take the picture.
screenshot() { echo "CI-SCREENSHOT-$1"; sleep 10; }
# Runs something inside tester's open Hyprland session.
as_tester() {
	runuser -u tester -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
		DISPLAY=:0 WAYLAND_DISPLAY=wayland-1 HOME=/home/tester PATH="/home/tester/.local/bin:$PATH" \
		HYPRLAND_INSTANCE_SIGNATURE="$(basename /run/user/1000/hypr/*)" "$@"
}
shell=$(cat /etc/ci-shell) init=$(cat /etc/ci-init)
if [[ $init == openrc ]]; then
	logs() { tail -n "$1" /var/log/auth.log; grep -v ' kernel: ' /var/log/syslog | tail -n "$1"; }
	failed_services() { rc-status --crashed; }
	service() { rc-service "$@"; }
	optimize=(gentoo-update optimize) login=display-manager
else
	logs() { journalctl -b --no-pager | tail -n "$1"; }
	failed_services() { systemctl --failed --no-legend; }
	service() { systemctl "$2" "$1"; }
	optimize=(systemctl start gentoo-optimize) login=greetd
fi
root=$(findmnt -no FSROOT /)
boot=$(($(cat /home/ci-boot 2>/dev/null || echo 0) + 1))
echo "$boot" >/home/ci-boot
sync
echo "--- boot $boot, running from $root, kernel $(uname -r)"

case $boot in
1)
	sleep 45
	check "installation was finished and its settings kept" bash -c 'grep -x USERNAME=tester /etc/gentoo-auto-installer.conf && [[ ! -e /.unfinished ]]'
	check "CachyOS kernel is running" grep cachyos /proc/version
	check "$init runs the computer" grep -xE "$([[ $init == openrc ]] && echo init || echo systemd)" /proc/1/comm
	for program in greetd NetworkManager ananicy-cpp scx_loader; do check "$program is running" pgrep -x "$program"; done
	check "network works" curl -fsS https://distfiles.gentoo.org
	[[ ! -e /home/ci-failed ]] || { ls -l /etc/resolv.conf; ip -brief addr; cat /etc/resolv.conf; logs 60; }
	check "Hyprland accepts its config" runuser -u tester -- env XDG_RUNTIME_DIR=/tmp Hyprland --verify-config -c /home/tester/.config/hypr/hyprland.lua
	check "Hyprland is running" pgrep -x Hyprland
	case $shell in
	noctalia)
		bar=noctalia
		check "Noctalia accepts its config" as_tester noctalia config validate
		check "password windows work" bash -c '! grep -i "polkit.*\(fail\|error\)" /home/tester/.cache/noctalia/noctalia.log'
		internet_menu=(noctalia msg panel-toggle control-center network)
		;;
	darkshadow)
		bar=qs
		sleep 60 # its welcome film
		internet_menu=(rice-cc)
		;;
	waybar)
		bar=waybar
		check "status bar has the Wi-Fi menu" bash -c 'runuser -u tester -- gdbus call --address unix:path=/run/user/1000/bus --dest org.kde.StatusNotifierWatcher \
			--object-path /StatusNotifierWatcher --method org.freedesktop.DBus.Properties.Get org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems | grep nm'
		internet_menu=(foot nmtui)
		;;
	esac
	check "$shell is running" pgrep -u tester -x "$bar"
	config_errors() { as_tester hyprctl configerrors | tee /dev/stderr | grep -qi error; }
	if config_errors 2>/tmp/config-errors; then cat /tmp/config-errors; touch /home/ci-failed; echo "FAIL: Hyprland config errors"; fi
	check "each arrow key moves the window once" test "$(as_tester hyprctl binds | grep -A2 'modmask: 65$' | grep -ciE 'key: (left|right|up|down)$')" = 4
	check "Super + Enter and Super + Q are set once each" test "$(as_tester hyprctl binds | grep -A2 'modmask: 64$' | grep -ciE 'key: (return|q)$')" = 2
	check "root has the right password" bash -c 'runuser -u tester -- su -c true < /etc/ci-root-password'
	check "Wi-Fi can be set up without a password" pkcheck --process "$(pgrep -u tester -ox "$bar")" --action-id org.freedesktop.NetworkManager.settings.modify.system
	check "password windows ask for the user's own password" bash -c 'runuser -u tester -- script -qec "timeout 5 pkexec true" /dev/null </dev/null | grep -i "authenticating as: tester"'
	check "apps can save passwords" as_tester timeout 30 bash -c 'echo -n secret | secret-tool store --label=ci ci test && secret-tool lookup ci test | grep -x secret'
	check "nothing asks for a keyring password" test -z "$(pgrep -f 'gcr.*prompter')"
	check "sound works" as_tester timeout 10 wpctl status
	check "the clock is set from the internet" pgrep -x "chronyd|systemd-timesyn"
	check "memory compression is on" bash -c 'sysctl -n vm.swappiness | grep -x 150 && swapon --show | grep zram'
	check "the CachyOS kernel schedules by itself until asked" grep disabled /sys/kernel/sched_ext/state
	# While ananicy-cpp runs too, because both influence which program gets the processor.
	check "the scheduler can be swapped" bash -c 'scxctl start --sched bpfland && sleep 20 && grep enabled /sys/kernel/sched_ext/state'
	check "the scheduler can be swapped back" bash -c 'scxctl stop && sleep 2 && grep disabled /sys/kernel/sched_ext/state'
	scxctl get
	logs 2000 | grep -E 'scx_loader|ananicy' | tail -n 15
	screenshot hyprland
	check "fastfetch works" fastfetch
	as_tester timeout 10 foot &
	sleep 6
	check "the terminal opens fish" pgrep -u tester -x fish
	wait
	as_tester timeout 10 foot yazi &
	sleep 6
	check "the file manager opens" pgrep -u tester -x yazi
	wait
	check "Neovim starts with Tony's settings and no errors" test "$(as_tester timeout 30 nvim --headless \
		'+lua io.stdout:write(vim.g.colors_name, vim.fn.maparg(" ff", "n") ~= "" and " ok" or "", vim.fn.execute("messages"))' +qa 2>&1)" = "tokyonight-moon ok"
	check "nothing from Xfce is installed" bash -c '! compgen -G "/var/db/pkg/xfce-*/*"'
	check "a scheduler can be chosen for every start" bash -c 'gentoo-setup scheduler bpfland && sleep 20 && grep enabled /sys/kernel/sched_ext/state'
	as_tester timeout 25 gentoo-hello &
	sleep 12
	check "Gentoo Hello is running" pgrep -u tester -f bin/gentoo-hello
	screenshot hello
	wait
	check "the kernel's own scheduler can be chosen again" bash -c 'gentoo-setup scheduler default && sleep 5 && grep disabled /sys/kernel/sched_ext/state'
	check "Flathub is set up" bash -c 'flatpak remotes | grep flathub'
	check "the fresh install is in the boot menu" grep 'right after installing' /boot/grub/grub.cfg
	as_tester timeout 25 foot sh -c 'fastfetch; sleep 25' &
	sleep 10
	screenshot fastfetch
	wait
	as_tester timeout 25 "${internet_menu[@]}" &
	sleep 10
	screenshot internet
	wait
	echo "--- failed services"; failed_services
	echo "--- packages compiled during the install"
	grep -oP '(?<=Compiling/Merging \()[^)]+' /var/log/emerge.log | sort -u
	if [[ -e /home/ci-failed || $shell == darkshadow ]]; then
		logs 150
		tail -n 40 /home/tester/.cache/noctalia/noctalia.log /home/tester/.cache/rice/*.log
	fi

	btrfs subvolume snapshot / /.snapshots/ci
	touch /etc/bad-update
	grub-mkconfig -o /boot/grub/grub.cfg
	grep -A7 '^submenu .Undo an update' /boot/grub/grub.cfg
	grub-reboot 'Undo an update>0'
	grub-editenv list
	reboot
	;;
2)
	check "boot menu started the snapshot" test "$root" = /@snapshots/ci
	check "snapshot is from before the change" test ! -e /etc/bad-update
	gentoo-update rollback || touch /home/ci-failed
	reboot
	;;
3)
	check "back on the normal system" test "$root" = /@
	check "rollback removed the change" test ! -e /etc/bad-update
	# The real script without its yes/no questions.
	sed 's/ --ask / /' /usr/local/bin/gentoo-update >/home/ci-update; chmod +x /home/ci-update
	touch /boot/{kernel-1.0-cachyos,vmlinuz-1.0-cachyos.old,initramfs-1.0-cachyos.img} # as an update leaves them behind
	date
	timeout 2400 /home/ci-update </dev/null >/home/ci-update.log 2>&1 || { touch /home/ci-failed; echo "FAIL: gentoo-update"; }
	date
	grep -vE '^>>> (Jobs|Installing|Completed)|^$' /home/ci-update.log | cut -c1-200 | tail -n 100
	check "gentoo-update got the package list" grep "sync for repo: gentoo, returned code = 0" /home/ci-update.log
	check "gentoo-update took a snapshot" compgen -G "/.snapshots/20*"
	check "gentoo-update removed only the old kernel" bash -c "! ls /boot/*-1.0-cachyos* && ls /boot/*-$(uname -r)"
	check "gentoo-update updated the Flatpak apps" bash -c '! grep "Flatpak apps could not be updated" /home/ci-update.log'
	if [[ -x /usr/local/bin/gaming-setup ]]; then
		for app in com.valvesoftware.Steam net.lutris.Lutris com.heroicgameslauncher.hgl com.discordapp.Discord; do
			check "$app is installed" flatpak info "$app"
		done
		check "MangoHud is installed" bash -c 'flatpak list --runtime | grep -i mangohud'
		proton=/home/tester/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d/Proton-CachyOS
		check "CachyOS Proton is installed" test -x $proton/proton
		check "CachyOS Proton has its fixed name" grep '"Proton-CachyOS"' $proton/compatibilitytool.vdf
		check "gaming setup finished" test -e /var/lib/gaming-setup-done
		check "GameMode works" as_tester gamemoded --status
		cat $proton/compatibilitytool.vdf; df -h / | tail -n1
		# Steam needs a real graphics card and a login, so only look whether it opens.
		as_tester flatpak run com.valvesoftware.Steam >/home/ci-steam.log 2>&1 &
		sleep 150
		tail -n 15 /home/ci-steam.log
		screenshot steam
	fi
	if [[ $shell == waybar ]]; then
		date
		check "Optimize my system finished" "${optimize[@]}"
		date
		cut -c1-200 /var/log/gentoo-optimize.log | tail -n 80
		cat /etc/portage/package.env/optimize
		for package in dev-lang/python app-arch/zstd app-arch/xz-utils media-libs/mesa media-video/ffmpeg gui-wm/hyprland; do
			check "$package is made for this processor" bash -c "grep -e -march=native /var/db/pkg/$package-[0-9]*/CFLAGS"
		done
		service "$login" restart
		sleep 30
		check "Hyprland runs after optimizing" pgrep -x Hyprland
		screenshot optimized
		check "the gaming apps can be added later" gentoo-setup gaming
		check "the gaming apps download" pgrep -f /usr/local/bin/gaming-setup
		check "tester may use GameMode" bash -c 'id -nG tester | grep -w gamemode'
		service gaming-setup stop; pkill -f /usr/local/bin/gaming-setup
		touch /var/lib/gaming-setup-done
		if ! gentoo-setup kernel gentoo >/home/ci-kernel.log 2>&1; then echo "FAIL: gentoo-setup kernel"; touch /home/ci-failed; tail -n 40 /home/ci-kernel.log; fi
	fi
	sed -i 's|start-hyprland|startx /usr/bin/oxwm|' /etc/greetd/config.toml
	reboot
	;;
4)
	sleep 30
	[[ $shell != waybar ]] || check "the Gentoo kernel starts after choosing it" grep gentoo /proc/sys/kernel/osrelease
	check "OXWM accepts its config" runuser -u tester -- oxwm --validate /home/tester/.config/oxwm/config.lua
	check "OXWM is running" pgrep -x oxwm
	check "OXWM started its helper apps" pgrep -x dunst
	[[ ! -e /home/ci-failed ]] || logs 60
	screenshot oxwm
	end
	;;
*) end ;;
esac
