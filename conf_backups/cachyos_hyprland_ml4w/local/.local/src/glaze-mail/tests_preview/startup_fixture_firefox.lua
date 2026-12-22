-- Exercise the Firefox runtime startup branch at the compositor API boundary.
local hooks, timers, commands, rules = {}, {}, {}, {}
local mail = { address = "0xaaa", class = "aerc-mail", workspace = { id = 6 }, floating = false }
local browser_rule = { enabled = true }
function browser_rule:set_enabled(value) self.enabled = value end
_G.glaze_focus_browser_rule = browser_rule
local options = {
    ["general.layout"] = "dwindle",
    ["dwindle.use_active_for_splits"] = true,
    ["dwindle.permanent_direction_override"] = false,
}
hl = {
    get_config = function(key) return options[key] end,
    get_window = function(selector)
        assert(selector == "address:0xaaa")
        return mail
    end,
    window_rule = function(spec)
        assert(spec.name == "glaze-mail-preview-startup")
        assert(spec.workspace == "6" and spec.float == false)
        assert(spec.match.class == "^firefox$")
        local rule = { spec = spec, enabled = true }
        function rule:set_enabled(value) self.enabled = value end
        rules[#rules + 1] = rule
        return rule
    end,
    on = function(event, callback)
        local sub = { callback = callback, removed = false }
        function sub:remove() self.removed = true end
        hooks[event] = sub
        return sub
    end,
    timer = function(callback, opts)
        assert(opts.type == "oneshot" and opts.timeout == 10000)
        local timer = { callback = callback, enabled = true }
        function timer:set_enabled(value) self.enabled = value end
        timers[#timers + 1] = timer
        return timer
    end,
    dispatch = function(action) commands[#commands + 1] = action end,
}

local register = assert(load(arg[1]))
register()
assert(browser_rule.enabled == false, "Firefox preview must suspend the browser rule")
local titled = assert(hooks["window.title"], "Firefox preview needs a title hook")
assert(hooks["window.open_early"] == nil, "Firefox previews cannot preselect before a title exists")
local preview_id = assert(arg[1]:match('preview_id = "([0-9a-f]+)"'), "Preview id missing from spec")
local preview = { address = "0xbbb", class = "firefox",
                  title = "aerc Mail preview " .. preview_id .. " — Mozilla Firefox" }
titled.callback({ address = "0xccc", class = "firefox",
                  title = "aerc Mail preview " .. string.rep("8", 32) })
assert(browser_rule.enabled == false, "Unrelated title restored the rule")
titled.callback(preview)
assert(browser_rule.enabled == true, "Preview title must restore the browser rule")
assert(#commands == 0, "Firefox startup must not dispatch preselect")

register()
assert(titled.removed and not rules[1].enabled and not timers[1].enabled)
assert(browser_rule.enabled == false, "Replacement registration must suspend the rule again")
timers[2].callback()
assert(browser_rule.enabled == true and hooks["window.title"].removed)
print("firefox startup rule match, suspend and restore verified")
