local addon, appdata = assert(arg[1]), assert(arg[2])
package.preload.lfs = function() return { attributes=function() return "directory" end, mkdir=function() return true end } end
local function module(name, env)
    env = setmetatable(env or {}, {__index=_G})
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    return env
end
pf_irc_chat_display = module("pf_irc_chat_display")
local fs = {update_path=function(_,alias,path)
    if alias == "$game_config$" then return addon .. "/gamedata/configs/" .. path end
    if alias == "$app_data_root$" then return appdata .. "/" end
    error(alias)
end}
local config = module("pf_irc_chat_config", {getFS=function() return fs end})
local legacy = {address="irc.example.test",port=7000,tls=false,encoding="windows-1251",nick="Tester",
    channels={{name="#test",key="",require_registered_channel=false,required_modes="",store_history=true}}}
assert(config.save_profile("legacy",legacy,true))
local path=appdata .. "/pf_irc_chat_multichannel/profiles.ltx"
local f=assert(io.open(path,"rb")); local text=f:read("*a"); f:close()
text=text:gsub("transport = tcp\r?\n",""):gsub("websocket_path = /\r?\n","")
f=assert(io.open(path,"wb")); assert(f:write(text)); f:close()
assert(config.load_settings(true))
local old=assert(config.get_profile("legacy"))
assert(old.transport=="tcp" and old.websocket_path=="/" and old.port==7000 and not old.tls and old.encoding=="windows-1251")
f=assert(io.open(path,"rb")); assert(f:read("*a")==text,"loading an old config rewrote it"); f:close()
for _,name in ipairs({"main-1","main-2"}) do
    local p=assert(config.get_profile(name))
    assert(p.transport=="tcp" and p.port==6697 and p.tls and p.history_namespace=="hybridirc")
end
old.transport="wss" old.websocket_path="/irc" old.port=7002
assert(config.save_profile("legacy",old,true))
assert(config.load_settings(true))
local wss=assert(config.get_profile("legacy"))
assert(wss.transport=="wss" and wss.websocket_path=="/irc" and wss.tls and wss.port==7002 and wss.channels[1].store_history)
assert(config.save_profile("legacy",legacy,true)) -- An older integration omits the optional fields.
assert(config.get_profile("legacy").transport=="wss" and config.get_profile("legacy").websocket_path=="/irc")
assert(config.set_auto_login(false) and config.set_ui_language("en"))
assert(config.load_settings(true))
assert(config.get_profile("legacy").transport=="wss" and config.get_profile("legacy").websocket_path=="/irc")

local chat_file=assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat.script","rb"))
local chat_source=chat_file:read("*a"); chat_file:close()
local trim=function(value) return tostring(value or ""):match("^%s*(.-)%s*$") end
local validation_start=assert(chat_source:find("local function profile_validation(",1,true))
local validation_end=assert(chat_source:find("\nlocal function same_server_profile",validation_start,true))
local validate=setfenv(assert(loadstring(chat_source:sub(validation_start,validation_end-1).."\nreturn profile_validation")),
    setmetatable({trim=trim,nick_validation=function() return true end},{__index=_G}))()
assert(validate(legacy,true) and validate(wss,true))
local invalid={}; for k,v in pairs(wss) do invalid[k]=v end
invalid.transport="ws"; local ok,code=validate(invalid,true); assert(not ok and code=="transport_invalid")
invalid.transport="wss"
for _,bad in ipairs({"relative","/x?q=1","/x;evil","/x\r\nNICK evil", "/#part"}) do
    invalid.websocket_path=bad; ok,code=validate(invalid,true)
    assert(not ok and code=="websocket_path_invalid")
end
local fields_start=assert(chat_source:find("    local connect_fields = {",1,true))
local fields_end=assert(chat_source:find("    local scope =",fields_start,true))
local function connect_fields(profile)
    return setfenv(assert(loadstring(chat_source:sub(fields_start,fields_end-1).."\nreturn connect_fields")),
        setmetatable({profile=profile,registration_login_pending=false,identity={install_id="test-identity"},pf_irc_chat_config=config}, {__index=_G}))()
end
local tcp_fields,wss_fields=connect_fields(legacy),connect_fields(wss)
assert(#tcp_fields==15 and #wss_fields==15 and tcp_fields[13]=="tcp" and tcp_fields[15]=="false" and wss_fields[13]=="wss" and wss_fields[14]=="/irc" and wss_fields[15]=="false",
    "new transport options changed the legacy IPC shape or channel groups")
local selected=wss
local sent
local registration=module("pf_irc_chat_registration",{getFS=function() return fs end,
    pf_irc_chat_config={get_active_profile=function() return selected,"main-1" end,get_network_settings=config.get_network_settings},
    pf_irc_chat_transport={start=function() return true end, send=function(fields) sent=fields return true end}})
assert(registration.check("Tester") and #sent==10 and sent[8]=="wss" and sent[9]=="/irc" and sent[10]=="false")
selected=legacy
assert(registration.check("Tester") and #sent==10 and sent[8]=="tcp" and sent[10]=="false","registration lost explicit IPv4 policy")

local source=assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script","rb"))
local ui=source:read("*a"); source:close()
local env=setmetatable({pf_irc_chat_tab={}}, {__index=_G})
local function method(name)
    local first=assert(ui:find("function pf_irc_chat_tab:" .. name .. "(",1,true),name)
    local last=ui:find("\nfunction ",first+1,true) or #ui+1
    setfenv(assert(loadstring(ui:sub(first,last-1))),env)()
end
for _,name in ipairs({"FillProfile","ReadProfileForm","RefreshTransportSettings","ToggleSettingsTransport","RefreshIpModeSettings","ToggleSettingsIpMode","ReadNotificationForm","SetSettingsWindows"}) do method(name) end
env.vector2=function() return {set=function(_,x,y) return {x=x,y=y} end} end
env.translated=function(x) return x end
env.ui_trace=function() end
local function widget()
    local w={checked=false,enabled=true,shown=true}
    function w:GetWndPos() return {x=0,y=self.y or 0} end
    function w:SetWndPos(pos) self.y=pos.y end
    function w:TextControl() return self end
    function w:SetText(value) self.text=value end
    function w:SetCheck(value) self.checked=value end
    function w:GetCheck() return self.checked end
    function w:Enable(value) self.enabled=value end
    function w:Show(value) self.shown=value end
    return w
end
local values={}
local tab=setmetatable({settings_tab="connection",settings_result=widget(),tls=widget(),
    transport_button=widget(),ip_mode_button=widget(),websocket_path=widget(),websocket_path_hitbox=widget(),
    display_checks={},public_notify=widget(),public_sound=widget(),private_notify=widget(),private_sound=widget(),
    port=widget(),port_hitbox=widget(),encoding=widget(),encoding_hitbox=widget(),nick=widget(),nick_hitbox=widget(),
    settings_labels={websocket_path_label=widget(),port_label=widget(),tls_label=widget(),encoding_label=widget(),nick_label=widget(),note=widget()},input_fields={
        set_text=function(_,name,value) values[name]=value end,
        get_text=function(_,name) return values[name] end
    }}, {__index=env.pf_irc_chat_tab})
for _,name in ipairs({"ReleaseInlineInput","RefreshSettingsChannelList","FillSettingsChannel","RefreshSensitiveSettings","RefreshSettingsDeletionState","CommitSettingsChannel"}) do tab[name]=function() end end
for _,key in ipairs(pf_irc_chat_display.fields) do tab.display_checks[key]=widget() end
tab:RefreshIpModeSettings()
assert(tab.ip_mode_button.text=="IPv4")
tab:ToggleSettingsIpMode()
assert(tab.ip_mode_button.text=="IPv4 + IPv6")
tab:FillProfile("legacy",legacy)
assert(tab.ip_mode_button.text=="IPv4 + IPv6", "profile switch reset global mode")
assert(tab.transport_button.text=="TCP" and tab.tls.enabled and not tab.tls.checked and not tab.websocket_path.shown)
tab:ToggleSettingsTransport()
assert(tab.transport_button.text=="WSS" and tab.tls.checked and not tab.tls.enabled and tab.websocket_path.shown)
assert(values.settings_port=="7000","transport switch silently changed the existing port")
local name,form=tab:ReadProfileForm()
assert(tab:ReadNotificationForm().use_ipv6==true)
assert(name=="legacy" and form.transport=="wss" and form.websocket_path=="/" and form.tls)
tab:ToggleSettingsTransport()
assert(tab.transport_button.text=="TCP" and not tab.tls.checked and tab.tls.enabled and not tab.websocket_path.shown)
tab:FillProfile("web",wss)
assert(values.settings_websocket_path=="/irc")
tab:FillProfile("tcp",legacy)
assert(values.settings_websocket_path=="/" and tab.settings_transport=="tcp","path leaked from the previous profile")
tab.settings_tab="blacklist"; tab:RefreshTransportSettings()
assert(not tab.websocket_path.shown and not tab.websocket_path_hitbox.enabled and not tab.tls.enabled)
print("PASS WSS config/UI: unchanged old-config load, TCP/TLS/encoding defaults, WSS roundtrip and hidden-field preservation, profile isolation, explicit port, TLS lock and scope visibility")
