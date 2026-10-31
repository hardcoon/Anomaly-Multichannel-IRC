local addon = assert(arg[1], "addon path is required")
local appdata = assert(arg[2], "appdata path is required")

package.preload.lfs = function()
    return {
        attributes = function(_, field)
            return field == "mode" and "directory" or { mode = "directory" }
        end,
        mkdir = function() return true end
    }
end

local fs = {}
local default_config_root = addon .. "\\gamedata\\configs\\"
function fs:update_path(alias, path)
    if alias == "$game_config$" then return default_config_root .. path end
    if alias == "$app_data_root$" then return appdata .. "\\" end
    error("unexpected alias " .. tostring(alias))
end
function getFS() return fs end

pf_irc_chat_display = {}
local display_chunk = assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat_display.script"))
setfenv(display_chunk, setmetatable(pf_irc_chat_display, { __index = _G }))()
assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat_config.script"))()
local settings = assert(load_settings(true))
assert(get_registration_url() == "https://webchat.hybridirc.com/")
local options = assert(get_history_options())
assert(options.history_window_messages == 150 and options.store_private_history == true)

assert(settings.active_profile == "main-1")
assert(table.concat(list_profiles(), ",") == "main-1,main-2,main-3-wss")
assert(not settings.profiles.primary and not settings.profiles.backup)
for _, name in ipairs({ "main-1", "main-2", "main-3-wss" }) do
    local profile = assert(settings.profiles[name])
    assert(profile.history_namespace == "hybridirc")
    assert(profile.channels[1].name == "#anomaly-main-cis")
    assert(profile.channels[1].store_history == true)
    assert(profile.channels[2].name == "#anomaly-main-en")
    assert(profile.channels[2].store_history == true)
    assert(profile.tls and profile.websocket_path == "/")
    assert(profile.transport == (name == "main-3-wss" and "wss" or "tcp"))
    assert(profile.port == (name == "main-3-wss" and 7002 or 6697))
    assert(profile.address == (name == "main-1" and "nexus.hybridirc.com" or "irc.hybridirc.com"))
    assert(set_active_profile(name))
    assert(load_settings(true).active_profile == name)
end
assert(delete_profile("main-3-wss"))
assert(load_settings(true).profiles["main-3-wss"] == nil)
assert(reset_profile("main-1"))
assert(get_profile("main-3-wss").transport == "wss")
assert(table.concat(list_profiles(), ",") == "main-1,main-2,main-3-wss")
print("three clean defaults: order, transport, shared history, save/reload, delete and restore passed")
assert(channel_history_referenced("hybridirc", "#ANOMALY-MAIN-CIS"))
assert(channel_history_referenced("hybridirc", "#anomaly-main-en"))

assert(save_profile("custom", {
    address = "irc.example.test", port = 6697, tls = true, encoding = "utf-8", nick = "",
    channels = { { name = "#custom", key = "", require_registered_channel = false,
        required_modes = "" }, { name = "#explicit-no-history", key = "",
        require_registered_channel = false, required_modes = "", store_history = false } }
}, true))
local custom = assert(get_profile("custom"))
assert(custom.history_namespace == "custom")
assert(custom.channels[1].store_history == true, "new permanent channel did not default to stored history")
assert(custom.channels[2].store_history == false, "explicitly disabled history was overwritten")
assert(not channel_history_referenced("custom", "#explicit-no-history"))
assert(channel_history_referenced("custom", "#explicit-no-history", true))
assert(set_ui_language("en"))
assert(load_settings(true).ui_language == "en")
assert(get_profile("custom").channels[1].store_history == true)
assert(get_profile("custom").channels[2].store_history == false)
assert(set_auto_login(true))
assert(load_settings(true).ui_language == "en", "saving other preferences lost the UI language")
assert(not set_ui_language("de"))

local profiles_path = appdata .. "\\pf_irc_chat_multichannel\\profiles.ltx"
local file = assert(io.open(profiles_path, "rb"))
local content = file:read("*a")
file:close()
content = content:gsub("history_window_messages = 150", "history_window_messages = 5000")
content = content:gsub("store_private_history = true", "store_private_history = false")
file = assert(io.open(profiles_path, "wb"))
assert(file:write(content))
file:close()
load_settings(true)
options = assert(get_history_options())
assert(options.history_window_messages == 1000)
assert(options.store_private_history == false)

print("config history tests passed")

local display = assert(get_display_settings())
assert(display.show_join_messages and display.show_leave_messages and display.show_nick_changes)
assert(display.highlight_administrators and not display.compact_messages)
local saved_profile = assert(get_profile("custom"))
assert(save_profile("custom", saved_profile, true, {
    show_join_messages = false, show_leave_messages = false, show_nick_changes = false,
    compact_messages = true, highlight_administrators = false
}))
assert(set_ui_language("ru"))
assert(set_auto_login(false))
load_settings(true)
display = assert(get_display_settings())
assert(not display.show_join_messages and not display.show_leave_messages and not display.show_nick_changes)
assert(display.compact_messages and not display.highlight_administrators)
assert(save_profile("custom", saved_profile, true, { notify_public_messages = true }))
assert(get_display_settings().compact_messages, "saving another settings page lost display preferences")
print("display preferences persisted through profile/language/auto-login saves and reload")

-- Labels are modpack defaults, not player preferences. Editing the bundled
-- config must change the word even when the player already has saved settings.
file = assert(io.open(profiles_path, "rb"))
content = file:read("*a") file:close()
assert(not content:find("administrator_label_", 1, true), "player settings locked the bundled label")
file = assert(io.open(default_config_root .. "pf_irc_chat_profiles.ltx", "rb"))
content = file:read("*a") file:close()
content = content:gsub("administrator_label_ru = [^\r\n]*", "administrator_label_ru = Модератор")
content = content:gsub("administrator_label_en = [^\r\n]*", "administrator_label_en = Moderator")
default_config_root = appdata .. "\\"
file = assert(io.open(default_config_root .. "pf_irc_chat_profiles.ltx", "wb"))
assert(file:write(content)) file:close()
assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat_config.script"))()
display = assert(get_display_settings())
assert(display.administrator_label_ru == "Модератор" and display.administrator_label_en == "Moderator")
assert(display.compact_messages, "updating bundled labels reset player preferences")
print("label defaults updated without resetting existing player preferences")

-- The interim Register URL belongs to the modpack, not saved player settings.
local custom_url = "https://registration.example.invalid/account?lang=en"
content = content:gsub("registration_url = [^\r\n]*", "registration_url = " .. custom_url)
local function write_defaults(value)
    local target = assert(io.open(default_config_root .. "pf_irc_chat_profiles.ltx", "wb"))
    assert(target:write(value)) target:close()
end
write_defaults(content)
assert(get_registration_url() == custom_url, "modpack URL change was hidden by saved settings")
assert(set_ui_language("en"))
file = assert(io.open(profiles_path, "rb"))
local saved = file:read("*a") file:close()
assert(not saved:find("registration_url", 1, true), "temporary URL entered player preferences")
assert(load_settings(true).compact_messages, "editing registration URL reset display preferences")
write_defaults(content:gsub("registration_url = [^\r\n]*", "registration_url = "))
assert(get_registration_url() == "", "empty registration URL did not disable the link")
write_defaults(content:gsub("registration_url = [^\r\n]*", "removed_registration_url = ignored"))
assert(get_registration_url() == "https://webchat.hybridirc.com/", "missing temporary setting has no default")
print("registration URL: bundled default, custom destination, saved preference isolation, disable and omitted-key fallback")
