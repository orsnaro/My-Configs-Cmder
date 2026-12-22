-- Personal GlazeWM-style additions. Loaded after ML4W's own bindings.
-- Workspace layout (numeric IDs: this fork's Lua dispatcher only takes numbers).
-- Display names live in quickshell StatusbarApp/WorkspacesModule.qml; the
-- gaming workspace also gets a real Hyprland default_name so hyprctl/other
-- bars report "gaming" instead of "9". The numeric ID stays 9, which keeps
-- window rules and keybinds stable.
-- Center (DP-2): 1 main + 9 gaming. Left Samsung (HDMI-A-2): 2-6 work, 8 others.
-- Right (DP-1): 7 terminals. Nothing is routed to 1:main by default.
local workspaces = {
    { id = 1, monitor = "DP-2",     key = "grave" }, -- grave is just the back-tick '`'
    { id = 2, monitor = "HDMI-A-2", key = "1" },
    { id = 3, monitor = "HDMI-A-2", key = "2" },
    { id = 4, monitor = "HDMI-A-2", key = "3" },
    { id = 5, monitor = "HDMI-A-2", key = "4" },
    { id = 6, monitor = "HDMI-A-2", key = "5" },
    { id = 7, monitor = "DP-1",     key = "F2" },
    { id = 8, monitor = "HDMI-A-2", key = "F1" },
    { id = 9, monitor = "DP-2",     key = "F3", name = "gaming" },
}

for _, ws in ipairs(workspaces) do
    hl.workspace_rule({
        workspace = tostring(ws.id),
        monitor = ws.monitor,
        default_name = ws.name,
    })
    hl.bind("ALT + " .. ws.key, hl.dsp.focus({ workspace = ws.id }),
        { description = "Focus workspace " .. ws.id })
    hl.bind("ALT + SHIFT + " .. ws.key,
        hl.dsp.window.move({ workspace = ws.id, follow = true }),
        { description = "Move window and follow to workspace " .. ws.id })
end
hl.bind("ALT + D", hl.dsp.focus({ workspace = "previous" }),
    { description = "Focus previous workspace" })

hl.unbind("SUPER + Q")
hl.bind("CTRL + SHIFT + W", hl.dsp.exec_cmd("~/.config/hypr/scripts/killactive.sh"),
    { description = "Close focused window" })
hl.bind("CTRL + SPACE", hl.dsp.global("anomaly.hex:dictation"),
    { description = "Hex dictation" })
hl.bind("F9", hl.dsp.global("anomaly.hex:capture"),
    { description = "Hex Annotate" })
hl.unbind("SUPER + F")
hl.bind("ALT + F", hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }),
    { description = "Toggle fullscreen" })
hl.bind("ALT + SHIFT + SPACE", hl.dsp.window.float({ action = "toggle" }),
    { description = "Toggle tiled/floating window" })
hl.bind("ALT + M", hl.dsp.exec_cmd("~/.local/bin/glaze-minimize hide"),
    { description = "Hide active window" })
hl.bind("ALT + SHIFT + M", hl.dsp.exec_cmd("~/.local/bin/glaze-minimize restore-all"),
    { description = "Restore all minimized windows to their original workspaces" })

-- Alt+J/K/L/I everywhere: Kitty panes own these keys when a Kitty
-- window is focused (original event passes through, no reinjection); otherwise they focus
-- Hyprland windows first, then adjacent monitors (including empty desktops).
-- Stop at the outer monitor edge instead of cycling.
local function visible_workspaces()
    local mons = hl.get_monitors()
    if mons == nil then return nil end
    local vis = {}
    for _, m in ipairs(mons) do
        local ok, ws = pcall(function() return m.active_workspace end)
        if ok and ws ~= nil then
            local ok2, id = pcall(function() return ws.id end)
            if ok2 and id ~= nil then vis[id] = true end
        end
    end
    return vis
end
local function window_in_direction(from, letter)
    local fx = from.at.x + from.size.x / 2
    local fy = from.at.y + from.size.y / 2
    local vis = visible_workspaces()
    if vis == nil then return true end
    local windows = hl.get_windows()
    if windows == nil then return true end
    for _, c in ipairs(windows) do
        local ok, found = pcall(function()
            if vis[c.workspace.id] ~= true then return false end
            local cx = c.at.x + c.size.x / 2
            local cy = c.at.y + c.size.y / 2
            local x_overlap = c.at.x < from.at.x + from.size.x
                and c.at.x + c.size.x > from.at.x
            local y_overlap = c.at.y < from.at.y + from.size.y
                and c.at.y + c.size.y > from.at.y
            if letter == "J" then
                return cx < fx and y_overlap
            elseif letter == "L" then
                return cx > fx and y_overlap
            elseif letter == "I" then
                return cy < fy and x_overlap
            else
                return cy > fy and x_overlap
            end
        end)
        if ok and found then return true end
    end
    return false
end
-- Single gate for outward moves (Hyprland binds and kitty's edge
-- fallthrough alike): windows first, adjacent monitors second, never cycle.
function checked_focus(direction, expected_pid, expected_address)
    local letters = { left = "J", right = "L", up = "I", down = "K" }
    local monitor_directions = { left = "l", right = "r", up = "u", down = "d" }
    local letter = letters[direction]
    if letter == nil then return end
    local w = hl.get_active_window()
    if expected_pid ~= nil then
        if w == nil or w.pid ~= expected_pid then return end
        if w.class ~= "kitty" and w.class ~= "quake-kitty" then return end
    end
    if expected_address ~= nil and (w == nil or w.address ~= expected_address) then return end
    if w ~= nil and window_in_direction(w, letter) then
        hl.dispatch(hl.dsp.focus({ direction = direction }))
        return
    end
    -- Native directional lookup returns nil at the edge; it never wraps.
    local monitor = hl.get_monitor(monitor_directions[direction])
    if monitor ~= nil then
        hl.dispatch(hl.dsp.focus({ monitor = monitor.id }))
    end
end
for _, pair in ipairs({
    { "J", "left" }, { "L", "right" }, { "I", "up" }, { "K", "down" },
}) do
    local letter, direction = pair[1], pair[2]
    -- ALT+letters: Kitty panes own them while a Kitty window is focused
    -- (original event passes through, no reinjection, so pane move + edge fallthrough apply);
    -- anywhere else they focus Hyprland windows, stopping at the edge.
    local opts = { description = "Focus window " .. direction .. " (Kitty panes first)" }
    local function focus_or_passthrough()
        local w = hl.get_active_window()
        if w ~= nil and (w.class == "kitty" or w.class == "quake-kitty") then
            return { pass_event = true }
        end
        checked_focus(direction)
    end
    hl.bind("ALT + " .. letter, focus_or_passthrough, opts)
    -- Plain ALT+arrows stay free for application shortcuts.
    -- SHIFT+ALT letters move; SHIFT+ALT arrows still focus.
    hl.bind("ALT + SHIFT + " .. letter,
        hl.dsp.exec_cmd("~/.local/bin/glaze-move-window " .. direction),
        { description = "Move window " .. direction })
    hl.bind("ALT + SHIFT + " .. direction, hl.dsp.focus({ direction = direction }),
        { description = "Focus window " .. direction })
    -- CTRL+ALT+SHIFT (letters only): focus Hyprland windows.
    hl.bind("CTRL + ALT + SHIFT + " .. letter, hl.dsp.focus({ direction = direction }),
        { description = "Focus window " .. direction })
end
-- NOTE: ALT+J/K/L/I are bound above as focus-with-Kitty-passthrough
-- (not free); no CTRL+ALT+SHIFT+arrow binds (quad focus is letters-only
-- by request). CTRL+ALT+J/K/L/I (no SHIFT) stays free for in-terminal
-- pane resize.

for _, spec in ipairs({
    { "U", "width", -2 }, { "P", "width", 2 },
    { "O", "height", 2 }, { "H", "height", -2 },
}) do
    hl.bind("ALT + SHIFT + " .. spec[1],
        hl.dsp.exec_cmd("~/.local/bin/glaze-resize-window " .. spec[2] .. " " .. spec[3]),
        { description = "Resize window " .. spec[2] .. " by " .. spec[3] .. "%" })
end

hl.bind("ALT + SHIFT + R", hl.dsp.exec_cmd("~/.local/bin/glaze-reset"),
    { description = "Reload and return assigned apps to their workspaces" })
hl.bind("SUPER + grave", hl.dsp.exec_cmd("~/.local/bin/glaze-quake"),
    { description = "Toggle Quake terminal on pointer monitor" })
-- Window picker alias: SUPER+Tab stays in default.lua; ALT+Tab runs the same toggle.
hl.bind("ALT + Tab", hl.dsp.exec_cmd("~/.local/bin/qs-lazy-toggle ~/.local/share/quickshell-overview overview toggle"),
    { description = "Open Select Window Menu" })

-- Preserve ML4W's statusbar focus action under a new key.
hl.unbind("SUPER + SPACE")
hl.bind("SUPER + CTRL + SPACE", hl.dsp.exec_cmd("qs ipc call statusbar focus"),
    { description = "Focus the statusbar" })
hl.bind("SUPER + R", hl.dsp.exec_cmd("$HOME/.local/bin/rofi-trial run"),
    { description = "Run a command" })
local sherlock_session = require("sherlock_session").setup()
hl.bind("SUPER + SUPER_L", sherlock_session.toggle,
    { release = true, description = "Toggle app list with bare Super" })
hl.bind("SUPER + period", hl.dsp.exec_cmd("$HOME/.local/bin/sherlock-launch emoji"),
    { description = "Emoji picker (Win-style)" })
hl.unbind("SUPER + V")
hl.bind("SUPER + V", hl.dsp.exec_cmd("$HOME/.local/bin/sherlock-launch clipboard"),
    { description = "Clipboard history with image preview (Sherlock)" })

-- Rofi keeps its fade; approved shared layer fade-out is 150 ms (in unchanged).
require("rofi_session").setup()
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 1.5, bezier = "default" })
hl.layer_rule({ name = "rofi-fade", match = { namespace = "^rofi$" }, no_anim = false, animation = "fade" })
hl.layer_rule({ name = "rofi-dismiss-instant", match = { namespace = "^rofi-dismiss-guard$" }, no_anim = true })

-- Browser: default.lua binds SUPER+B to ml4w browser.sh (Firefox).
-- Browser binding: SUPER+B opens Firefox (default browser), same as ML4W's default.sh.
hl.unbind("SUPER + B")
hl.bind("SUPER + B", hl.dsp.exec_cmd("firefox"),
    { description = "Open Firefox (default browser)" })

-- Keyboard layout switch: SUPER+Space toggles us/ara (SHIFT+SPACE freed:
-- it fired while typing and is problematic).
-- Uses hyprctl switchxkblayout so ALT+SHIFT+keys (move/resize) keep working.
-- XKB group toggles would eat those combos or hijack Caps Lock, so input.lua leaves kb_options empty.
-- SUPER+RETURN restored to terminal (default); layout moved to SUPER+SPACE, run moved to SUPER+R (walker).
hl.unbind("SHIFT + SPACE") -- keep old layout switch freed
hl.unbind("SUPER + RETURN") -- clear default.lua duplicate, single terminal below
hl.bind("SUPER + SPACE", hl.dsp.exec_cmd("~/.local/bin/hypr-switch-xkblayout"),
    { description = "Switch keyboard layout us/ara (Super+Space)" })
hl.bind("SUPER + RETURN", hl.dsp.exec_cmd("~/.config/ml4w/settings/terminal.sh"),
    { description = "Open the terminal" })
hl.bind("ALT + RETURN", hl.dsp.exec_cmd("~/.config/ml4w/settings/terminal.sh"),
    { description = "Open the terminal" })

-- Quake escape is a fallback: later app rules choose the destination and
-- tiled/floating mode. Unassigned apps stay on the normal workspace below.
hl.window_rule({
    name = "quake-apps-to-normal-workspace",
    match = { workspace = "special:quake", class = "negative:^quake-kitty$" },
    workspace = "m+0 silent",
})

-- One destination map is shared with the manual reset. Exact class matching
-- deliberately excludes Quake, ML4W helper terminals and application dialogs.
local apps = assert(io.open(os.getenv("HOME") .. "/.config/hypr/glaze-apps.tsv", "r"))
for line in apps:lines() do
    local class, workspace = line:match("^([^#\t][^\t]*)\t([1-9])$")
    if class then
        -- IDs in this map use only letters, digits, dots and hyphens; in a
        -- regex hyphens outside brackets are already literal.
        local escaped = class:gsub("%.", "\\.")
        hl.window_rule({
            name = "glaze-app-" .. class,
            match = { class = "^" .. escaped .. "$", modal = false, float = false },
            workspace = workspace .. " silent",
        })
    end
end
apps:close()

-- Hide only these apps' client chrome; Hyprland keeps their normal tiled size.
for _, app in ipairs({
    { name = "jellyfin", class = "^brave-(kdcbgnonmmimiohkdebbbipakbegkkol|192\\.168\\.1\\.12__web_)-Default$" },
    { name = "casaos", class = "^brave-(cdbapkcndmkmbeiedikfcaeelndldoha|192\\.168\\.1\\.12__)-Default$" },
}) do
    hl.window_rule({
        name = "tiled-" .. app.name .. "-chromeless",
        match = { class = app.class, float = false, modal = false },
        fullscreen_state = "0 2",
        sync_fullscreen = false,
    })
end

hl.window_rule({
    name = "glaze-quake",
    match = { class = "^quake-kitty$" },
    workspace = "special:quake silent",
    float = true,
    size = { "monitor_w*0.8", "monitor_h*0.54" },
    move = { "monitor_w*0.1", "80" },
})

-- PrtSc screenshots (no modifier needed)
-- Disable slide/fade for slurp "selection" layer, else grim captures
-- the teardown animation as a translucent band (2/3 overlay on small areas).
hl.layer_rule({ name = "noanim-selection", match = { namespace = "^selection$" }, no_anim = true })
hl.bind("PRINT", hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot.sh --instant-area"),
    { description = "PrtSc: instant area screenshot" })
hl.bind("SHIFT + PRINT", hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot.sh --instant"),
    { description = "Shift+PrtSc: instant fullscreen screenshot" })
hl.bind("CTRL + PRINT", hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot.sh --instant-output"),
    { description = "Ctrl+PrtSc: instant focused-monitor screenshot" })

-- Float file managers and small utilities (Hyprland-only, survives ML4W updates)
hl.window_rule({ name = "float-dolphin", match = { class = "^(dolphin|org.kde.dolphin)$" }, float = true, center = true, size = "1100 700" })
hl.window_rule({ name = "float-nautilus", match = { class = "^(nautilus|org.gnome.Nautilus)$" }, float = true, center = true, size = "1100 700" })
hl.window_rule({ name = "float-ark", match = { class = "^(ark|org.kde.ark)$" }, float = true, center = true, size = "800 600" })
hl.window_rule({ name = "float-fileroller", match = { class = "^(file-roller|org.gnome.FileRoller)$" }, float = true, center = true, size = "800 600" })
-- Brave Task Manager reports no window class; match its title instead.
hl.window_rule({ name = "float-brave-task-manager", match = { title = "^Task Manager - Brave$" }, float = true, center = true })
-- Ordinary hyperlink windows also start as Untitled. Wait for the actual sign-in
-- title; static floating rules cannot respond to titles that arrive after open.
local handled_google_signin = {}
local function float_google_signin(w)
    if w == nil or not w.mapped or w.class ~= "brave-browser"
        or w.title ~= "Sign in - Google Accounts - Brave" then return end
    if handled_google_signin[w.address] then return end
    -- Mark before dispatch, and do not override later manual tiling or resizing.
    handled_google_signin[w.address] = true
    hl.dispatch(hl.dsp.window.float({ action = "on", window = w }))
    hl.dispatch(hl.dsp.window.resize({ x = 600, y = 700, window = w }))
    hl.dispatch(hl.dsp.window.center({ window = w }))
end
hl.on("window.open", float_google_signin)
hl.on("window.title", float_google_signin)
hl.on("window.close", function(w)
    if w ~= nil then handled_google_signin[w.address] = nil end
end)

-- Firefox HTML preview panel for aerc Mail: class firefox is shared with normal browsing,
-- so it cannot be routed with a static rule; handle it on open: direct it to mail ws
-- (with follow=false), swap it to the right side of aerc, and give focus back to aerc.
local handled_preview_windows = {}
local function find_mail_window()
    local windows = hl.get_windows()
    if windows == nil then return nil end
    for _, m in ipairs(windows) do
        local ok, mapped, class, address = pcall(function() return m.mapped, m.class, m.address end)
        if ok and mapped and class == "aerc-mail" and address ~= nil then return m end
    end
    return nil
end

local function window_x(window)
    if window == nil then return nil end
    local ok, x = pcall(function() return window.at.x end)
    if ok then return x end
    return nil
end

local function window_workspace(window)
    if window == nil then return nil end
    local ok, id = pcall(function() return window.workspace.id end)
    if ok then return id end
    return nil
end

-- Swap the preview into the right split slot once dwindle has assigned geometry.
-- Window objects carry at/size only after layout, so retry briefly (max 2s).
local function place_preview_right(address, attempt)
    attempt = attempt or 0
    local w = hl.get_window("address:" .. address)
    if w == nil then return end -- preview closed; nothing left to place
    local mail = find_mail_window()
    if mail == nil then return end
    local wws, mws = window_workspace(w), window_workspace(mail)
    if wws ~= nil and mws ~= nil and wws ~= mws then
        hl.dispatch(hl.dsp.window.move({ workspace = mws, follow = false, window = w }))
    end
    local wx, mx = window_x(w), window_x(mail)
    if wx == nil or mx == nil then
        if attempt < 20 then
            hl.timer(function() place_preview_right(address, attempt + 1) end, { timeout = 100, type = "oneshot" })
        end
        return
    end
    -- Only touch the layout while the preview still owns focus; if the user has moved
    -- on, leave the workspace alone.
    local active = hl.get_active_window()
    if active == nil or active.address ~= address then return end
    if wx < mx then
        hl.dispatch(hl.dsp.focus({ window = w }))
        hl.dispatch(hl.dsp.layout("swapsplit"))
    end
    hl.dispatch(hl.dsp.focus({ window = mail }))
end

local function move_mail_preview_to_mail(w)
    if w == nil or type(w.address) ~= "string" or handled_preview_windows[w.address] then return end
    if w.class ~= "firefox" then return end
    if type(w.title) ~= "string" or w.title:sub(1, #("aerc Mail preview")) ~= "aerc Mail preview" then return end
    handled_preview_windows[w.address] = true
    -- Placement is deferred: at title time the window has no tile geometry yet.
    hl.timer(function() place_preview_right(w.address) end, { timeout = 150, type = "oneshot" })
end
hl.on("window.open", move_mail_preview_to_mail)
hl.on("window.title", move_mail_preview_to_mail)
hl.on("window.close", function(w)
    if w ~= nil then handled_preview_windows[w.address] = nil end
end)
-- Steam Settings dialog shares the main client's "steam" class; match its title instead.
hl.window_rule({ name = "float-steam-settings", match = { class = "^steam$", title = "Settings$" }, float = true, center = true })
-- Obsidian Settings shares the main client's class; float it on the current
-- workspace/monitor instead of dragging it to workspace 4 with the main window.
hl.window_rule({ name = "float-obsidian-settings", match = { class = "^(obsidian|md.obsidian.Obsidian)$", title = "Settings" }, float = true, center = true, size = "1000 700" })
-- qBittorrent: main window and dialogs share the app_id
-- "org.qbittorrent.qBittorrent". The main title is "qBittorrent v<version>"
-- (optionally prefixed by [PAUSED] or [D: ...]); everything else in this
-- class is a subwindow. Dialogs opened from the GUI carry a parent and
-- Hyprland floats those on its own, but the add-torrent dialog for a magnet
-- link or .torrent launched from outside has no parent and is titled with the
-- torrent name, so it tiles unless this negative title match floats it.
-- (modal = true cannot be used: in Hyprland 0.56 modal is XWayland-only.)
hl.window_rule({ name = "qbit-main-tiled", match = { class = "^org\\.qbittorrent\\.qBittorrent$", title = ".*qBittorrent v[0-9]+(\\.[0-9]+)+.*" }, float = false })
hl.window_rule({ name = "float-qbit-dialogs", match = { class = "^org\\.qbittorrent\\.qBittorrent$", title = "negative:.*qBittorrent v[0-9]+(\\.[0-9]+)+.*" }, float = true, center = true })

-- polkit-gnome's prompt is a plain toplevel: Wayland has no keep-above hint,
-- so Hyprland must float, pin (topmost render pass, all workspaces) and hold
-- focus or it can open behind app windows, including the quake terminal on
-- special:quake. Only the Quickshell stack runs this agent; the Pleamar scene
-- dialog is an overlay.
hl.window_rule({
    name         = "polkit-auth-prompt",
    match        = { class = "^polkit-gnome-authentication-agent-1$" },
    float        = true,
    pin          = true,
    center       = true,
    stay_focused = true,
})

-- Hyprland-only boot apps (NOT ~/.config/autostart, so KDE is unaffected).
-- Obsidian launches here only, never from KDE/plasma autostart.
-- Workspace routing comes from glaze-apps.tsv silent rules.
hl.on("hyprland.start", function()
    hl.exec_cmd("kitty")
    hl.exec_cmd("~/.local/bin/glaze-obsidian-notes")
    -- Brave Discord autostart removed at user's explicit request (2026-11-12): Discord now launches as
    -- a Firefox Taskbar Tab via the line below. Brave is kept installed; restore by uncommenting.
    -- hl.exec_cmd("~/.local/bin/glaze-discord")
    -- Firefox Discord Taskbar Tab (parallel phase, Option B); replaces the Brave line at the Gate-5 cutover.
    hl.exec_cmd('firefox -taskbar-tab 53503413-c803-4462-b33c-df79e9e2e486 -new-window https://discord.com/channels/@me -profile /home/narol/.config/mozilla/firefox/9v2q7xek.app -container 0')
    hl.exec_cmd("~/.local/bin/glaze-mail")
    hl.exec_cmd("~/.local/bin/albion-data-watch")
    -- The tray indicator activates the daemon over D-Bus; no second startup needed.
    hl.exec_cmd("kdeconnect-indicator")
end)

-- Focus overrides: later rules win over the silent TSV ones above.
-- Code and Kate jump to work (2) + focus; everything else opens silently
-- except the retargeted browser/terminal/notes/Spotify overrides below.
hl.window_rule({ name = "focus-code", match = { class = "^(code|code-oss)$" }, workspace = "2" })
hl.window_rule({ name = "focus-kate", match = { class = "^(kate|org.kde.kate)$" }, workspace = "2" })
-- Exposed globally so the aerc preview launcher can suspend it while a preview maps:
-- Firefox preview windows carry no distinguishing class or initial title, so the only way
-- to keep them off the search workspace is to briefly disable this rule around launch.
glaze_focus_browser_rule = hl.window_rule({ name = "focus-browser", match = { class = "^(brave-browser|firefox|chromium)$", title = "negative:^aerc Mail preview" }, workspace = "3", float = false })
-- PiP exception, deliberately after focus-browser (later rules win): browser
-- Picture-in-Picture windows keep the floating pinned behaviour of
-- conf/ml4w.lua's Picture-in-Picture rule instead of being tiled by float=false.
hl.window_rule({ name = "browser-pip-float", match = { class = "^(brave-browser|firefox|chromium)$", title = [[^([Pp]icture[-\s]?[Ii]n[-\s]?[Pp]icture)(.*)$]] }, float = true, pin = true, focus_on_activate = false, no_initial_focus = true, suppress_event = "activate" })
hl.window_rule({ name = "focus-term", match = { class = "^(kitty|konsole|org.kde.konsole|Alacritty)$" }, workspace = "7" })
hl.window_rule({ name = "glaze-mail-tiled", match = { class = "^aerc-mail$" }, workspace = "6 silent", float = false })
hl.window_rule({ name = "focus-notes", match = { class = "^(obsidian|md.obsidian.Obsidian)$", modal = false, float = false }, workspace = "4" })
hl.window_rule({ name = "focus-spotify", match = { class = "^brave-open\\.spotify\\.com__-Default$" }, workspace = "8" })
-- Firefox Taskbar Tab Spotify: same focus behavior as the Brave web-app window (parallel phase).
hl.window_rule({ name = "focus-firefox-taskbar-spotify", match = { class = "^firefox\\.webapp-c2ce0393-a858-42a0-82f6-779b2ac8fd8f$" }, workspace = "8" })
-- Dedicated app profile taskbar apps (always chromeless there); same routing/focus intent
hl.window_rule({ name = "focus-firefox-app-spotify", match = { class = "^firefox\\.webapp-6b716290-f586-4d9c-a11c-0b76efd19f74$" }, workspace = "8" })
hl.window_rule({ name = "focus-vortex", match = { class = "^vortex\\.exe$"}, workspace = "9", float = true, size = "1600 900", center = true })

-- Lutris / Wine / Proton games (workspace 9 = gaming).
-- Every Windows exe reports its window class as "<name>.exe" (verified
-- with winecfg.exe), so one pattern covers all 40+ Wine Lutris titles
-- without listing each game. Steam game windows use class steam_app_<id>.
-- Games take focus (plain "9", not silent) and float so windowed games
-- are never force-tiled.
hl.window_rule({ name = "gaming-wine-exe", match = { class = "\\.exe$" }, workspace = "9", float = true })
hl.window_rule({ name = "gaming-steam-app", match = { class = "^steam_app_" }, workspace = "9", float = true })
hl.window_rule({ name = "gaming-cemu", match = { class = "^[Cc]emu$" }, workspace = "9", float = true })
-- ARC Raiders (Steam appid 1808500, exe PioneerGame.exe). The generic rules
-- above already match both classes, but pin them explicitly so a future
-- reordering or a Proton class quirk can't drop it off the gaming workspace.
-- Target the numeric ID 9 (the workspace whose default_name is "gaming"):
-- a "name:gaming" selector would create a separate workspace instead.
hl.window_rule({ name = "gaming-arc-raiders", match = { class = "^(steam_app_1808500|PioneerGame\\.exe)$" }, workspace = "9", float = true })

-- Proton maps the game window before it asks for fullscreen; until then the
-- dock's reserved strip stays visible. Open it internally fullscreen instead
-- (the same pattern Omarchy uses for ^steam_app_\d+$), which covers the
-- exclusive zone from the first frame. internal=2, client state is left to the
-- game; use fullscreen_state = "2" if a title misbehaves when told fullscreen.
hl.window_rule({ name = "gaming-arc-fullscreen", match = { class = "^(steam_app_1808500|PioneerGame\\.exe)$" }, fullscreen = true })

-- Focus follows mouse, mouse doesn't follow focus
hl.config({
    input = { special_fallthrough = true },
    binds = { hide_special_on_workspace_change = false },
    cursor = { no_warps = true, no_hardware_cursors = 1 },
    -- Global VRR fallback: fullscreen only. Per-monitor rules win over this
    -- (vitreus_monitors.lua sets DP-2 to vrr = 1, always on; HDMI-A-2 and DP-1
    -- are not VRR capable), so this only matters for unlisted outputs.
    misc = { vrr = 2 },
})

-- ARLO-plus status pill (Steam launch wrapper). Native Wayland toplevels are
-- not kept above fullscreen games by Qt's always-on-top hint; Hyprland's pin
-- does. Scope this to the pill only: the map-filters window stays a normal
-- window and must not be pinned over the game. Remove this block to uninstall.
hl.window_rule({
    name = "arlo-status-above",
    match = { title = "^ARLO Status$" },
    float = true,
    pin = true,
    monitor = "DP-2",
    move = "10 90",
})
-- Click-through overlays only: they capture no input, so keeping them above
-- the fullscreen game cannot steal clicks. The interactive "ARLO Map filters"
-- window is deliberately not listed and stays a normal window.
hl.window_rule({
    name = "arlo-tooltip-above",
    match = { title = "^ARLO$" },
    float = true,
    pin = true,
    no_blur = true,
    monitor = "DP-2",
    move = "200 130",
})
hl.window_rule({
    name = "arlo-map-pins-above",
    match = { title = "^ARLO Map Pins$" },
    float = true,
    pin = true,
    no_blur = true,
    monitor = "DP-2",
})

-- F8 replaces the evdev hotkey (it needs the input group, which this setup
-- does not add). arlo-ctl sends one line to the running overlay's socket.
hl.bind("F8", hl.dsp.exec_cmd("~/.local/share/arlo-plus/integration/arlo-ctl toggle-map"),
    { description = "Toggle ARLO map filters" })
-- Alt+X scans the hovered item while ARC Raiders is focused (MetaForge-style).
-- Outside the game arlo-alt-x keeps the previous Alt+X action (toggle maximize).
hl.bind("ALT + X", hl.dsp.exec_cmd("~/.local/share/arlo-plus/integration/arlo-alt-x"),
    { description = "Scan ARLO item under cursor" })
