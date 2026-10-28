local addon = assert(arg[1], "addon path is required")
local file = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb"))
local source = file:read("*a")
file:close()
local env = setmetatable({ pf_irc_chat_tab = {} }, { __index = _G })
local function method(name)
    local first = assert(source:find("function pf_irc_chat_tab:" .. name .. "(", 1, true), name)
    local last = source:find("\nfunction ", first + 1, true) or (#source + 1)
    setfenv(assert(loadstring(source:sub(first, last - 1))), env)()
end
for _, name in ipairs({ "Pulse", "Send", "SendFromButton", "OnChatEditCommit" }) do method(name) end
method("AddSettingsChannel")
local channel_form=setmetatable({settings_channels={},input_fields={focus=function(_,name)
    assert(name=="settings_channel") end}}, {__index=env.pf_irc_chat_tab})
function channel_form:ReleaseInlineInput() end
function channel_form:CommitSettingsChannel() end
function channel_form:RefreshSettingsChannelList() end
function channel_form:FillSettingsChannel(index) assert(index==1) end
channel_form:AddSettingsChannel()
assert(channel_form.settings_channels[1].store_history == true,
    "channel added through Settings did not default to persisted history")
local methods = env.pf_irc_chat_tab
env.pf_irc_input_field = { keyboard_layout = function() return "EN" end }
env.error_text = function(code) return code end
env.GetARGB = function() return 0 end
local revision, refreshed, paged, released, polled, scopes = 0, 0, 0, 0, 0, {}
env.pf_irc_chat = { get_state = function() polled = polled + 1 return { revision = revision } end }
local tab = setmetatable({ last_revision = -1, last_input_scope = "chat", last_layout = "EN" }, { __index = methods })
function tab:InputScope() return self.scope end
function tab:ReleaseInlineInput() released = released + 1 end
function tab:Refresh() refreshed = refreshed + 1 self.last_revision = revision end
function tab:PollHistoryPaging() paged = paged + 1 end
function tab:BeginLoginInput() end
function tab:BeginChatInput() end
tab.input_fields = { update = function(_, scope) scopes[#scopes + 1] = scope or "hidden" end }
for index = 1, 1000 do revision = index tab:Pulse() end
assert(refreshed == 0 and paged == 0 and polled == 0, "hidden tab rebuilt/paged chat")
assert(released == 1 and tab.last_input_scope == nil and tab.last_revision == -1,
    "hidden tab consumed a revision or retained input capture")
tab.scope = "chat"
tab:Pulse()
assert(refreshed == 1 and tab.last_revision == 1000, "returning tab did not catch up")
tab.scope, revision = "login", 1001 tab:Pulse()
tab.scope, revision = "settings", 1002 tab:Pulse()
assert(refreshed == 3, "visible login/settings refresh was blocked")

local sent_ok, panel_shown, panel_enabled, draft, focused = true, true, true, "hello", 0
env.pf_irc_chat.send_message = function(text) assert(text == draft) return sent_ok, "failed" end
tab.emoji_panel = { Show = function(_, value) panel_shown = value end,
    Enable = function(_, value) panel_enabled = value end }
tab.input_fields.get_text = function() return draft end
tab.input_fields.set_text = function(_, name, value) assert(name == "chat") draft = value end
tab.input_fields.commit = function() return true end
tab.status_value = { SetText = function() end, SetTextColor = function() end }
function tab:BeginChatInput() focused = focused + 1 end
tab:OnChatEditCommit()
assert(not panel_shown and not panel_enabled and draft == "", "Enter did not close emoji panel")
panel_shown, panel_enabled, draft = true, true, "button"
tab:SendFromButton()
assert(not panel_shown and not panel_enabled and draft == "", "button did not close emoji panel")
sent_ok, panel_shown, panel_enabled, draft = false, true, true, "retry"
tab:SendFromButton()
assert(panel_shown and panel_enabled and draft == "retry", "failed send lost panel or draft")
assert(focused == 3, "send did not restore input focus")
print("PASS PDA stubs: 1000 hidden revisions, visible catch-up/login/settings, Enter/button emoji close, failed-send draft")
