local addon, appdata = assert(arg[1]), assert(arg[2])
package.preload.lfs=function() return {attributes=function() return "directory" end,mkdir=function() return true end} end
local function module(name,env)
    env=setmetatable(env or {},{__index=_G})
    setfenv(assert(loadfile(addon.."/gamedata/scripts/"..name..".script")),env)()
    return env
end
pf_irc_chat_display=module("pf_irc_chat_display")
local fs={update_path=function(_,alias,path)
    if alias=="$game_config$" then return addon.."/gamedata/configs/"..path end
    if alias=="$app_data_root$" then return appdata.."/" end
    error(alias)
end}
local config=module("pf_irc_chat_config",{getFS=function() return fs end})
assert(config.get_network_settings().use_ipv6==false,"clean installation did not default to IPv4")
local settings=assert(config.load_settings())
settings.use_ipv6=true
assert(config.save_settings(settings))
assert(config.load_settings(true))
assert(config.get_network_settings().use_ipv6==true,"global mode did not survive reload")
for _,name in ipairs({"main-1","main-2","main-3-wss"}) do
    assert(config.set_active_profile(name))
    assert(config.get_network_settings().use_ipv6==true,"profile activation changed global mode")
    assert(config.get_profile(name).use_ipv6==nil,"global mode leaked into a server profile")
end
local path=appdata.."/pf_irc_chat_multichannel/profiles.ltx"
local f=assert(io.open(path,"rb"));local text=f:read("*a");f:close()
assert(text:match("%[general%].-use_ipv6 = true"),"global mode was not stored in general")
for section in text:gmatch("%[profile_[^%]]+%]([^%[]*)") do assert(not section:find("use_ipv6",1,true),"server section contains global mode") end
-- Old files remain unchanged on read and acquire IPv4 by default.
text=text:gsub("use_ipv6 = true\r?\n","")
f=assert(io.open(path,"wb"));assert(f:write(text));f:close()
assert(config.load_settings(true))
assert(config.get_network_settings().use_ipv6==false,"old config without mode did not default to IPv4")
f=assert(io.open(path,"rb"));assert(f:read("*a")==text,"reading legacy config rewrote it");f:close()
local notifications=config.get_notification_settings()
notifications.use_ipv6=true
assert(config.save_profile("main-1",config.get_profile("main-1"),true,notifications))
assert(config.get_network_settings().use_ipv6==true,"settings Save ignored mode")
assert(config.save_profile("main-2",config.get_profile("main-2"),true))
assert(config.get_network_settings().use_ipv6==true,"older form erased hidden global mode")
notifications.use_ipv6=false
assert(config.save_profile("main-2",config.get_profile("main-2"),true,notifications))
assert(config.get_network_settings().use_ipv6==false,"could not turn IPv6 off again")
print("PASS global IP mode: IPv4 default, legacy non-rewrite, general-only persistence, all-profile activation, Save and hidden-value preservation")
