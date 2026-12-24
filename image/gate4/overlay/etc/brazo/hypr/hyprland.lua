-- Brazo Native Gate 2 minimal Hyprland Lua configuration.
-- Effects are disabled for the baseline nested/SHM session.

local function brazo_display_scale()
    local scale = "1"
    local host_run = os.getenv("BRAZO_HOST_RUN")
    if host_run then
        local f = io.open(host_run .. "/display.conf", "r")
        if f then
            for line in f:lines() do
                local k, v = line:match("^([%w_]+)=(.*)$")
                if k == "SCALE" and v then
                    local n = tonumber(v)
                    if n and n >= 0.5 and n <= 3.0 then
                        scale = tostring(n)
                    end
                end
            end
            f:close()
        end
    end
    return scale
end

hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = brazo_display_scale(),
})

hl.config({
    general = {
        gaps_in = 2,
        gaps_out = 4,
        border_size = 1,
        resize_on_border = true,
        allow_tearing = false,
        layout = "dwindle",
    },
    decoration = {
        rounding = 0,
        active_opacity = 1.0,
        inactive_opacity = 1.0,
        shadow = { enabled = false },
        blur = { enabled = false },
    },
    animations = {
        enabled = false,
    },
    dwindle = {
        preserve_split = true,
    },
    cursor = {
        no_hardware_cursors = 1,
    },
    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo = true,
        disable_hyprland_guiutils_check = true,
    },
    input = {
        kb_layout = "us",
        kb_variant = "",
        kb_model = "",
        kb_options = "",
        kb_rules = "",
        follow_mouse = 1,
        sensitivity = 0,
        touchpad = {
            natural_scroll = false,
        },
    },
    xwayland = {
        enabled = true,
        force_zero_scaling = true,
        use_nearest_neighbor = true,
    },
})

hl.bind("SUPER + Return", hl.dsp.exec_cmd("kitty"))
hl.bind("SUPER + R", hl.dsp.exec_cmd("fuzzel"))
hl.bind("SUPER + B", hl.dsp.exec_cmd("firefox"))
hl.bind("SUPER + E", hl.dsp.exec_cmd("luciole"))
hl.bind("SUPER + Z", hl.dsp.exec_cmd("zed"))
hl.bind("SUPER + Q", hl.dsp.window.close())
hl.bind("SUPER + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind("SUPER + SHIFT + M", hl.dsp.exit())

hl.bind("SUPER + left", hl.dsp.focus({ direction = "left" }))
hl.bind("SUPER + right", hl.dsp.focus({ direction = "right" }))
hl.bind("SUPER + up", hl.dsp.focus({ direction = "up" }))
hl.bind("SUPER + down", hl.dsp.focus({ direction = "down" }))

for i = 1, 10 do
    local key = i % 10
    hl.bind("SUPER + " .. key, hl.dsp.focus({ workspace = i }))
    hl.bind("SUPER + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end

hl.bind("SUPER + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind("SUPER + mouse_up", hl.dsp.focus({ workspace = "e-1" }))

-- Window drag/resize require Super+Shift so a sticky Super modifier alone
-- never swallows taps on floating keyboard keys or app surfaces.
hl.bind("SUPER + SHIFT + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("SUPER + SHIFT + mouse:273", hl.dsp.window.resize(), { mouse = true })

hl.on("hyprland.start", function()
    hl.exec_cmd("/usr/local/bin/brazo-session-sync-env")
    hl.exec_cmd("kitty")
    hl.exec_cmd("/usr/local/bin/brazo-clipboard-bridge")
    hl.exec_cmd("sh -c 'if [ -n \"$BRAZO_AUTOSTART\" ]; then eval \"$BRAZO_AUTOSTART\"; fi'")
    -- Readiness marker for startup measurement: Kitty mapped. Do not depend on
    -- the shell window title, because zsh/dotfiles may retitle it.
    hl.exec_cmd("sh -c 'for i in $(seq 1 400); do sig=$(ls -t \"$XDG_RUNTIME_DIR/hypr\" 2>/dev/null | head -1); if [ -n \"$sig\" ]; then out=$(HYPRLAND_INSTANCE_SIGNATURE=$sig hyprctl clients 2>/dev/null); if echo \"$out\" | grep -q \"class: kitty\" && echo \"$out\" | grep -q \"mapped: 1\"; then date +%s%3N > \"${BRAZO_HOST_RUN:-$XDG_RUNTIME_DIR}/session-ready\"; break; fi; fi; sleep 0.05; done'")
end)
