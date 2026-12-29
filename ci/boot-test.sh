#!/bin/bash
# boot-test.sh SHELL INIT: installs onto a virtual disk with install.sh, boots it in a VM and checks what comes up.
# Only the run with Noctalia installs the gaming apps, only the others give root its own password, and only Waybar's
# tests "Optimize my system". The three also start the installer in three different ways.
set -euo pipefail
cd "$(dirname "$0")/.."
img=/mnt/disk.img shell=$1 init=$2
if [[ $shell == noctalia ]]; then
	GAMING=yes passwords=ci-password root_password=ci-password screenshots=(hyprland hello fastfetch internet steam oxwm)
else
	GAMING=no passwords=$'ci-password\nci-root' root_password=ci-root screenshots=(hyprland hello fastfetch internet oxwm)
fi
if [[ $shell == waybar ]]; then screenshots=(hyprland hello fastfetch internet optimized oxwm); fi
truncate -s 60G "$img"
DISK=$(losetup --find --show --partscan "$img")
log=/var/log/gentoo-install.log
printf '%s\n' DISK="$DISK" MODE=erase INIT="$init" KERNEL=cachyos DESKTOP=both GAMING="$GAMING" DESKTOP_SHELL="$shell" USERNAME=tester \
	HOST=gentoo-test TIMEZONE=UTC LOCALE=en_US.UTF-8 XKB=us >/tmp/settings
case $shell in
	noctalia) ./install.sh /tmp/settings <<<"$passwords" ;;
	waybar) # nothing to type at all
		printf '%s=%s\n' PASSWORD_HASH "$(openssl passwd -6 ci-password)" ROOT_PASSWORD_HASH "$(openssl passwd -6 ci-root)" >>/tmp/settings
		./install.sh /tmp/settings </dev/null
		;;
	darkshadow) # killed while it installs packages, then continued with only the disk and the passwords
		setsid ./install.sh /tmp/settings <<<"$passwords" &
		until grep -qs '^==> Installing the desktop' "$log"; do kill -0 $! || exit 1; sleep 5; done
		sleep 90
		kill -KILL -- -$!
		wait $! || true
		echo "--- killed the installation"
		until umount -R /mnt/gentoo; do fuser -km /mnt/gentoo || true; sleep 2; done
		DISK=$DISK MODE=resume ./install.sh <<<"$passwords"
		;;
esac
if grep -qE 'ci-password|ci-root|[$]6[$]' "$log"; then echo "A password is in the log"; exit 1; fi

# Test-only changes: log to the first serial port, report on the second (a login prompt owns the first), log in with the password by itself and report.
root=$(lsblk -nrpo NAME,PARTLABEL "$DISK" | awk '$2 == "gentoo-root" {print $1}')
mkdir -p /mnt/test
mount -o subvol=@ "$root" /mnt/test
sed -i 's/ nowatchdog/ nowatchdog console=tty0 console=ttyS0/' /mnt/test/boot/grub/grub.cfg /mnt/test/etc/default/grub
sed -i 's|^command = .*|command = "/usr/local/bin/ci-login start-hyprland"|' /mnt/test/etc/greetd/config.toml
install -m755 ci/login.py /mnt/test/usr/local/bin/ci-login
install -m755 ci/vm-report.sh /mnt/test/usr/local/bin/ci-report
echo "$shell" >/mnt/test/etc/ci-shell
echo "$init" >/mnt/test/etc/ci-init
echo "$root_password" >/mnt/test/etc/ci-root-password
if [[ $init == openrc ]]; then
	printf '%s\n' '#!/bin/sh' 'setsid --fork /usr/local/bin/ci-report >/dev/ttyS1 2>&1 </dev/null' | install -m755 /dev/stdin /mnt/test/etc/local.d/ci-report.start
else
	cat >/mnt/test/etc/systemd/system/ci-report.service <<-EOF
		[Service]
		ExecStart=/usr/local/bin/ci-report
		StandardOutput=tty
		TTYPath=/dev/ttyS1
		[Install]
		WantedBy=multi-user.target
	EOF
	systemctl --root=/mnt/test enable ci-report
fi
umount /mnt/test
losetup -d "$DISK"

cp /usr/share/OVMF/OVMF_VARS_4M.fd /tmp/vars.fd
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 6G -vga none -device virtio-vga -display none \
	-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=/tmp/vars.fd \
	-drive file="$img",format=raw,if=virtio -nic user,model=virtio \
	-serial file:/tmp/console.log -serial file:/tmp/report.log -monitor unix:/tmp/monitor,server,nowait &
touch /tmp/report.log
wait_for() {
	for _ in {1..1440}; do
		if grep -qE "$1|CI-RESULT" /tmp/report.log; then return; fi
		sleep 5
	done
	echo "The VM never reached: $1"
}
for desktop in "${screenshots[@]}"; do
	wait_for "CI-SCREENSHOT-$desktop"
	echo "screendump /tmp/$desktop.ppm" | socat - unix-connect:/tmp/monitor >/dev/null
	# Close the shell's welcome screen, so the next pictures show the desktop.
	if [[ $desktop == hyprland ]]; then sleep 1; echo "sendkey esc" | socat - unix-connect:/tmp/monitor >/dev/null; fi
done
wait_for CI-RESULT
kill %1; wait || true
echo '--- console'; tr -d '\r' </tmp/console.log | tail -n 60
echo '--- report'; tr -d '\r' </tmp/report.log
grep -q 'CI-RESULT: pass' /tmp/report.log
