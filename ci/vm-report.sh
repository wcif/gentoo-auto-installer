#!/bin/bash
# Runs inside the test VM and prints to the serial port.
sleep 45
result=pass
check() { if "${@:2}" >/dev/null 2>&1; then echo "ok: $1"; else echo "FAIL: $1"; result=fail; fi; }
uname -r
check "CachyOS kernel is running" bash -c 'uname -r | grep cachyos'
for unit in greetd NetworkManager ananicy-cpp; do check "$unit is running" systemctl is-active "$unit"; done
check "network works" curl -fsS https://distfiles.gentoo.org
check "Hyprland accepts its config" runuser -u tester -- env XDG_RUNTIME_DIR=/tmp Hyprland --verify-config -c /home/tester/.config/hypr/hyprland.lua
check "Hyprland is running" pgrep -x Hyprland
check "status bar is running" pgrep -x waybar
echo "--- failed services"; systemctl --failed --no-legend
echo "--- packages compiled during the install"; grep -c ' ::: completed emerge' /var/log/emerge.log; grep -oP '(?<=Merging \()[^)]+|(?<=Compiling/Merging \()[^)]+' /var/log/emerge.log | tail -n 5
[[ $result == pass ]] || journalctl -b --no-pager -u greetd | tail -n 40
echo "CI-RESULT: $result"
echo "CI-REPORT-END"
