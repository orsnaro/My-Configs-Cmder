-- Runtime-only rules: select the split before mapping, never move a mapped preview.
return function(spec)
    assert(hl.get_config("general.layout") == "dwindle", "Preview needs Dwindle")
    assert(hl.get_config("dwindle.use_active_for_splits"), "Preview needs active-window splits")
    assert(not hl.get_config("dwindle.permanent_direction_override"), "Preview needs one-shot preselection")
    local function get_mail()
        local mail = hl.get_window("address:" .. spec.mail_address)
        if mail and mail.class == "aerc-mail" and mail.workspace and
                mail.workspace.id == spec.workspace and not mail.floating then
            return mail
        end
    end
    assert(get_mail(), "Mail window is unavailable")

    local old = _G.glaze_mail_preview_startup
    if old then old.stop() end
    local state = {}
    _G.glaze_mail_preview_startup = state
    local function is_preview(window)
        if spec.browser == 'firefox.desktop' then
            -- Firefox app profile opens file:// previews as plain firefox windows; the generated
            -- preview document is <title>aerc Mail preview <preview_id></title> (may gain a
            -- suffix like " - Mozilla Firefox"), so compare a plain prefix.
            if not window or window.class ~= 'firefox' or type(window.title) ~= 'string' then
                return false
            end
            local prefix = 'aerc Mail preview ' .. spec.preview_id
            return window.title:sub(1, #prefix) == prefix
        end
        if not window or type(window.class) ~= "string" then return false end
        local id, page = window.class:match("^brave%-.*_glaze%-mail%-preview_" .. spec.invocation ..
                                          "_([0-9a-f]+)_([a-z]+)%.html%-")
        return id and #id == 32 and (page == "blocked" or page == "images")
    end
    if spec.browser == 'firefox.desktop' then
        state.rule = hl.window_rule({
            name = "glaze-mail-preview-startup",
            match = { class = "^firefox$", title = "^aerc Mail preview " .. spec.preview_id .. ".*$" },
            workspace = tostring(spec.workspace), float = false,
        })
        -- A preview maps before its title exists, indistinguishable from normal browsing.
        -- Suspend the search-workspace rule so it maps on the mail workspace; re-enable as
        -- soon as the title identifies the preview (or when this startup state expires).
        if _G.glaze_focus_browser_rule ~= nil then
            _G.glaze_focus_browser_rule:set_enabled(false)
            state.browser_rule = _G.glaze_focus_browser_rule
        end
        -- No open_early preselect for Firefox: the title does not exist yet at that point.
        -- Right-side placement is handled by the compositor hook after the window is laid out.
        state.retitled = hl.on("window.title", function(window)
            if state.browser_rule ~= nil and is_preview(window) then
                pcall(function() state.browser_rule:set_enabled(true) end)
                state.browser_rule = nil
            end
        end)
    else
        state.rule = hl.window_rule({
            name = "glaze-mail-preview-startup",
            match = { class = "^brave-.*_glaze-mail-preview_" .. spec.invocation ..
                              "_[0-9a-f]{32}_(blocked|images)\\.html-.*$" },
            workspace = tostring(spec.workspace), float = false,
        })
        state.early = hl.on("window.open_early", function(window)
            if not is_preview(window) then return end
            local mail = get_mail()
            if not mail then return end
            hl.dispatch(hl.dsp.focus({ window = mail }))
            hl.dispatch(hl.dsp.layout("preselect r"))
            state.armed = window.address
        end)
        state.opened = hl.on("window.open", function(window)
            if window.address ~= state.armed then return end
            hl.dispatch(hl.dsp.layout("preselect none"))
            state.armed = nil
        end)
    end
    function state.stop()
        if state.early then state.early:remove() end
        if state.opened then state.opened:remove() end
        if state.retitled then state.retitled:remove() end
        state.rule:set_enabled(false)
        if state.browser_rule ~= nil then
            -- The rule object may belong to a pre-reload config generation; never let a
            -- stale handle break teardown (a reload re-creates the rule enabled anyway).
            pcall(function() state.browser_rule:set_enabled(true) end)
            state.browser_rule = nil
        end
        if state.timer then state.timer:set_enabled(false) end
        if state.armed then hl.dispatch(hl.dsp.layout("preselect none")) end
        if _G.glaze_mail_preview_startup == state then _G.glaze_mail_preview_startup = nil end
    end
    state.timer = hl.timer(state.stop, { timeout = 10000, type = "oneshot" })
end
