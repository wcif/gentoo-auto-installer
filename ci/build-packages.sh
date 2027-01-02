#!/bin/bash
# Runs inside the gentoo/stage3:amd64-desktop-systemd container, and then once more inside the openrc one, where
# "openrc" as argument makes it use the recipes of the first run. Compiles what Gentoo does not prebuild,
# with the same settings the installer uses, into /var/cache/binpkgs.
set -euo pipefail
# Index whatever finished, so one failing package does not throw away hours of the others.
trap 'emaint --fix binhost' EXIT

cp -r /repo/portage/. /etc/portage/
mkdir -p /var/db/repos/gentoo-auto-installer
cp -r /repo/{metadata,profiles,x11-wm} /var/db/repos/gentoo-auto-installer/
rm /etc/portage/binrepos.conf/hypr.conf # already unpacked into /var/cache/binpkgs
emaint --fix binhost # Portage only sees the packages from the last build once they are indexed
build() { emerge --quiet-build --buildpkg --jobs=2 --keep-going "$@"; }

getuto
emerge-webrsync --quiet
emerge --quiet-build --oneshot dev-vcs/git

# Codeberg has outages, so fall back to the copy saved by the last build. The installer always uses that copy.
sync_repo() { for _ in {1..10}; do if emaint sync --repo "$1"; then return; fi; sleep 30; done; return 1; }
saved=/var/cache/binpkgs/repos.tar.gz overlays=(hyproverlay CachyOS-kernels guru)
if [[ ${1:-} != openrc ]] && sync_repo hyproverlay && sync_repo CachyOS-kernels && sync_repo guru; then
	tar -czf "$saved" -C /var/db/repos "${overlays[@]}"
else
	echo "Using the recipes saved before"
	rm -rf /var/db/repos/{hyproverlay,CachyOS-kernels,guru}
	tar -xzf "$saved" -C /var/db/repos
fi

build --update --deep --newuse @world
desktop=(@desktop-base @file-manager @desktop-hyprland @desktop-oxwm @gaming @shell-{noctalia,darkshadow,waybar})
if [[ ${1:-} == openrc ]]; then desktop+=(@desktop-openrc); fi
build "${desktop[@]}" || {
	# List every missing setting at once instead of one per run.
	emerge --pretend --quiet --autounmask=y --autounmask-backtrack=y --backtrack=100 "${desktop[@]}" || true
	exit 1
}
# The newest kernel, and the long-term one for NVIDIA. Only packed, since a container cannot install a kernel.
for kernel in sys-kernel/cachyos-kernel-bin '<sys-kernel/cachyos-kernel-bin-6.19'; do
	version=$(portageq best_visible / ebuild "$kernel")
	if compgen -G "/var/cache/binpkgs/sys-kernel/cachyos-kernel-bin/${version#*/}-*.gpkg.tar" >/dev/null; then continue; fi
	emerge --quiet-build --onlydeps --onlydeps-with-rdeps=n "$kernel"
	emerge --quiet-build --buildpkgonly --nodeps "$kernel"
done
eclean-pkg --unique-use
