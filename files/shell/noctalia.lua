-- Noctalia: bar, launcher, notifications, lock screen, wallpaper and Wi-Fi in one. Loaded by hyprland.lua.
-- From https://docs.noctalia.dev, Compositor settings, Hyprland.
hl.on("hyprland.start", function ()
    hl.exec_cmd("noctalia")
end)

local ipc = "noctalia msg "
hl.bind("SUPER + R",     hl.dsp.exec_cmd(ipc .. "panel-toggle launcher"))
hl.bind("SUPER + A",     hl.dsp.exec_cmd(ipc .. "panel-toggle control-center"))
hl.bind("SUPER + comma", hl.dsp.exec_cmd(ipc .. "settings-toggle"))
hl.bind("SUPER + L",     hl.dsp.exec_cmd(ipc .. "session lock"))
hl.bind("Print",         hl.dsp.exec_cmd(ipc .. "screenshot-region"))
hl.bind("ALT + Tab",         hl.dsp.exec_cmd(ipc .. "window-switcher hold"))
hl.bind("ALT + SHIFT + Tab", hl.dsp.exec_cmd(ipc .. "window-switcher hold reverse"))

hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd(ipc .. "volume-up"),       { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd(ipc .. "volume-down"),     { locked = true, repeating = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd(ipc .. "volume-mute"),     { locked = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd(ipc .. "mic-mute"),        { locked = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(ipc .. "brightness-up"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(ipc .. "brightness-down"), { locked = true, repeating = true })

hl.window_rule({
    match = { class = "dev.noctalia.Noctalia" },
    float = true,
    size  = "monitor_w*0.5625 monitor_h*0.85",
})

-- Noctalia animates its own panels, and Hyprland's animations on top of them flicker.
local surfaces = "^noctalia-(bar-.+|notification|dock|panel|attached-panel|osd|window-switcher)$"
hl.layer_rule({ name = "noctalia-no-anim", match = { namespace = surfaces }, no_anim = true })
hl.layer_rule({ name = "noctalia-blur", match = { namespace = surfaces }, ignore_alpha = 0.5, blur = true, blur_popups = true })
