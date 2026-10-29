local addon=assert(arg[1])
local ffi=require("ffi")
local launches,loads,last_url=0,0,nil
local result_code=33
local expected="https://webchat.hybridirc.com/"
local shell={ShellExecuteW=function(owner,verb,file,parameters,directory,show)
    assert(owner==nil and verb==nil and parameters==nil and directory==nil and show==1,
        "web link became a shell command or command-line parameters")
    if expected then
        for i=1,#expected do assert(file[i-1]==expected:byte(i), "URL was not passed literally") end
        assert(file[#expected]==0, "URL lacks its UTF-16 terminator")
    else
        local prefix="https://example.invalid/"
        assert(file[#prefix]==0x042F and file[#prefix+1]==0, "non-ASCII URL was corrupted")
    end
    launches=launches+1
    return ffi.cast("void*",result_code)
end}
local fakeffi=setmetatable({load=function(name)
    loads=loads+1
    return name=="shell32" and shell or ffi.load(name)
end},{__index=ffi})
local link=setmetatable({require=function() return fakeffi end},{__index=_G})
setfenv(assert(loadfile(addon.."/gamedata/scripts/pf_irc_external_link.script")),link)()
assert(loads==0 and launches==0, "opening the PDA loaded/launched the browser")
for _,url in ipairs({"", "cmd.exe", "file:///C:/test", "javascript:alert(1)",
    "https:///", "https://example.invalid/\r\ncmd", "https://example.invalid/\"",
    "https://example.invalid/a b", "https://example.invalid/\\x"}) do
    assert(not link.open(url), "non-web/control URL accepted")
end
assert(loads==0 and launches==0)
assert(link.open(expected) and launches==1)
expected="https://example.invalid/register?x=1&y=%20"
assert(link.open(expected) and launches==2 and loads==2)
expected=nil
assert(link.open("https://example.invalid/Я") and launches==3)
for _,code in ipairs({0,2,5,31,32}) do
    result_code=code
    assert(not link.open("https://example.invalid/Я"), "browser failure was treated as success")
end
local unavailable=setmetatable({require=function() error("no ffi") end},{__index=_G})
setfenv(assert(loadfile(addon.."/gamedata/scripts/pf_irc_external_link.script")),unavailable)()
assert(not unavailable.open("https://example.invalid/"))
print("PASS browser link: explicit click only, literal HTTP(S), UTF-16, no command arguments, failed/absent browser API")

local f=assert(io.open(addon.."/gamedata/scripts/pf_irc_chat_pda.script","rb"))
local source=f:read("*a") f:close()
local scope,opened,enabled="login",0,true
local env=setmetatable({pf_irc_chat_tab={},pf_irc_chat_registration={options=function() return {enabled=enabled} end}},{__index=_G})
local first=assert(source:find("function pf_irc_chat_tab:OpenRegistration(",1,true))
local last=assert(source:find("\nfunction ",first+1,true))
setfenv(assert(loadstring(source:sub(first,last-1))),env)()
local tab=setmetatable({registration_view={open=function() opened=opened+1 end}},{__index=env.pf_irc_chat_tab})
function tab:InputScope() return scope end
tab:OpenRegistration()
assert(opened==1, "Register link did not open the in-game wizard")
scope="chat" tab:OpenRegistration()
assert(opened==1, "hidden login control opened registration")
scope="login" enabled=false tab:OpenRegistration()
assert(opened==1, "disabled registration was opened")
print("PASS Register action: existing login link opens the wizard; browser remains an explicit fallback; scope/config gates preserved")
