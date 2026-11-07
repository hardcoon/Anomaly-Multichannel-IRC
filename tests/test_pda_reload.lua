-- Model the engine's PDA lifetime, including Show(false)'s native-page reset.
-- LuaBind failure has side effects (pause/cursor) even when wrapped in pcall.
local addon = assert(arg[1], "addon path is required")
local file = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb"))
local source = file:read("*a")
file:close()
local function between(first, last)
    local a = assert(source:find(first, 1, true), first)
    local b = assert(source:find(last, a + #first, true), last)
    return source:sub(a, b - 1)
end
local lifecycle = between("local chat_singleton", "local STATUS_TEXT") ..
    between("function before_game_reload(", "function install_anomaly_load_dialog_hook(") ..
    between("function on_game_load(", "function set_active_subdialog(") .. [[
return {
    prepare = before_game_reload, loaded = on_game_load, get_ui = get_ui,
    install_window = function(window) chat_singleton = window end,
    existing_window = function() return chat_singleton end,
    detaching = function() return reload_detaching end
}
]]

local checks = 0
local function scenario(selected, shown, active_chat, already_paused)
    local engine = { paused = already_paused == true, cursor = shown == true,
        native_switches = 0, hides = 0, lookups = 0, fresh = 0, syncs = 0 }
    local function window()
        local w = { shown = true, updates = 0, shutdowns = 0 }
        w.input_fields = { shutdown = function() w.shutdowns = w.shutdowns + 1 end }
        function w:Show(value) assert(not self.destroyed, "stale window access") self.shown = value end
        function w:Refresh() assert(not self.destroyed, "stale refresh") end
        function w:Update() assert(not self.destroyed, "stale update") self.updates = self.updates + 1 end
        return w
    end
    local old, tasks, other = window(), window(), window()
    old.shown = shown and selected == "eptChat"
    local pda = { shown = shown, section = selected, selected = selected,
        active = active_chat and old or (selected == "eptChat" and tasks or other),
        children = { old } }
    function pda:IsShown() return self.shown end
    function pda:GetActiveSection() return self.section end
    function pda:GetActiveDialog() return self.active end
    function pda:SetActiveDialog(value) self.active = value end
    function pda:GetTabControl() return { GetActiveId = function() return self.selected end } end
    function pda:HideDialog()
        engine.hides = engine.hides + 1
        self.shown, engine.cursor = false, false
        -- Native Show(false) leaves the script child attached but resets active.
        if self.active then self.active:Show(false) self.active = tasks end
    end
    function pda:SetActiveSubdialog()
        engine.native_switches = engine.native_switches + 1
        engine.paused, engine.cursor = true, true
        error("LuaBind error: activating a PDA page during level teardown")
    end
    function pda:Update()
        for _, child in ipairs(self.children) do if child.shown then child:Update() end end
        if self.active then self.active:Update() end
    end
    local env = setmetatable({ ActorMenu = { get_pda_menu = function()
        engine.lookups = engine.lookups + 1 return pda
    end }, pf_irc_chat = {
        get_state = function() return { chat_open = true, ready = true } end,
        request_user_sync = function() engine.syncs = engine.syncs + 1 end
    }, pf_irc_chat_tab = function() engine.fresh = engine.fresh + 1 return window() end
    }, { __index = _G })
    env._G = env
    local api = setfenv(assert(loadstring(lifecycle)), env)()
    api.install_window(old)
    return engine, old, pda, api, env
end

for _, shown in ipairs({ false, true }) do
    for _, active_chat in ipairs({ false, true }) do
        for _, paused in ipairs({ false, true }) do
            local engine, old, pda, api = scenario("eptChat", shown, active_chat, paused)
            assert(api.prepare("quick load"))
            assert(engine.native_switches == 0, "reload activated a PDA page and raised the engine error UI")
            assert(engine.paused == paused, "chat changed the game's pause state")
            assert(not engine.cursor, "chat left a cursor/input receiver behind")
            assert(engine.hides == (shown and 1 or 0), "closed PDA was reopened/hidden again")
            assert(pda.active ~= old and not old.shown, "old script page is still updated by the PDA")
            assert(pda.selected == "eptChat" and pda.section == "eptChat", "selected tab was changed")
            pda:Update()
            assert(old.updates == 0 and old.shutdowns == 1)
            assert(api.existing_window() == nil and not api.detaching())
            local lookups = engine.lookups
            assert(api.prepare("actor net destroy"))
            assert(engine.lookups == lookups and old.shutdowns == 1, "duplicate teardown touched old UI")
            -- CUIWindow AutoDelete=false supports either destruction order.
            -- The native owner detaches hidden children before the old Lua VM dies.
            pda.children, old.destroyed = {}, true
            api.loaded()
            assert(engine.lookups == lookups, "load callback touched invalid C++ UI")
            local fresh = api.get_ui()
            assert(fresh ~= old and engine.fresh == 1 and engine.syncs == 1, "chat did not reopen normally")
            checks = checks + 1
        end
    end
end

for _, selected in ipairs({ "eptTasks", "eptContacts", "eptWeather" }) do
    local engine, old, pda, api = scenario(selected, true, false)
    local active = pda.active
    assert(api.prepare("actor net destroy"))
    assert(pda.active == active and pda.shown and engine.hides == 0, "unrelated PDA tab was changed")
    assert(pda.selected == selected and engine.native_switches == 0 and not engine.paused)
    assert(not old.shown and old.shutdowns == 1)
    checks = checks + 1
end

do
    local engine, old, pda, api = scenario("eptChat", false, false)
    api.install_window(nil)
    assert(api.prepare("no chat opened") and engine.lookups == 0, "unused chat touched native PDA")
    api.install_window(old)
    old.destroyed = true
    api.loaded()
    assert(old.shutdowns == 1 and engine.lookups == 0, "load fallback touched destroyed native UI")
    checks = checks + 1
end

do
    local engine, old, pda, api, env = scenario("eptChat", false, false)
    env.ActorMenu.get_pda_menu = function() return nil end
    old.destroyed = true
    assert(api.prepare("PDA already destroyed"))
    assert(old.shutdowns == 1 and api.existing_window() == nil and not api.detaching())
    checks = checks + 1
end

print("PASS PDA reload: " .. checks .. " cases; closed/open PDA, repeat F9, teardown, unrelated tabs, reopen, pause preserved")
