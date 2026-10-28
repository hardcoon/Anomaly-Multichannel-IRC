local addon = assert(arg[1])
local clock = 1000
local function load_module(name, extra)
    local env = setmetatable(extra or {}, { __index = _G })
    setfenv(assert(loadfile(addon .. "/gamedata/scripts/" .. name .. ".script")), env)()
    return env
end
pf_irc_text_codec = load_module("pf_irc_text_codec")
local input = load_module("pf_irc_input_field", { time_global = function() return clock end })
local text, writes = "", 0
local display = { TextControl = function() return {
    SetText = function(_, value) text, writes = value, writes + 1 end,
    GetText = function() return text end, SetTextColor = function() end
} end }
local editor = input.create()
editor.check_foreground, editor.snapshot_keys = function() return true end, function() return true end
editor:bind("password", "login", display, {}, 512, 28)
editor:set_secret("password", "Password (optional)")
editor:focus("password")
local field = editor.fields.password
assert(text == "|")
local before = writes
for i = 1, 499 do editor:update_caret_blink(field, clock + i) end
assert(writes == before, "idle caret caused per-frame UI writes")
clock = 1500 editor:update_caret_blink(field, clock)
assert(text == "" and editor:get_text("password") == "", "blink changed raw password or restored placeholder")
clock = 2000 editor:update_caret_blink(field, clock)
assert(text == "|")
clock = 2500 editor:update_caret_blink(field, clock)
editor:insert("password", "ab|cd")
assert(text == "*****|" and editor.caret_visible, "typing did not reset the caret or mask")
clock = 3000 editor:update_caret_blink(field, clock)
assert(text == "*****" and editor:get_text("password") == "ab|cd")
local state = setmetatable({}, { __index = function() return 0 end })
editor:process_key(field, { vk = 0x25 }, state)
assert(editor.caret_visible and text == "****|*", "moving the caret did not restart blinking")
editor:blur()
before = writes
editor:update_caret_blink(field, 50000)
assert(writes == before and text == "*****", "inactive field kept animating")
editor:shutdown()
editor:update_caret_blink(field, 90000)
assert(writes == before, "disposed PDA caret accessed a native widget")

-- The chat renderer has its own caret widget. Blinking must neither measure
-- text nor lay out emoji again, and a literal user '|' must remain visible.
local allocated, measures, widget_writes = 0, 0, 0
local function widget()
    allocated = allocated + 1
    return {
        width = 120, height = 32,
        SetAutoDelete = function() end, Enable = function() end, SetFont = function() end,
        SetTextComplexMode = function() end, SetTextAlignment = function() end,
        SetTextOffset = function() end, SetStretchTexture = function() end,
        SetTextureColor = function() end, InitTexture = function() end,
        AttachChild = function() end,
        SetText = function(self, value) self.text = value widget_writes = widget_writes + 1 end,
        SetTextColor = function() end,
        AdjustWidthToText = function(self) self.width = #(self.text or "") * 6 measures = measures + 1 end,
        GetWidth = function(self) return self.width end, GetHeight = function(self) return self.height end,
        SetWndSize = function(self, v) self.width,self.height = v.x,v.y end,
        SetWndPos = function(self, v) self.x,self.y = v.x,v.y end,
        Show = function(self, value) self.shown = value self.show_calls = (self.show_calls or 0) + 1 end
    }
end
local emoji = {
    tokenize = function(value) return { { text = value } } end,
    offsets = function(value)
        local offsets = {} for i = 1, #value + 1 do offsets[i] = i end return offsets, #value
    end
}
local view = load_module("pf_irc_emoji_view", {
    pf_irc_emoji = emoji, CUITextWnd = widget, CUIStatic = widget,
    CGameFont = { alLeft = 0 }, GetARGB = function() return 0 end,
    vector2 = function() return { set = function(self,x,y) self.x,self.y=x,y return self end } end
})
local renderer = view.create(widget(), {}, 14, 14, 20)
renderer:render("abc|def", 120, 0, { single_line = true, caret = 4 })
local caret = assert(renderer.caret_widget)
local user_text = nil
for _, w in ipairs(renderer.texts) do if w ~= caret and (w.text or ""):find("|", 1, true) then user_text = w end end
assert(user_text, "literal pipe was merged into the blinking caret")
local allocated_before, measured_before, written_before = allocated, measures, widget_writes
local viewport = renderer.viewport_start
for i = 1, 20 do renderer:set_caret_visible(i % 2 == 0) end
assert(allocated == allocated_before and measures == measured_before and widget_writes == written_before,
    "caret animation rebuilt chat text or allocated widgets")
assert(renderer.caret_widget == caret and renderer.viewport_start == viewport and user_text.shown,
    "blink moved the viewport or hid actual user text")

local chat = input.create()
chat.check_foreground, chat.snapshot_keys = function() return true end, function() return true end
chat:bind("chat", "chat", display, {}, 512, 28)
local renders, toggles = 0, 0
chat:set_renderer("chat", function() renders = renders + 1 end, function() toggles = toggles + 1 end)
clock = 10000 chat:focus("chat")
local rendered_before, toggled_before = renders, toggles
for i = 1, 1000 do chat:update_caret_blink(chat.fields.chat, clock + i) end
assert(renders == rendered_before and toggles == toggled_before + 2,
    "chat blink did not stay at two cheap visibility updates per second")
chat:update_caret_blink(chat.fields.chat, 600000)
assert(renders == rendered_before, "long pause caused text layout or catch-up loop")
print("PASS caret: 500ms, reset on input/navigation, masks/raw pipes, no inactive writes, no chat layout/allocations/viewport changes")

local file = assert(io.open(addon .. "/gamedata/scripts/pf_irc_chat_pda.script", "rb"))
local source = file:read("*a") file:close()
local persisted, releases, scope = 0, 0, "login"
local env = setmetatable({ pf_irc_chat_tab = {}, pf_irc_chat = {
    set_auto_login = function() persisted = persisted + 1 return true end
}, GetARGB = function(_, r) return r end }, { __index = _G })
for _, name in ipairs({ "ToggleAutoLoginFromLabel", "ToggleRememberPasswordFromLabel",
    "SaveAutoLoginPreference", "UpdateLoginOptionHover" }) do
    local first = assert(source:find("function pf_irc_chat_tab:" .. name .. "(", 1, true))
    local last = source:find("\nfunction ", first + 1, true) or (#source + 1)
    setfenv(assert(loadstring(source:sub(first, last - 1))), env)()
end
local function check()
    return { value = false, over = false, GetCheck = function(self) return self.value end,
        SetCheck = function(self, value) self.value = value end,
        IsEnabled = function() return true end,
        IsCursorOverWindow = function(self) return self.over end }
end
local tab = setmetatable({ auto_login = check(), remember_password = check(), last_input_scope = "login" },
    { __index = env.pf_irc_chat_tab })
function tab:InputScope() return scope end
function tab:ReleaseInlineInput() releases = releases + 1 end
tab:ToggleAutoLoginFromLabel()
assert(tab.auto_login:GetCheck() and persisted == 1 and releases == 1)
tab:ToggleRememberPasswordFromLabel()
assert(tab.remember_password:GetCheck() and persisted == 1 and releases == 2,
    "Remember caption performed a vault/settings write")
scope = "settings" tab:ToggleAutoLoginFromLabel() tab:ToggleRememberPasswordFromLabel()
assert(persisted == 1 and releases == 2, "hidden login caption accepted a click")
local color_writes = 0
local label = { SetTextColor = function(self, value) self.color=value color_writes=color_writes+1 end }
local hitbox = { over=false, IsCursorOverWindow=function(self) return self.over end }
tab.login_option_rows = { { check=tab.remember_password, label=label, hitbox=hitbox } }
tab:UpdateLoginOptionHover()
assert(label.color == 185)
hitbox.over=true tab:UpdateLoginOptionHover()
assert(label.color == 210)
local colors_before=color_writes
for _=1,1000 do tab:UpdateLoginOptionHover() end
assert(color_writes == colors_before, "unchanged hover rewrote text color each frame")
hitbox.over=false tab.remember_password.over=true tab:UpdateLoginOptionHover()
assert(label.color == 210)
tab.last_input_scope="settings" tab:UpdateLoginOptionHover()
assert(label.color == 185)
print("PASS login captions: one toggle, auto-login persistence, deferred Remember, hidden-page isolation, subtle cached hover")
