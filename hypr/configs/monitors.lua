-- Internal 14.5" 2880x1800 120Hz OLED at 1.5x scale (1920x1200 logical).
-- External displays use their preferred mode automatically. Control center
-- changes write ~/.config/neko/displays.lua, which neko.lua loads after this.

hl.monitor({ output = "eDP-1", mode = "2880x1800@120", position = "0x0", scale = 1.5 })
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
