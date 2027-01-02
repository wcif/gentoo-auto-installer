
-------------------------------------------------------------------------------
-- Added by the installer
-------------------------------------------------------------------------------
oxwm.autostart("dunst")
oxwm.autostart("nm-applet")
oxwm.autostart("blueman-applet")
oxwm.autostart("xss-lock -- i3lock -c 1a1b26") -- lock before sleep
oxwm.autostart("/usr/libexec/polkit-gnome-authentication-agent-1")

oxwm.key.bind({ modkey, "Shift" }, "L", oxwm.spawn({ "i3lock", "-c", "1a1b26" }))
oxwm.key.bind({ modkey }, "E", oxwm.spawn({ "alacritty", "-e", "yazi" }))
oxwm.key.bind({}, "XF86AudioRaiseVolume", oxwm.spawn({ "wpctl", "set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", "5%+" }))
oxwm.key.bind({}, "XF86AudioLowerVolume", oxwm.spawn({ "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%-" }))
oxwm.key.bind({}, "XF86AudioMute", oxwm.spawn({ "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" }))
oxwm.key.bind({}, "XF86MonBrightnessUp", oxwm.spawn({ "light", "-A", "5" }))
oxwm.key.bind({}, "XF86MonBrightnessDown", oxwm.spawn({ "light", "-U", "5" }))

-- The bar has no room for the Wi-Fi and Bluetooth icons until this is added.
oxwm.bar.set_blocks({ oxwm.bar.block.systray({}) })
