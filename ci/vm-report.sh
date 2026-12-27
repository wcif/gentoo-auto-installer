#!/bin/bash
# Runs at every boot of the test VM and prints to the second serial port. First boot: check the desktop, take a
# snapshot, change the system and boot the snapshot. Second: roll back. Third: check that the change is gone,
# run a real update and switch the automatic login to OXWM. Fourth: check OXWM, on the updated system.
# State lives in /home because that is not part of snapshots.
check() { if "${@:2}" >/dev/null 2>&1; then echo "ok: $1"; else echo "FAIL: $1"; touch /home/ci-failed; fi; }
end() { if [[ -e /home/ci-failed ]]; then echo "CI-RESULT: fail"; else echo "CI-RESULT: pass"; fi; exit; }
root=$(findmnt -no FSROOT /)
boot=$(($(cat /home/ci-boot 2>/dev/null || echo 0) + 1))
echo "$boot" >/home/ci-boot
sync
echo "--- boot $boot, running from $root, kernel $(uname -r)"

case $boot in
1)
	sleep 45
	check "CachyOS kernel is running" grep cachyos /proc/version
	for unit in greetd NetworkManager ananicy-cpp; do check "$unit is running" systemctl is-active "$unit"; done
	check "network works" curl -fsS https://distfiles.gentoo.org
	[[ ! -e /home/ci-failed ]] || { ls -l /etc/resolv.conf; ip -brief addr; resolvectl status; }
	check "Hyprland accepts its config" runuser -u tester -- env XDG_RUNTIME_DIR=/tmp Hyprland --verify-config -c /home/tester/.config/hypr/hyprland.lua
	check "Hyprland is running" pgrep -x Hyprland
	check "status bar is running" pgrep -x waybar
	echo "CI-SCREENSHOT-hyprland"
	sleep 5
	echo "--- failed services"; systemctl --failed --no-legend
	echo "--- packages compiled during the install"
	grep -oP '(?<=Compiling/Merging \()[^)]+' /var/log/emerge.log | sort -u
	[[ ! -e /home/ci-failed ]] || journalctl -b --no-pager -u greetd -t start-hyprland | tail -n 40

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
	yes | script -qec gentoo-update /dev/null >/home/ci-update.log 2>&1 || { touch /home/ci-failed; echo "FAIL: gentoo-update"; }
	tr -d '\r' </home/ci-update.log | grep -v '^>>> Jobs' | tail -n 60
	check "gentoo-update took a snapshot" compgen -G "/.snapshots/20*"
	sed -i 's|^command = "start-hyprland"|command = "startx /usr/bin/oxwm"|' /etc/greetd/config.toml
	reboot
	;;
4)
	sleep 30
	check "OXWM accepts its config" runuser -u tester -- oxwm --validate /home/tester/.config/oxwm/config.lua
	check "OXWM is running" pgrep -x oxwm
	check "OXWM started its helper apps" pgrep -x dunst
	[[ ! -e /home/ci-failed ]] || journalctl -b --no-pager -u greetd | tail -n 40
	echo "CI-SCREENSHOT-oxwm"
	sleep 5
	end
	;;
*) end ;;
esac
