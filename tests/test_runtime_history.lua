local addon = assert(arg[1], "addon path is required")
local root = assert(arg[2], "temporary history root is required")
local known_directories = {}

package.preload.lfs = function()
    local function quote(path) return '"' .. tostring(path):gsub('"', '\\"') .. '"' end
    return {
        attributes = function(path, field)
            if known_directories[path] then return field == "mode" and "directory" or { mode = "directory" } end
            return nil
        end,
        mkdir = function(path)
            local result = os.execute("mkdir " .. quote(path) .. " >NUL 2>&1")
            if result == 0 or result == true then known_directories[path] = true return true end
            return false
        end,
        dir = function(path)
            local values = { ".", ".." }
            local prefix = path .. "\\"
            for candidate in pairs(known_directories) do
                if candidate:sub(1, #prefix) == prefix then
                    local rest = candidate:sub(#prefix + 1)
                    if rest ~= "" and not rest:find("\\", 1, true) then values[#values + 1] = rest end
                end
            end
            local index = 0
            return function() index = index + 1 return values[index] end
        end
    }
end

local events, started, now = {}, false, 1000
local profile = {
    address = "irc.example.test", port = 6697, tls = true, encoding = "utf-8",
    nick = "Tester", history_namespace = "hybridirc", deletable = true,
    channels = {
        { name = "#stored", key = "", require_registered_channel = false,
            required_modes = "", store_history = true },
        { name = "#stored-two", key = "", require_registered_channel = false,
            required_modes = "", store_history = true },
        { name = "#memory", key = "", require_registered_channel = false,
            required_modes = "", store_history = false }
    }
}

pf_irc_chat_config = {
    get_network_settings=function() return {use_ipv6=false} end,
    get_active_profile = function() return profile, "primary" end,
    get_profile = function() return profile end,
    list_profiles = function() return { "primary" } end,
    get_identity = function() return { install_id = "12345678-1234-4234-9234-123456789abc" } end,
    get_history_root = function() return root end,
    get_history_options = function()
        return { history_window_messages = 150, store_private_history = true }
    end,
    channel_history_referenced = function(_, name, include_disabled)
        name = name:lower()
        for _, channel in ipairs(profile.channels) do
            if channel.name:lower() == name and (include_disabled or channel.store_history == true) then return true end
        end
        return false
    end,
    is_muted = function() return false end,
    get_notification_settings = function()
        return { notify_public_messages = false, sound_public_messages = false,
            notify_private_messages = false, sound_private_messages = false }
    end,
    is_conversation_notifications_disabled = function() return false end,
    set_conversation_notifications_disabled = function() return true end,
    save_active_nick = function() return true end,
    save_profile = function(_, value) profile = value return true end,
    is_auto_login_enabled = function() return false end,
    set_auto_login = function() return true end,
    set_active_profile = function() return true end,
    reset_profile = function() return true end,
    delete_profile = function() return false, "not_used" end,
    mute = function() return true end,
    unmute = function() return true end
}

pf_irc_chat_transport = {
    start = function() started = true return true end,
    stop = function() started = false end,
    is_started = function() return started end,
    send = function() return true end,
    poll = function()
        local result = events
        events = {}
        return result
    end,
    attach = function() return false end
}
pf_irc_emoji = { to_wire = function(value) return value end,
    plain_text = function(value) return value end }
pf_irc_text_codec = { to_ui = function(value) return value end }
game = { translate_string = function(value) return value end }
pf_irc_localization = { translate = game.translate_string }
db = { actor = { id = function() return 1 end, give_game_news = function() end } }
function time_global() now = now + 200 return now end

pf_irc_chat_history = {}
local history_chunk = assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat_history.script"))
setfenv(history_chunk, setmetatable(pf_irc_chat_history, { __index = _G }))
history_chunk()

local function load_runtime()
    pf_irc_chat_registration = { is_busy=function() return false end, handle_event=function() return false end,
        transport_error=function() return false end, finish_login=function() end }
    rawset(_G, "__pf_irc_chat_process_runtime_v3", nil)
    assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat.script"))()
end

local function channel_key(name) return "channel:" .. name:lower() end
local function deliver(channel, first, last)
    events = {}
    for number = first, last do
        events[#events + 1] = { "MESSAGE", channel, "Friend", "nick:friend",
            "message-" .. number, "false" }
        if #events == 64 or number == last then update() events = {} end
    end
end

local function deliver_private(first, last)
    events = {}
    for number = first, last do
        events[#events + 1] = { "PRIVATE_MESSAGE", "Peer", "install:peer",
            "private-" .. number, "false" }
        if #events == 64 or number == last then update() events = {} end
    end
end

load_runtime()
assert(authorize("Tester"))
deliver("#stored", 1, 200)
assert(#get_messages() == 150)
assert(get_messages()[1].text == "message-51" and get_messages()[150].text == "message-200")

load_runtime()
assert(authorize("Tester"))
assert(#get_messages() == 50)
assert(get_messages()[1].text == "message-151" and get_messages()[50].text == "message-200")
for _ = 1, 2 do assert(load_message_page("older")) end
assert(#get_messages() == 150)
assert(get_messages()[1].text == "message-51" and get_messages()[150].text == "message-200")
assert(load_message_page("older"))
assert(#get_messages() == 150)
assert(get_messages()[1].text == "message-1" and get_messages()[150].text == "message-150")
assert(get_state().history_has_newer == true)

deliver("#stored", 201, 201)
assert(#get_messages() == 150 and get_messages()[150].text == "message-150")
assert(get_state().history_has_newer == true)
assert(load_message_page("newer"))
assert(get_messages()[150].text == "message-200")
assert(load_message_page("newer"))
assert(get_messages()[150].text == "message-201")
assert(get_state().history_has_newer == false)

assert(load_message_page("older"))
events = { { "MESSAGE", "#stored", "Tester", "install:self", "message-202", "true" } }
update()
assert(get_messages()[#get_messages()].text == "message-151")
assert(get_state().history_has_newer == true)

-- Switching away and back always opens the current tail instead of leaving a
-- channel stranded on an obsolete in-memory page.
assert(select_conversation(channel_key("#memory")))
assert(select_conversation(channel_key("#stored")))
assert(get_messages()[#get_messages()].text == "message-202")
assert(get_state().history_has_newer == false)
for _ = 1, 3 do assert(load_message_page("older")) end
assert(get_state().history_has_newer == true)

-- A message received while the native scrollbar is at the lower edge must
-- recover the current tail immediately. If the scrollbar is not at the edge,
-- the old page remains stable as tested by message-202 above.
assert(set_history_follow_latest(channel_key("#stored"), true))
deliver("#stored", 203, 203)
assert(get_messages()[#get_messages()].text == "message-203")
assert(get_state().history_has_newer == false)
for _, conversation in ipairs(get_conversations()) do
    if conversation.nick == "#stored" then assert(conversation.unread == 0) end
end

-- Persistent channels that have not been opened yet still receive messages;
-- their preview and first activation must not depend on reconnecting.
events = { { "MESSAGE", "#stored-two", "Friend", "nick:friend",
    "stored-two-one", "false" } }
update()
local stored_two_preview = nil
for _, conversation in ipairs(get_conversations()) do
    if conversation.nick == "#stored-two" then stored_two_preview = conversation.last_message end
end
assert(stored_two_preview == "stored-two-one")
assert(select_conversation(channel_key("#stored-two")))
assert(#get_messages() == 1 and get_messages()[1].text == "stored-two-one")

-- Private IRC NOTICE targets contain our own nickname. They must become a
-- visible service dialog instead of an unlisted channel:tester object.
events = { { "NOTICE", "Tester", "NickServ", "account:nickserv",
    "This nickname is registered.", } }
update()
local nickserv_key = nil
for _, conversation in ipairs(get_conversations()) do
    if conversation.nick == "NickServ" then nickserv_key = conversation.key end
end
assert(nickserv_key and select_conversation(nickserv_key))
assert(#get_messages() == 1 and get_messages()[1].text == "This nickname is registered.")

-- A NOTICE explicitly addressed to a channel remains in that channel.
events = { { "NOTICE", "#stored-two", "OperServ", "host:services",
    "Channel maintenance notice.", } }
update()
assert(select_conversation(channel_key("#stored-two")))
assert(get_messages()[#get_messages()].text == "Channel maintenance notice.")

-- ChanServ's welcome NOTICE is addressed to a channel by the server, but the
-- UI deliberately keeps all ChanServ traffic in its service dialog.
events = { { "NOTICE", "#stored-two", "ChanServ", "host:chanserv",
    "Welcome to the channel.", } }
update()
local chanserv_key = nil
for _, conversation in ipairs(get_conversations()) do
    if conversation.nick == "ChanServ" then chanserv_key = conversation.key end
end
assert(chanserv_key and select_conversation(chanserv_key))
assert(get_messages()[#get_messages()].text == "Welcome to the channel.")

assert(select_conversation(channel_key("#memory")))
deliver("#memory", 1, 25)
assert(#get_messages() == 25)
assert(pf_irc_chat_history.get_entry("channel", channel_key("#memory")) == nil)

deliver_private(1, 202)
local private_entry = pf_irc_chat_history.get_entry("private", "identity:install:peer")
assert(private_entry and pf_irc_chat_history.get_log_path(private_entry))

load_runtime()
assert(authorize("Tester"))
local conversations = get_conversations()
local memory_key, private_key_value = nil, nil
for _, conversation in ipairs(conversations) do
    if conversation.nick == "#memory" then memory_key = conversation.key end
    if conversation.nick == "Peer" then private_key_value = conversation.key end
end
assert(memory_key and select_conversation(memory_key) and #get_messages() == 0)
assert(private_key_value and select_conversation(private_key_value))
assert(#get_messages() == 50 and get_messages()[50].text == "private-202")
for _ = 1, 3 do assert(load_message_page("older")) end
assert(get_state().history_has_newer == true)
deliver_private(203, 203)
assert(get_messages()[#get_messages()].text ~= "private-203")
assert(set_history_follow_latest(private_key_value, true))
deliver_private(204, 204)
assert(get_messages()[#get_messages()].text == "private-204")
assert(get_state().history_has_newer == false)
for _, conversation in ipairs(get_conversations()) do
    if conversation.nick == "Peer" then assert(conversation.unread == 0) end
end

print("runtime history tests passed")

-- Credential IPC is polled even before login, and never becomes chat/history.
disconnect()
local sent
local background_start
pf_irc_chat_transport.start = function(background) background_start = background started = true return true end
pf_irc_chat_transport.send = function(fields) sent = fields return true end
local request = assert(request_login_credentials("Tester"))
assert(sent[1] == "CREDENTIALS_LOAD" and background_start == true, "PDA credential lookup used blocking startup")
events = { { "CREDENTIALS", request, "Example % password", "" } }
update()
local reply = assert(take_login_credentials(request))
assert(reply.password == "Example % password" and reply.error == "")
assert(not take_login_credentials(request), "credential reply was retained after consumption")
assert(not get_state().authorized, "credential lookup signed in implicitly")
assert(authorize("Tester", "Example % password", false))
assert(sent[1] == "CONNECT_AUTH" and sent[#sent] == "memory" and sent[#sent - 1] == "Example % password")
assert(get_state().password == nil, "password entered a runtime snapshot")
disconnect()
assert(authorize("Tester"))
assert(sent[#sent] == "auto" and sent[#sent - 1] == "", "automatic login did not use scoped vault lookup")
assert(not authorize("Tester", "Injected\r\ntext", true), "control injection accepted")
assert(not authorize("Tester", string.rep("a", 513), true), "oversized password accepted")
pf_irc_localization.utf8 = function() return "Localized credential warning" end
events = { { "WARNING", "credentials_save_failed", "Raw bridge warning" } }
update()
assert(get_messages()[#get_messages()].text == "Localized credential warning", "credential warning was not localized")
print("auth runtime tests passed: idle credential IPC, one-shot replies, auto/manual modes, no snapshot secret, validation")

-- The badge comes from server-supplied per-channel privileges at receipt time,
-- and must survive paging/restart without granting it to a textual impersonation.
assert(select_conversation(channel_key("#stored")))
events = {
    { "USER", "#stored", "upsert", "Operator", "install:operator", "@", "online" },
    { "MESSAGE", "#stored", "Operator", "install:operator", "operator-before-deop", "false" },
    { "USER", "#stored", "upsert", "Operator", "install:operator", "", "online" },
    { "MESSAGE", "#stored", "Operator", "install:operator", "operator-after-deop", "false" },
    { "MESSAGE", "#stored", "Ordinary", "install:ordinary", "@Operator [Administrator]: fake text", "false" },
    { "PRESENCE", "#stored", "join", "Visitor", "install:visitor" },
    { "PRESENCE", "#stored", "leave", "Visitor", "install:visitor" },
    { "NICK", "Visitor", "NewVisitor", "install:visitor", "online" }
}
update()
local function verify_display_events()
    local found = {}
    for _, message in ipairs(get_messages()) do found[message.text] = message end
    assert(found["operator-before-deop"].kind == "chat" and found["operator-before-deop"].admin == true)
    assert(found["operator-after-deop"].admin == false)
    assert(found["@Operator [Administrator]: fake text"].admin == false)
    local kinds = {}
    for _, message in ipairs(get_messages()) do kinds[message.kind] = true end
    assert(kinds.join and kinds.leave and kinds.nick, "service event classification was lost")
end
verify_display_events()
disconnect()
load_runtime()
assert(authorize("Tester"))
assert(select_conversation(channel_key("#stored")))
verify_display_events()
print("display runtime tests passed: server roles, deop, text impersonation, typed events, persistent history")

-- A temporary channel uses the same bounded persistent history as configured
-- channels. Its archive must survive pruning, reconnect and a fresh runtime.
assert(add_temporary_channel("#temporary-history", ""))
deliver("#temporary-history", 1, 175)
assert(#get_messages() == 150 and get_messages()[150].text == "message-175")
assert(pf_irc_chat_history.get_entry("channel", channel_key("#temporary-history")))
assert(select_conversation(channel_key("#stored")))
assert(select_conversation(channel_key("#temporary-history")))
assert(get_messages()[#get_messages()].text == "message-175")
local saved_profile = pf_irc_chat_config.get_active_profile()
assert(save_profile("primary", saved_profile))
assert(pf_irc_chat_history.get_entry("channel", channel_key("#temporary-history")), "saving settings pruned a temporary archive")
disconnect()
load_runtime()
assert(authorize("Tester"))
assert(pf_irc_chat_history.get_entry("channel", channel_key("#temporary-history")), "fresh runtime erased a temporary archive")
assert(add_temporary_channel("#temporary-history", ""))
assert(#get_messages() == 50 and get_messages()[50].text == "message-175", "re-adding a temporary channel did not restore its latest page")
assert(load_message_page("older"))
assert(#get_messages() == 100 and get_messages()[1].text == "message-76")
assert(clear_messages())
assert(#get_messages() == 0)
deliver("#temporary-history", 176, 176)
assert(#get_messages() == 1)
assert(delete_channel(channel_key("#temporary-history")))
assert(not pf_irc_chat_history.get_entry("channel", channel_key("#temporary-history")), "deleting a temporary conversation retained its archive")
print("temporary history: bounded window, channel switch, settings save, fresh runtime/re-add, paging, clear and delete")
