local addon = assert(arg[1])
local function load_module(name)
    local env = setmetatable({}, { __index = _G })
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    return env
end
pf_irc_text_codec = load_module("pf_irc_text_codec")
pf_irc_localization_data = load_module("pf_irc_localization_data")
pf_irc_chat_display = load_module("pf_irc_chat_display")
local display = pf_irc_chat_display
local settings = display.apply({}, { show_join_messages = false,
    show_leave_messages = false, show_nick_changes = false })
assert(settings.highlight_administrators and not settings.compact_messages)
local customized = display.apply({}, { administrator_label_ru = "Модератор", administrator_label_en = "Moderator" })
assert(display.administrator_label(customized, "ru") == "Модератор")
assert(display.administrator_label(customized, "en") == "Moderator")
assert(display.signature(customized) ~= display.signature(display.apply({})))
for _, kind in ipairs({ "join", "leave", "nick" }) do
    assert(not display.visible({ kind = kind }, settings))
end
for _, lang in ipairs({ "ru", "en" }) do
    local strings = pf_irc_localization_data.translations[lang]
    for _, id in ipairs({ "pf_irc_user_joined", "pf_irc_user_left", "pf_irc_user_renamed" }) do
        local text = string.format(strings[id], "Tester", "Other")
        assert(not display.visible({ kind = "system", nick = "", text = text }, settings))
        assert(not display.visible({ kind = "system", nick = "", text = pf_irc_text_codec.to_ui(text) }, settings))
        assert(display.visible({ kind = "chat", nick = "Player", text = text }, settings), "player text misclassified as a service event")
        assert(display.visible({ kind = "system", nick = "ChanServ", text = text }, settings), "service notice hidden as a join/leave event")
    end
end
assert(display.visible({ kind = "warning", text = "Warning" }, settings))
assert(display.visible({ kind = "error", text = "Error" }, settings))
local raw = { { kind = "join" }, { kind = "chat", nick = "Player", text = "Hi" }, { kind = "leave" } }
local shown = display.filter(raw, settings)
assert(#raw == 3 and #shown == 1 and shown[1] == raw[2], "filter changed stored messages or ordering")
print("PASS display filters: defaults, typed events, legacy RU/EN UTF-8/CP1251, player/service text, errors, unchanged history")

-- Exercise actual row construction: native widgets are replaced with geometry
-- stubs, while header/compact decisions, raw mention target and colors stay real.
local source = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb")):read("*a")
local function widget()
    return { width = 424, height = 18, x = 0, y = 0,
        SetText = function(self, value) self.text = value end,
        SetTextColor = function(self, value) self.color = value end,
        SetEllipsis = function() end,
        AdjustWidthToText = function(self) self.width = #(self.text or "") * 4 end,
        AdjustHeightToText = function(self) self.height = 20 end,
        GetWidth = function(self) return self.width end, GetHeight = function(self) return self.height end,
        SetWndSize = function(self, v) self.width, self.height = v.x, v.y end,
        SetWndPos = function(self, v) self.x, self.y = v.x, v.y end,
        Show = function(self, value) self.shown = value end,
        Enable = function(self, value) self.enabled = value end,
        GetAbsoluteRect = function(self, rect)
            rect.x1,rect.y1,rect.x2,rect.y2=self.x,self.y,self.x+self.width,self.y+self.height
        end,
        IsCursorOverWindow = function(self) return self.over == true end,
        SetAutoDelete = function() end }
end
local env = setmetatable({ pf_irc_message_row = {}, super = function() end,
    ui_events = { BUTTON_CLICKED = 1 }, MENTION_COLOR = "mention",
    GetARGB = function(_, r, g, b) return table.concat({r,g,b}, ",") end,
    nick_color = function(nick) return nick == "ChanServ" and "215,120,105" or "player-color" end,
    translated = function() return "Administrator" end,
    pf_irc_localization = { language = function() return "en" end },
    pf_irc_emoji = { plain_text = function(value) return value end },
    vector2 = function() return { set = function(self, x, y) self.x,self.y=x,y return self end } end
}, { __index = _G })
local first = assert(source:find("function pf_irc_message_row:__init(", 1, true))
local last = assert(source:find("\nfunction ", first + 1, true))
setfenv(assert(loadstring(source:sub(first, last - 1))), env)()
local function row(compact, admin, highlight, grouped, label)
    local windows = {}
    local xml = { InitWindow = function() end,
        InitTextWnd = function(_, id) local w = widget() windows[id] = w return w end,
        Init3tButton = function() return widget() end }
    local instance = widget()
    instance.Register, instance.AddCallback = function() end, function() end
    env.pf_irc_message_row.__init(instance,
        { display_settings = display.apply({}, {compact_messages=compact, highlight_administrators=highlight,
            administrator_label_en=label}) },
        { kind="chat", nick="Operator", text="Hello", admin=admin, time="12:34" }, grouped, 14,14,xml)
    return instance
end
local normal = row(false, true, true, false)
assert(normal.body.y == 18 and normal.nick.text == "Operator:")
assert(normal.administrator.x < normal.nick.x and normal.administrator.text == "[Administrator]")
assert(normal.administrator.shown and normal.administrator.color == "215,120,105")
assert(normal.nick.color == "player-color" and normal.mention_nick == "Operator")
local compact = row(true, true, true, true)
assert(compact.body.y == 0 and compact.body.x > compact.administrator.x + compact.administrator.width)
assert(compact.administrator.x < compact.nick.x and compact.nick.x < compact.body.x)
assert(compact.administrator.shown and compact.mention_nick == "Operator")
assert(not row(false, true, false, false).administrator.shown)
assert(not row(false, false, true, false).administrator.shown)
assert(not row(false, true, true, true).administrator.shown)
assert(row(true, true, true, false, "Moderator").administrator.text == "[Moderator]")
print("PASS message rows: normal/compact, fixed badge color, independent nickname color, raw mention target, grouping and checkbox")

-- Hover across the complete rendered nickname, including its operator badge.
-- The mention itself stays to the left and always inserts the raw IRC nick.
local helper_first = assert(source:find("local function cursor_over_with_left_padding(", 1, true))
local helper_last = assert(source:find("\nlocal function ", helper_first + 1, true))
setfenv(assert(loadstring(source:sub(helper_first, helper_last - 1):gsub("local function", "function", 1))), env)()
for _, name in ipairs({ "Update", "Mention" }) do
    local start = assert(source:find("function pf_irc_message_row:" .. name .. "(", 1, true))
    local finish = assert(source:find("\nend", start + 1, true)) + 3
    setfenv(assert(loadstring(source:sub(start, finish))), env)()
end
env.CUIScriptWnd = { Update=function() end }
env.Frect = function() return {} end
local cursor = {x=0,y=0}
env.GetCursorPosition = function() return cursor end
for _, instance in ipairs({normal,compact}) do
    for _, x in ipairs({44, instance.nick.x-1, instance.nick.x+2}) do
        cursor.x,cursor.y=x,2
        env.pf_irc_message_row.Update(instance)
        assert(instance.mention_button.shown, "badge/gap/nick did not retain the mention target")
    end
    assert(instance.administrator.enabled == false, "badge intercepted nickname hover")
    assert(instance.mention_button.x == 24 and instance.administrator.x >= 44)
    cursor.x,cursor.y=instance.nick.x+instance.nick.width+20,2
    env.pf_irc_message_row.Update(instance)
    assert(not instance.mention_button.shown, "body text triggered nickname hover")
    instance.mention_button.over=true
    env.pf_irc_message_row.Update(instance)
    assert(instance.mention_button.shown, "moving onto @ hid the mention button")
    instance.owner={InsertMention=function(_, value) assert(value=="Operator") end}
    env.pf_irc_message_row.Mention(instance)
end
print("PASS operator hover: badge/gap/nick/@ share mention target without overlapping or inserting the badge")

env.pf_irc_chat_tab = {}
for _, name in ipairs({ "ShowSettingsPage", "SetSettingsWindows", "PollHistoryPaging" }) do
    local start = assert(source:find("function pf_irc_chat_tab:" .. name .. "(", 1, true))
    local finish = source:find("\nfunction ", start+1, true) or (#source+1)
    setfenv(assert(loadstring(source:sub(start, finish-1))), env)()
end
local function windows() return setmetatable({}, { __index = function(t,k) local w=widget() rawset(t,k,w) return w end }) end
local controls = windows()
local tab = setmetatable({ settings_labels=windows(), display_checks=windows(), settings_tab="connection" }, {
    __index = function(_,key) return env.pf_irc_chat_tab[key] or controls[key] end })
for _, name in ipairs({ "ReleaseInlineInput", "HideProfileList", "CommitSettingsChannel",
    "RefreshSensitiveSettings", "RefreshSettingsDeletionState", "RefreshTransportSettings" }) do tab[name]=function() end end
tab:ShowSettingsPage("display")
for _, key in ipairs(display.fields) do assert(tab.display_checks[key].shown and tab.settings_labels[key].shown) end
assert(tab.display_panel.shown and not tab.notifications_panel.shown)
tab:ShowSettingsPage("notifications")
for _, key in ipairs(display.fields) do assert(not tab.display_checks[key].shown and not tab.settings_labels[key].shown) end
assert(not tab.display_panel.shown and tab.notifications_panel.shown)

local clock, pages = 0, 0
env.time_global=function() return clock end
env.scroll_edge_state=function() return true,true,0 end
env.pf_irc_chat={ set_history_follow_latest=function() end,
    load_message_page=function() pages=pages+1 return true end }
local paging = setmetatable({ display_settings=settings,
    settings={ IsShown=function() return false end }, Refresh=function() end,
    messages={ GetMinScrollPos=function() return 0 end, GetMaxScrollPos=function() return 0 end,
        GetCurrentScrollPos=function() return 0 end } }, {__index=env.pf_irc_chat_tab})
local state={chat_open=true,active_conversation="channel:test",history_has_older=true}
paging:PollHistoryPaging(state)
paging:PollHistoryPaging(state)
assert(pages==1, "hidden-event history was scanned without a frame budget")
clock=300 paging:PollHistoryPaging(state)
assert(pages==2, "an entirely hidden page prevented loading older messages")
state.history_has_older=false state.history_has_newer=true clock=600
paging:PollHistoryPaging(state)
assert(pages==2, "filtered paging bounced back to the other end of history")
paging.filtered_history_direction="newer"
paging:PollHistoryPaging(state)
assert(pages==3)
paging.settings.IsShown=function() return true end clock=900
paging:PollHistoryPaging(state)
assert(pages==3, "history paged while settings were open")
print("PASS display page isolation and filtered paging: frame budget, empty page recovery, both directions, no end bounce or background paging")
