#!/bin/bash
# Installs onto a virtual disk with install.sh, boots it in a VM and checks what comes up.
set -euo pipefail
cd "$(dirname "$0")/.."
img=/mnt/disk.img
truncate -s 60G "$img"
DISK=$(losetup --find --show --partscan "$img")
export DISK MODE=erase KERNEL=cachyos DESKTOP=both GAMING=yes USERNAME=tester HOST=gentoo-test TIMEZONE=UTC LOCALE=en_US.UTF-8 XKB=us
./install.sh <<<'ci-password'

# Test-only changes: log to the first serial port, report on the second (a login prompt owns the first), log in automatically and report.
root=$(lsblk -nrpo NAME,PARTLABEL "$DISK" | awk '$2 == "gentoo-root" {print $1}')
mkdir -p /mnt/test
mount -o subvol=@ "$root" /mnt/test
sed -i 's/ nowatchdog/ nowatchdog console=tty0 console=ttyS0/' /mnt/test/boot/grub/grub.cfg /mnt/test/etc/default/grub
printf '\n[initial_session]\ncommand = "start-hyprland"\nuser = "tester"\n' >>/mnt/test/etc/greetd/config.toml
install -m755 ci/vm-report.sh /mnt/test/usr/local/bin/ci-report
cat >/mnt/test/etc/systemd/system/ci-report.service <<-EOF
	[Service]
	ExecStart=/usr/local/bin/ci-report
	StandardOutput=tty
	TTYPath=/dev/ttyS1
	[Install]
	WantedBy=multi-user.target
EOF
systemctl --root=/mnt/test enable ci-report
umount /mnt/test
losetup -d "$DISK"

cp /usr/share/OVMF/OVMF_VARS_4M.fd /tmp/vars.fd
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 6G -vga none -device virtio-vga -display none \
	-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=/tmp/vars.fd \
	-drive file="$img",format=raw,if=virtio -nic user,model=virtio \
	-serial file:/tmp/console.log -serial file:/tmp/report.log -monitor unix:/tmp/monitor,server,nowait &
touch /tmp/report.log
wait_for() {
	for _ in {1..600}; do
		if grep -qE "$1|CI-RESULT" /tmp/report.log; then return; fi
		sleep 5
	done
	echo "The VM never reached: $1"
}
for desktop in hyprland fastfetch steam oxwm; do
	wait_for "CI-SCREENSHOT-$desktop"
	echo "screendump /tmp/$desktop.ppm" | socat - unix-connect:/tmp/monitor >/dev/null
done
wait_for CI-RESULT
kill %1; wait || true
echo '--- console'; tr -d '\r' </tmp/console.log | tail -n 60
echo '--- report'; tr -d '\r' </tmp/report.log
grep -q 'CI-RESULT: pass' /tmp/report.log
