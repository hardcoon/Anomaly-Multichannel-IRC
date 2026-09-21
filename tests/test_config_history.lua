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
function fs:update_path(alias, path)
    if alias == "$game_config$" then return addon .. "\\gamedata\\configs\\" .. path end
    if alias == "$app_data_root$" then return appdata .. "\\" end
    error("unexpected alias " .. tostring(alias))
end
function getFS() return fs end

assert(loadfile(addon .. "\\gamedata\\scripts\\pf_irc_chat_config.script"))()
local settings = assert(load_settings(true))
local options = assert(get_history_options())
assert(options.history_window_messages == 150 and options.store_private_history == true)

for _, name in ipairs({ "primary", "backup" }) do
    local profile = assert(settings.profiles[name])
    assert(profile.history_namespace == "hybridirc")
    assert(profile.channels[1].name == "#anomaly-main-cis")
    assert(profile.channels[1].store_history == true)
    assert(profile.channels[2].name == "#anomaly-main-en")
    assert(profile.channels[2].store_history == false)
end
assert(channel_history_referenced("hybridirc", "#ANOMALY-MAIN-CIS"))
assert(not channel_history_referenced("hybridirc", "#anomaly-main-en"))

assert(save_profile("custom", {
    address = "irc.example.test", port = 6697, tls = true, encoding = "utf-8", nick = "",
    channels = { { name = "#custom", key = "", require_registered_channel = false,
        required_modes = "" } }
}, true))
local custom = assert(get_profile("custom"))
assert(custom.history_namespace == "custom")
assert(custom.channels[1].store_history == false)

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
