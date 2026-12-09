-- Check the Arc Raiders rules registered by the real personal configuration.
local root = os.getenv("HOME") .. "/.config/hypr/"
local rules = {}
local function operation(name)
    return function(arg) return { name = name, arg = arg } end
end

-- The session modules need a live Hyprland; rules are what this test checks.
package.preload["sherlock_session"] = function()
    return { setup = function() return { toggle = function() end } end }
end
package.preload["rofi_session"] = function()
    return { setup = function() return {} end }
end

hl = {
    animation = function() end,
    bind = function() end,
    unbind = function() end,
    on = function() end,
    env = function() end,
    exec_cmd = operation("exec"),
    workspace_rule = function() end,
    window_rule = function(rule) rules[rule.name] = rule end,
    layer_rule = function(...) end,
    config = function(...) end,
    dsp = {
        exec_cmd = operation("exec"),
        focus = operation("focus"),
        window = {
            move = operation("move"),
            float = operation("float"),
            fullscreen = operation("fullscreen"),
            resize = operation("resize"),
        },
        workspace = { toggle_special = operation("toggle_special") },
    },
}
dofile(root .. "custom.lua")

local route = assert(rules["gaming-arc-raiders"],
    "Arc Raiders needs the gaming workspace rule")
assert(route.workspace == "9",
    "the route must target the numeric gaming workspace (9)")
assert(route.float == true,
    "Arc Raiders must stay floating so windowed mode is never force-tiled")

local full = assert(rules["gaming-arc-fullscreen"],
    "Arc Raiders needs a fullscreen-at-open rule for the dock's reserved strip")
assert(full.fullscreen == true,
    "the rule must use the boolean fullscreen effect (internal mode 2)")
assert(full.match.class == "^(steam_app_1808500|PioneerGame\\.exe)$",
    "the rule must match both the Steam and Proton window classes")
assert(full.workspace == nil,
    "the fullscreen rule must not duplicate or override workspace routing")
print("PASS: Arc Raiders opens fullscreen on the gaming workspace")
