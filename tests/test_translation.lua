local addon, appdata = assert(arg[1]), assert(arg[2])
local function load_script(name)
    local env = setmetatable({}, { __index = _G })
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    _G[name] = env
    return env
end
local original_require = require
require = function(name)
    if name == "lfs" then
        return { attributes = function() return "directory" end }
    end
    return original_require(name)
end
function getFS()
    return { update_path = function(_, alias, file)
        if alias == "$app_data_root$" then return appdata .. "\\" end
        return addon .. "\\gamedata\\configs\\" .. file
    end }
end
local game_language = "ru"
game = { translate_string = function(id)
    return id == "pf_irc_translate_game_language" and game_language or id
end }
local config = load_script("pf_irc_chat_config")
load_script("pf_irc_emoji")
load_script("pf_irc_text_codec")
load_script("pf_irc_localization_data")
load_script("pf_irc_localization")
load_script("pf_irc_translate_response")
local calls, cancelled = 0, 0
pf_irc_translate_http = {
    now = function() return 0 end,
    has_letters = function(text) return text:match("%a") ~= nil end,
    detect_language = function() return "en" end,
    start = function(target, texts)
        assert(target == "ru" and #texts == 1)
        calls = calls + 1
        assert(not texts[1]:find("@Rookie", 1, true))
        local marker = assert(texts[1]:match("XQZ%d+ZXQ"))
        return '[["TRANSLATED ' .. marker .. ' %c[bad]","en"]]'
    end,
    poll = function(job) return 200, job end,
    close = function() cancelled = cancelled + 1 end
}
local translation = load_script("pf_irc_chat_translate")
local settings = translation.sync_settings()
assert(settings.manual and not settings.automatic and settings.target == "game")
assert(translation.effective_target("game") == "ru")
game_language = "en"
assert(translation.effective_target("game") == "en")
game_language = "ru"
assert(translation.effective_target("en") == "en")
local message = { kind = "chat", text = "hello @Rookie", nick = "Tester" }
assert(not translation.request({ message }, settings, 0) and calls == 0)
assert(not translation.is_candidate({ kind = "chat", nick = "NickServ", text = "notice" }))
assert(not translation.is_candidate({ kind = "chat", nick = "Tester", text = "own", own = true }))
assert(translation.toggle(message, "translate"))
assert(translation.request({}, settings, 0))
assert(translation.poll(0) and calls == 1)
local rendered, action = translation.presentation(message, settings)
assert(rendered == "TRANSLATED @Rookie % c[bad]" and action == "original")
assert(translation.toggle(message, action))
assert(translation.presentation(message, settings) == "hello @Rookie" and message.text == "hello @Rookie")

assert(config.save_translation_settings({ manual = true, automatic = true, target = "game", excluded = {en = true} }))
config = load_script("pf_irc_chat_config")
settings = translation.sync_settings(true)
assert(settings.automatic and settings.excluded.en)
local excluded = { kind = "chat", text = "another @Rookie", nick = "Tester" }
assert(not translation.request({ excluded }, settings, 1000), "excluded language sent to service")
assert(translation.toggle(excluded, "translate"), "manual translation should override exclusions")
assert(translation.request({}, settings, 1000) and calls == 2)
translation.prepare_reload()
assert(cancelled == 1 and not translation.poll(1000))

-- This scroll stub exposes the native absolute bounds used in the actor tick.
-- A large loaded message page must not be passed in full to HTTP.
local file = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb"))
local src = file:read("*a")
file:close()
local first = assert(src:find("function pf_irc_chat_tab:FirstVisibleMessageRow(", 1, true))
local last = assert(src:find("function pf_irc_chat_tab:PollHistoryPaging(", first, true))
local args
local view_env = setmetatable({
    pf_irc_chat_tab = {}, Frect = function() return {} end,
    pf_irc_chat_translate = {
        sync_settings = function() return { automatic = true } end,
        poll = function() return false end,
        can_request = function() return true end,
        request = function(rows) args = rows return #rows > 0 end
    }
}, { __index = _G })
setfenv(assert(loadstring(src:sub(first, last - 1))), view_env)()
local tab = setmetatable({ message_rows = {}, CanTranslateRows = function() return true end,
    messages = { GetAbsoluteRect = function(_, rect) rect.y1, rect.y2 = 215, 258 end }
}, { __index = view_env.pf_irc_chat_tab })
for index = 1, 150 do
    tab.message_rows[index] = { message = index,
        GetAbsoluteRect = function(_, rect) rect.y1, rect.y2 = (index - 1) * 20, index * 20 end }
end
tab:TickTranslation(nil)
assert(not args, "hidden PDA initiated translation")
tab:TickTranslation("chat")
assert(#args == 3 and args[1] == 11 and args[3] == 13, "auto translated rows outside the viewport")
assert(tab.translation_view_dirty)
print("PASS translation: actual game locale, opt-in automatic, saved exclusions, original toggle, sanitized result, F9 cancellation and viewport")
