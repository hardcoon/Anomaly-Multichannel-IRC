local addon = assert(arg[1])
local function load_module(name, extra)
    local env = setmetatable(extra or {}, { __index = _G })
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    return env
end
GetARGB = function(a,r,g,b) return r*65536+g*256+b end
pf_irc_text_codec = load_module("pf_irc_text_codec")
local profile = { address="irc.fixture.test", port=6697, tls=true, encoding="utf-8" }
local profile_name = "main-1"
pf_irc_chat_config = { get_active_profile=function() return profile,profile_name end, get_network_settings=function() return {use_ipv6=false} end }
getFS = function() return { update_path=function(_,alias,path)
    assert(alias=="$game_config$") return addon .. "/gamedata/configs/" .. path
end } end
local writes,starts,started = {},0,false
pf_irc_chat_transport = { start=function(background) assert(background==true) starts=starts+1 started=true return true end,
    send=function(fields) writes[#writes+1]=fields return true end, is_started=function() return started end }
pf_irc_chat_registration = load_module("pf_irc_chat_registration")
local registration=pf_irc_chat_registration
assert(registration.options().enabled and registration.options().delay==60)
assert(registration.options().web_enabled and registration.options().url=="https://webchat.hybridirc.com/")
for _, name in ipairs({"main-1", "main-2", "main-3-wss"}) do
    profile_name = name
    assert(registration.options().enabled and registration.options().service == "NickServ",
        "registration mapping missing for " .. name)
end
profile_name = "main-1"
registration.open("Explorer")
assert(starts==0 and registration.is_open(), "opening registration contacted the server before Check")
registration.check("Explorer")
assert(writes[1][1]=="REGISTRATION_CHECK" and #writes[1]==10 and writes[1][10]=="false")
assert(writes[1][3]==profile.address and writes[1][4]=="6697" and writes[1][5]=="true", "duplicated/hardcoded server settings")
registration.handle_event({"REGISTRATION_STATE","active","main-1","details","Explorer","true","true","60","60","","true","reg_nickname_available","1"})

local function widget()
    local value={shown=true,enabled=true,text="",checked=false}
    function value:Show(v) self.shown=v end
    function value:IsShown() return self.shown end
    function value:Enable(v) self.enabled=v end
    function value:IsEnabled() return self.enabled end
    function value:SetText(v) self.text=v end
    function value:GetText() return self.text end
    function value:TextControl() return self end
    function value:SetTextColor(v) self.color=v end
    function value:SetCheck(v) self.checked=v end
    function value:GetCheck() return self.checked end
    return value
end
local xml=setmetatable({}, {__index=function() return function() return widget() end end})
local editor=load_module("pf_irc_input_field").create()
editor.check_foreground=function() return true end
editor.snapshot_keys=function() return true end
editor:bind("login","login",widget(),widget(),30,24)
editor:bind("login_password","login",widget(),widget(),512,22)
editor:set_secret("login_password","")
local owner={ input_fields=editor, login=widget(), settings_button=widget(), callbacks={}, credential_password_revision=0 }
function owner:Register() end
function owner:AddCallback(id,event,callback,target) self.callbacks[id]={callback=callback,target=target} end
function owner:ReleaseInlineInput() self.input_fields:blur() end
function owner:SetLanguage() end
ui_events={BUTTON_CLICKED=1}
pf_irc_localization={translate=function(id) return id=="pf_irc_reg_service_reply" and "Service: %s" or id end,
    language=function() return "en" end}
pf_irc_chat={ cancel_login_credentials=function() end, authorize=function() return true end }
local browser_calls=0
pf_irc_external_link={open=function(url) browser_calls=browser_calls+1 assert(url==registration.options().url) return true end}
local view=load_module("pf_irc_registration_view").create(owner,xml)
view:pulse()
assert(view:is_shown() and view.page==2)
assert(view.connection.color==GetARGB(255,120,180,100), "connected registration status is not green")
assert(not view.email_enabled and not view.paste_email:IsEnabled())
assert(editor.fields.reg_email.enabled==false)
assert(not editor:focus_from_click("reg_email"), "locked email can be focused")
assert(not editor:paste("reg_email"), "locked Paste tried to access the clipboard")
assert(not editor:insert("reg_email","player@example.com"), "locked email accepted programmatic typing/paste")
assert(editor:get_text("reg_email")=="", "locked email was changed")
assert(not view.next_button:IsEnabled(), "registration enabled before timer")
assert(view.wait.text=="pf_irc_reg_wait_minute", "default timer did not explain the minute wait")
assert(not owner.login:IsEnabled(), "login controls remain clickable behind modal")
assert(not owner.callbacks.registration_window_page_2_eye and not owner.callbacks.registration_window_page_2_eye_hide)
local password_example="ExamplePassword42"
editor:set_text("reg_password",password_example)
assert(editor:focus_from_click("reg_password"))
assert(not editor.fields.reg_password.secret and view.fields.reg_password.display:GetText():find(password_example,1,true),
    "registration password is still masked")
editor:blur()
view:pulse()
assert(view.fields.reg_password.display:GetText()==password_example and editor:get_text("reg_password")==password_example,
    "leaving registration password hid or changed it")
editor:set_text("login_password",password_example)
assert(editor.fields.login_password.secret and not editor.fields.login_password.revealed)
assert(not editor.fields.login_password.display:GetText():find(password_example,1,true), "sign-in password masking changed")
editor:set_text("login_password","")
registration.handle_event({"REGISTRATION_STATE","active","main-1","details","Explorer","true","true","0","60","","true","reg_nickname_available","2"})
view:pulse()
assert(view.email_enabled and view.paste_email:IsEnabled() and view.next_button:IsEnabled())
assert(editor:insert_from_click("reg_email","player@example.com"))
assert(editor:get_text("reg_email")=="player@example.com")
registration.handle_event({"REGISTRATION_STATE","active","main-1","details","Explorer","true","true","20","60","","true","reg_wait_required","3"})
view:pulse()
assert(not editor:is_active() and editor:get_text("reg_email")=="player@example.com", "re-lock lost email draft or kept keyboard capture")
registration.handle_event({"REGISTRATION_STATE","active","main-1","nickname","Explorer","true","true","19","60","","true","reg_nickname_available","4"})
view:pulse()
editor:set_text("reg_nick","EditedDraft")
editor.fields.reg_nick.user_revision=1
view:pulse()
registration.handle_event({"REGISTRATION_STATE","active","main-1","nickname","Explorer","true","true","18","60","","true","reg_nickname_available","5"})
view:pulse()
assert(editor:get_text("reg_nick")=="EditedDraft", "timer overwrote nickname draft")
assert(not view.next_button:IsEnabled(), "changed nickname inherited old availability")
view:open_web() assert(browser_calls==1)
view:close()
assert(not registration.is_open() and not view:is_shown() and owner.login:IsEnabled())
assert(owner.credential_due and owner.credential_due>0, "closing wizard lost pending saved-login lookup")
registration.open("Explorer") view:pulse()
registration.handle_event({"REGISTRATION_STATE","active","main-1","confirmation","Explorer","true","true","0","60","player@example.com","false","reg_email_sent","6"})
view:pulse()
assert(view.page==3 and editor:get_text("reg_password")=="")
local full_command="/msg NickServ VERIFY REGISTER Explorer LONG_VERIFICATION_EXAMPLE_TOKEN_1234567890"
editor:set_text("reg_command",full_command)
assert(editor:focus_from_click("reg_command"))
view:next()
assert(#writes[#writes]==2 and writes[#writes][1]=="REGISTRATION_CONFIRM" and writes[#writes][2]==full_command,
    "email command was truncated or acquired an extra IPC field")
registration.confirm("  " .. full_command .. "  ")
assert(#writes[#writes]==2 and writes[#writes][2]==full_command, "trimming leaked its replacement count into IPC")
assert(browser_calls==1, "ordinary registration opened a browser")
registration.handle_event({"REGISTRATION_STATE","active","main-1","confirmation","Explorer","true","true","0","60","player@example.com","false","reg_reply_unrecognized","7","Example service rejection"})
view:pulse()
assert(view.status:GetText():find("Example service rejection",1,true), "unknown service reply was hidden behind timeout")
print("PASS registration UI: active-profile server reuse; no connection before Check; locked email typing/focus/Paste; configurable timer; draft preservation; modal isolation; command confirmation and fallback link")
