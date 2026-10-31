local addon = assert(arg[1], "addon path is required")
local appdata = assert(arg[2], "isolated appdata path is required")
local muted_path = appdata .. "/pf_irc_chat_multichannel/muted.ltx"
local id1 = "install:00000000-0000-4000-8000-000000000001"
local id2 = "account:example:echo"
local id3 = "nick:offline-user"
local id4 = "nick:unknown"
local file = assert(io.open(muted_path, "wb"))
assert(file:write("[muted]\r\n" .. id1 .. " = Echo\r\n" .. id2 ..
    " = Echo\r\n" .. id3 .. " = OfflineUser\r\n" .. id4 .. " = \r\n"))
file:close()
package.preload.lfs = function()
    return { attributes = function() return "directory" end, mkdir = function() return true end }
end
local blocked = false
local fs = { update_path = function(_, alias, path)
    if alias == "$app_data_root$" then return appdata .. "/" end
    if alias == "$game_config$" then return addon .. "/gamedata/configs/" .. path end
    error("unexpected alias")
end }
local function config_module()
    local test_io = setmetatable({open = function(path, mode)
        if blocked and mode == "wb" and path:match("muted%.ltx%.tmp$") then return nil, "test denial" end
        return io.open(path, mode)
    end}, {__index=io})
    local env = setmetatable({io=test_io,getFS=function() return fs end}, {__index=_G})
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/pf_irc_chat_config.script")),env)()
    return env
end
local config = config_module()
assert(#config.list_muted() == 4 and config.is_muted(id1) and config.is_muted(id2))
assert(config.get_muted_revision() == 0)
local revision = config.get_muted_revision()
blocked = true
assert(not config.unmute(id1))
assert(config.is_muted(id1) and config.get_muted_revision() == revision,
    "failed persistence changed live mute state")
assert(not config.mute("nick:failed", "Failed"))
assert(not config.is_muted("nick:failed") and config.get_muted_revision() == revision,
    "failed mute remained in the live cache")
blocked = false
local function source(name)
    local handle = assert(io.open(addon .. "/gamedata/scripts/" .. name .. ".script", "rb"))
    local text = handle:read("*a") handle:close() return text
end
local runtime = {channels={test={users={one={identity=id1,muted=true},two={identity=id2,muted=true}}}}}
local runtime_source = source("pf_irc_chat")
local function unmute_method()
    local first = assert(runtime_source:find("function unmute(",1,true))
    local last = assert(runtime_source:find("\nfunction ",first+1,true))
    local env = setmetatable({pf_irc_chat_config=config,runtime=runtime,
        trim=function(value) return tostring(value or ""):match("^%s*(.-)%s*$") end,
        touch=function() runtime.revision=(runtime.revision or 0)+1 end}, {__index=_G})
    setfenv(assert(loadstring(runtime_source:sub(first,last-1))),env)()
    return env.unmute
end
local text_source = source("pf_irc_localization_data")
local translations = {}
setfenv(assert(loadstring(text_source)),translations)()
local language = "ru"
local window = function()
    return {shown=true,enabled=true,SetText=function(self,value) self.text=value end,
        SetTextColor=function(self,value) self.color=value end,SetEllipsis=function() end,
        Show=function(self,value) self.shown=value end,Enable=function(self,value) self.enabled=value end,
        IsShown=function(self) return self.shown end,SetAutoDelete=function() end}
end
local row_methods = {}
local env = setmetatable({pf_irc_chat_tab={},pf_irc_blacklist_row=row_methods,
    pf_irc_chat_config=config,pf_irc_chat={unmute=unmute_method()},
    pf_irc_localization={language=function() return language end},
    pf_irc_text_codec={to_ui=function(value) return value end},ui_events={BUTTON_CLICKED=1},
    translated=function(id) return assert(translations.translations[language][id],id) end,
    ui_trace=function() end,GetARGB=function() return 1 end,super=function() end}, {__index=_G})
local ui_source = source("pf_irc_chat_pda")
local function method(owner,name)
    local first = assert(ui_source:find("function " .. owner .. ":" .. name .. "(",1,true),name)
    local last = ui_source:find("\nfunction ",first+1,true) or (#ui_source+1)
    last = math.min(last,ui_source:find("\nclass ",first+1,true) or last)
    setfenv(assert(loadstring(ui_source:sub(first,last-1))),env)()
end
for _,name in ipairs({"__init","Restore"}) do method("pf_irc_blacklist_row",name) end
for _,name in ipairs({"RefreshBlacklist","UnmuteBlacklistEntry","SetSettingsWindows",
    "ShowSettingsPage","ShowBlacklistSettingsTab"}) do method("pf_irc_chat_tab",name) end
env.pf_irc_chat_tab.RefreshTransportSettings=function() end -- Profile-only controls are covered by test_wss_config.lua.
local xml = {
    InitWindow=function() end, InitFrameLine=function() return window() end,
    InitTextWnd=function() return window() end,
    Init3tButton=function() local w=window() w.TextControl=function(self) return self end return w end
}
env.pf_irc_blacklist_row=function(owner,entry,shared_xml)
    local row=setmetatable(window(),{__index=row_methods})
    row.Register=function() end row.AddCallback=function() end
    row:__init(owner,entry,shared_xml)
    return row
end
local list = window()
list.position=91 list.cleared=0 list.rows={}
function list:GetCurrentScrollPos() return self.position end
function list:SetScrollPos(value) self.position=value end
function list:Clear() self.cleared=self.cleared+1 self.rows={} end
function list:AddWindow(row) self.rows[#self.rows+1]=row end
local tab=setmetatable({settings=window(),settings_tab="blacklist",row_xml=xml,
    blacklist_list=list,blacklist_count=window(),blacklist_empty=window(),blacklist_result=window(),
    settings_save=window(),settings_reset=window(),settings_close=window(),
    settings_labels={},display_checks={},settings_channels={}}, {__index=env.pf_irc_chat_tab})
function tab:ReleaseInlineInput() end
function tab:Refresh() self:RefreshBlacklist(false) end
function tab:SaveSettings() error("unmute must not save or reconnect profiles") end
function tab:HideProfileList() end
function tab:RefreshSettingsDeletionState() end
env.pf_irc_chat_display={fields={}}
local reads=0
local list_muted=config.list_muted
config.list_muted=function() reads=reads+1 return list_muted() end
tab:RefreshBlacklist(true)
assert(#tab.blacklist_rows==4 and list.position==91 and list.shown and not tab.blacklist_empty.shown)
assert(tab.blacklist_rows[1].nick.text==translations.translations.ru.pf_irc_blacklist_unknown,
    "empty saved nickname exposed an identity instead of the localized fallback")
for _=1,1000 do tab:RefreshBlacklist(false) end
assert(list.cleared==1 and reads==1,"ordinary chat updates rebuilt the blacklist or reread its entries")
local restored
for _,row in ipairs(tab.blacklist_rows) do if row.identity==id1 then restored=row end end
assert(restored)
restored:Restore()
assert(#tab.blacklist_rows==3 and not config.is_muted(id1) and config.is_muted(id2),
    "restoring one identity unmuted a different user with the same nickname")
assert(not runtime.channels.test.users.one.muted and runtime.channels.test.users.two.muted)
assert(config_module().is_muted(id2) and not config_module().is_muted(id1),"unmute did not survive a new config instance")
local disk=assert(io.open(muted_path,"rb")) local before=disk:read("*a") disk:close()
local previous_rows=tab.blacklist_rows
blocked=true tab:UnmuteBlacklistEntry(id2,"Echo") blocked=false
assert(config.is_muted(id2) and runtime.channels.test.users.two.muted and tab.blacklist_rows==previous_rows)
disk=assert(io.open(muted_path,"rb")) assert(disk:read("*a")==before) disk:close()
language="en" tab:RefreshBlacklist(false)
assert(tab.blacklist_count.text=="Total: 3")
tab:UnmuteBlacklistEntry(id3,"OfflineUser")
assert(not config.is_muted(id3) and tab.blacklist_result.text=="Messages from OfflineUser are visible again.")
tab:UnmuteBlacklistEntry(id2,"Echo") tab:UnmuteBlacklistEntry(id4,"")
assert(#tab.blacklist_rows==0 and tab.blacklist_empty.shown and not list.shown and not list.enabled)
assert(#config_module().list_muted()==0,"empty blacklist was not persisted")
assert(config.mute(id3,"OfflineUser"))
tab:RefreshBlacklist(false)
assert(#tab.blacklist_rows==1 and list.shown and not tab.blacklist_empty.shown,"a new mute did not appear")
tab.settings_tab="display"
tab:UnmuteBlacklistEntry(id3,"OfflineUser")
assert(config.is_muted(id3),"hidden stale button changed a mute")
tab:ShowBlacklistSettingsTab()
assert(tab.settings_tab=="blacklist" and tab.settings_save.shown and tab.settings_reset.shown and tab.settings_close.shown,
    "blacklist navigation changed the shared footer buttons")
tab.settings.shown=false
tab:UnmuteBlacklistEntry(id3,"OfflineUser")
assert(config.is_muted(id3),"closed settings accepted a stale restore click")
print("PASS blacklist: existing muted.ltx, offline users, identity-safe duplicate nicks, immediate persistence/reload, rollback on denied writes, no profile save/reconnect, empty/RU/EN states and 1000 revisions without row rebuild")
