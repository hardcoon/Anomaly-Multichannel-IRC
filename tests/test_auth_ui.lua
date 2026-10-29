local addon = assert(arg[1])
local function load_module(name, extra)
    local env = setmetatable(extra or {}, { __index = _G })
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    return env
end
pf_irc_text_codec = load_module("pf_irc_text_codec")
GetARGB = function() return 0 end
local input = load_module("pf_irc_input_field")
local shown, color = "", 0
local display = { TextControl = function() return {
    SetText = function(_, value) shown = value end,
    GetText = function() return shown end,
    SetTextColor = function(_, value) color = value end
} end }
local editor = input.create()
editor.check_foreground = function() return true end
editor.snapshot_keys = function() return true end
editor:bind("password", "login", display, {}, 512, 28)
editor:set_secret("password", "Password (optional)")
assert(shown == "Password (optional)")
editor:focus("password")
assert(shown == "|" and editor:get_text("password") == "", "empty focused password must hide placeholder and show a caret")
editor:blur()
assert(shown == "Password (optional)" and editor:get_text("password") == "", "empty blurred password must restore only its placeholder")
local password = "Test % Example"
editor:set_text("password", password)
assert(shown == string.rep("*", #password), "password mask must use visible ASCII asterisks")
assert(not shown:find(password, 1, true), "password exposed by masked display")
assert(editor:get_text("password") == password)
editor:focus("password")
assert(editor:get_text("password") == password, "focus read the placeholder/mask as raw input")
editor:show_secret("password", true)
assert(shown:find(password, 1, true), "eye did not reveal password")
editor:blur()
assert(not shown:find(password, 1, true), "blur did not remask password")
editor:focus("password")
assert(editor:get_text("password") == password, "refocus corrupted password")
editor:cancel("password")
assert(editor:get_text("password") == password, "cancel corrupted password")
editor:set_text("password", "")
assert(shown == "Password (optional)")
editor:set_text("password", password)
editor:focus("password")
local key_state = setmetatable({ [0x11] = 128 }, { __index = function() return 0 end })
editor:process_key(editor.fields.password, { vk = 0x41 }, key_state)
key_state[0x11] = 0
local before_clear = editor.fields.password.user_revision
editor:process_key(editor.fields.password, { vk = 0x08 }, key_state)
assert(editor:get_text("password") == "" and shown == "|", "Ctrl+A/Backspace must leave an empty focused field with a caret")
assert(editor.fields.password.user_revision > before_clear, "manual clearing must invalidate late autofill")
editor:blur()
assert(shown == "Password (optional)", "blur after clearing must restore the placeholder")
editor:shutdown()
assert(editor:get_text("password") == "")

pf_irc_localization_data = load_module("pf_irc_localization_data")
local settings = { ui_language = "ru" }
pf_irc_chat_config = {
    load_settings = function() return settings end,
    set_ui_language = function(value) settings.ui_language = value return true end
}
game = { translate_string = function(id) return id end }
local locale = load_module("pf_irc_localization")
assert(locale.language() == "ru")
assert(locale.translate("pf_irc_password_optional") == pf_irc_text_codec.to_ui("Пароль не обязателен"))
assert(locale.set_language("en"))
assert(locale.translate("pf_irc_password_optional") == "Password (optional)")
assert(not locale.set_language("de"))
for id in pairs(pf_irc_localization_data.translations.ru) do
    assert(pf_irc_localization_data.translations.en[id], "missing EN: " .. id)
end
local current, hint = "", ""
local widget = { SetText = function(_, text) current = text end,
    SetHintText = function(_, text) hint = text end }
local source = { InitTextWnd = function() return widget end }
local xml = locale.wrap_xml(source)
xml:InitTextWnd("login:hint", {})
assert(current == "Login")
locale.set_language("ru")
xml:refresh_language()
assert(current == pf_irc_text_codec.to_ui("Логин"), "static labels not updated")
print("PASS auth UI: optional placeholder, mask/eye/remask, raw-value ownership, focus/cancel, RU/EN completeness and live XML labels")

-- Exercise the actual PDA autofill and submit methods with delayed replies.
local script_file = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb"))
local pda_source = script_file:read("*a") script_file:close()
local pending_reply, requests, submitted, clock = nil, 0, nil, 1000
local auth_api = {
    take_login_credentials = function() local value = pending_reply pending_reply = nil return value end,
    cancel_login_credentials = function() pending_reply = nil end,
    request_login_credentials = function() requests = requests + 1 return "new" end,
    authorize = function(nick, value, remember) submitted = { nick, value, remember } return true end
}
local methods_env = setmetatable({ pf_irc_chat_tab = {}, pf_irc_chat = auth_api,
    pf_irc_chat_registration = { options = function() return { enabled = true } end },
    time_global = function() return clock end, translated = function(id) return id end }, { __index = _G })
for _, name in ipairs({ "PollLoginCredentials", "Authorize", "Refresh", "SyncLoginFromProfile", "Disconnect" }) do
    local first = assert(pda_source:find("function pf_irc_chat_tab:" .. name .. "(", 1, true))
    local last = pda_source:find("\nfunction ", first + 1, true) or (#pda_source + 1)
    setfenv(assert(loadstring(pda_source:sub(first, last - 1))), methods_env)()
end
local values = { login = "Tester", login_password = "" }
local field = { user_revision = 1 }
local tab = setmetatable({ credential_nick = "Tester", credential_pending = "late",
    credential_due = 0, credential_password_revision = 0 }, { __index = methods_env.pf_irc_chat_tab })
tab.input_fields = { fields = { login_password = field },
    get_text = function(_, name) return values[name] end,
    set_text = function(_, name, value) values[name] = value end }
local remember_checked = false
tab.remember_password = { SetCheck = function(_, value) remember_checked = value end,
    GetCheck = function() return remember_checked end }
tab.login_result = { SetText = function() end, SetTextColor = function() end }
function tab:RefreshPasswordEye() end
pending_reply = { password = "Late stored password", error = "" }
tab:PollLoginCredentials()
assert(values.login_password == "", "delayed autofill restored a manually cleared password")
field.user_revision, tab.credential_pending = 0, "fresh"
pending_reply = { password = "Fresh stored password", error = "" }
tab:PollLoginCredentials()
assert(values.login_password == "Fresh stored password", "untouched field did not load saved password")
values.login, values.login_password = "Other", ""
tab:PollLoginCredentials()
field.user_revision = field.user_revision + 1
clock = clock + 700
tab:PollLoginCredentials()
assert(requests == 0, "debounced lookup ignored manual clearing")
tab.credential_pending, tab.credential_due = "cancel", 2000
tab:Authorize()
assert(submitted[2] == "" and submitted[3] == false and tab.credential_pending == nil and tab.credential_due == 0,
    "empty manual submit reused stored credentials or retained pending autofill")
print("PASS auth UI regression: Ctrl+A/Backspace, asterisk mask, delayed autofill after clearing, pristine autofill, empty submit")

-- Correcting a nickname must not erase a manually typed password.
values.login, values.login_password = "CorrectedLogin", "Manual retry password"
field.user_revision = field.user_revision + 1
tab:PollLoginCredentials()
assert(values.login_password == "Manual retry password", "nickname correction erased the manual password")

-- A vault value from another account must still be invalidated.
tab.password_autofill_nick, tab.password_autofill_revision = "CorrectedLogin", field.user_revision
values.login, values.login_password = "DifferentAccount", "Untouched old cached password"
tab:PollLoginCredentials()
assert(values.login_password == "", "password from another account's vault was retained")

-- Preserve the draft through an optimistic chat-page snapshot and SASL error.
local state = { revision = 1, chat_open = false, ready = false, authorized = false }
methods_env.pf_irc_chat.get_state = function() return state end
methods_env.STATUS_TEXT = { starting = "starting" }
methods_env.error_text = function(code) return code end
local function window() return { Show = function() end, Enable = function() end, IsShown = function() return false end } end
tab.settings = window()
tab.chat, tab.login, tab.authorize_button, tab.registration_button = window(), window(), window(), window()
tab.language_ru, tab.language_en, tab.language_slash = window(), window(), window()
tab.language_ru_hitbox, tab.language_en_hitbox = window(), window()
tab.password_input = {}
function tab:RefreshChat() end
function tab:ReleaseInlineInput() end
function tab:HideQuickChannel() end
function tab:HideUserActions() end
values.login_password = "Keep on failed sign-in"
tab:Refresh(true)
state = { revision = 2, chat_open = true, ready = false, authorized = true, status = "starting" }
tab:Refresh(true)
assert(values.login_password == "Keep on failed sign-in", "pending RESUME cleared the password")
state = { revision = 3, chat_open = false, ready = false, authorized = false, last_error_code = "sasl_failed" }
tab:Refresh(true)
assert(values.login_password == "Keep on failed sign-in", "SASL failure cleared the password")
state = { revision = 4, chat_open = true, ready = true, authorized = true }
methods_env.pf_irc_chat.request_user_sync = function() end
tab:Refresh(true)
assert(values.login_password == "", "confirmed successful join retained the login widget secret")
print("PASS password draft: nickname correction and failed/pending login preserve manual input; old-account cache and confirmed join clear it")

-- After Disconnect the old helper may still be closing its pipe. The first
-- vault lookup can fail transiently; returning to login must retry and restore
-- both the stored password and its checkbox without signing in automatically.
auth_api.get_active_profile = function() return { nick = "SavedLogin" } end
auth_api.get_auto_login = function() return false end
auth_api.disconnect = function() state = { revision = 5, chat_open = false, authorized = false } return true end
tab.auto_login = { SetCheck = function() end }
function tab:CancelPdaConfirmation() end
function tab:HideCommandMenu() end
local lookup_attempts = 0
auth_api.request_login_credentials = function()
    lookup_attempts = lookup_attempts + 1
    return lookup_attempts > 1 and "after-shutdown" or nil
end
submitted = nil
tab:Disconnect()
for _ = 1, 6 do clock = clock + 500 tab:PollLoginCredentials() end
assert(lookup_attempts >= 2 and tab.credential_pending,
    "disconnect lost saved password after the helper's first transient lookup failure")
pending_reply = { password = "Stored after disconnect", error = "" }
tab:PollLoginCredentials()
assert(values.login_password == "Stored after disconnect" and remember_checked,
    "disconnect failed to restore the password and Remember password checkbox")
assert(submitted == nil, "loading saved credentials unexpectedly signed in")

-- Clearing the field while a retry is scheduled must suppress that retry.
lookup_attempts = 0
tab:Disconnect()
field.user_revision = field.user_revision + 1
local requests_before_clear = lookup_attempts
for _ = 1, 10 do clock = clock + 500 tab:PollLoginCredentials() end
assert(lookup_attempts == requests_before_clear and values.login_password == "",
    "lookup retry ignored manual password clearing")

-- A slow reply must time out and retry rather than leaving the form empty
-- forever.
auth_api.request_login_credentials = function()
    lookup_attempts = lookup_attempts + 1 return "slow-" .. tostring(lookup_attempts)
end
tab:Disconnect()
local requests_before_timeout = lookup_attempts
for _ = 1, 14 do clock = clock + 500 tab:PollLoginCredentials() end
assert(lookup_attempts > requests_before_timeout and tab.credential_pending,
    "credential reply timeout did not schedule another lookup")
pending_reply = { password = "Stored after timeout", error = "" }
tab:PollLoginCredentials()
assert(values.login_password == "Stored after timeout" and remember_checked,
    "retried credential reply was not applied")
lookup_attempts = 0
auth_api.request_login_credentials = function() lookup_attempts = lookup_attempts + 1 return nil end
tab:Disconnect()
for _ = 1, 50 do clock = clock + 500 tab:PollLoginCredentials() end
assert(lookup_attempts == 3 and not tab.credential_pending and tab.credential_due == 0,
    "unavailable credential storage caused an unbounded helper retry loop")
print("PASS disconnect autofill: helper shutdown retry, stored password/checkbox restore, manual-clear cancellation, reply timeout, bounded retries")

-- Clicking Sign in while a pristine field is still loading must not cancel
-- the lookup and downgrade an account login into a guest session.
local signins, result_text = 0, ""
auth_api.authorize = function(nick, value, remember)
    signins=signins+1 submitted={nick,value,remember} return true
end
tab.login_result.SetText=function(_,value) result_text=value end
local function begin_pending_login()
    values.login,values.login_password="SavedLogin",""
    field.user_revision=100
    tab.credential_nick,tab.credential_pending="SavedLogin","pending-submit"
    tab.credential_due,tab.credential_password_revision=0,100
    tab.credential_deadline,tab.credential_attempts=clock+5000,1
    tab.credential_submit=nil
    remember_checked=false submitted=nil pending_reply=nil result_text=""
end
begin_pending_login()
local before_signins=signins
tab:Authorize() tab:Authorize()
assert(signins==before_signins and tab.credential_pending=="pending-submit" and tab.credential_submit,
    "early Sign in cancelled autofill or connected without the saved password")
assert(result_text=="pf_irc_loading_password")
pending_reply={password="Loaded account password",error=""}
tab:PollLoginCredentials()
assert(signins==before_signins+1 and submitted[2]=="Loaded account password" and submitted[3]==true,
    "deferred Sign in did not use the saved secret exactly once")

begin_pending_login() before_signins=signins
tab:Authorize()
pending_reply={password="",error=""}
tab:PollLoginCredentials()
assert(signins==before_signins+1 and submitted[2]=="", "confirmed missing password blocked a guest login")

begin_pending_login() before_signins=signins
tab:Authorize()
field.user_revision=101 -- explicit manual clearing cancels the deferred sign-in
pending_reply={password="Do not restore after clearing",error=""}
tab:PollLoginCredentials()
assert(signins==before_signins and not tab.credential_submit and values.login_password=="")
tab:Authorize()
assert(signins==before_signins+1 and submitted[2]=="", "explicit empty submit lost guest login")

begin_pending_login() before_signins=signins
tab:Authorize()
pending_reply={password="",error="credentials_unavailable"}
tab:PollLoginCredentials()
assert(signins==before_signins and not tab.credential_submit and result_text=="credentials_unavailable",
    "vault error silently downgraded a pending account sign-in")
begin_pending_login() before_signins=signins
tab:Authorize()
tab.credential_pending,tab.credential_due=nil,0
tab:PollLoginCredentials()
assert(signins==before_signins and not tab.credential_submit, "exhausted lookup signed in as guest")
print("PASS early Sign in: waits for saved password, one submit, confirmed guest, manual-clear cancel, vault-error/timeout without downgrade")
