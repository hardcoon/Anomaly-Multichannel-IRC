local addon = assert(arg[1])
-- A deliberately slow/unavailable local helper. Any wait in the PDA-facing
-- path fails this test immediately, rather than merely timing out in CI.
local function fixture()
    local control = { clock=0, ready=false, error=2, launches=0, writes={}, closes=0, kills=0 }
    local kernel = {
        GetCurrentProcessId=function() return 1234 end,
        GetTickCount=function() return control.clock end,
        GetLastError=function() return control.error end,
        CreateFileA=function() return control.ready and 202 or -1 end,
        CreateProcessA=function(_,_,_,_,_,_,_,_,_,info)
            control.launches=control.launches+1
            info[0].hProcess,info[0].hThread=101,102
            return 1
        end,
        CloseHandle=function() control.closes=control.closes+1 return 1 end,
        TerminateProcess=function() control.kills=control.kills+1 return 1 end,
        WaitForSingleObject=function(_, ms)
            assert(ms == 0, "render thread waited for the bridge process")
            return control.exited and 0 or 258
        end,
        WaitNamedPipeA=function() error("render thread waited for a pipe") end,
        Sleep=function() error("render thread slept during autofill/F9 attach") end,
        WriteFile=function(_,data,count,written)
            control.writes[#control.writes+1]=data written[0]=count return 1
        end,
        PeekNamedPipe=function(_,_,_,_,available) available[0]=0 return control.pipe_lost and 0 or 1 end
    }
    local ffi = {
        cdef=function() end, load=function() return kernel end,
        cast=function(_, value) return value end, gc=function(value) return value end,
        sizeof=function() return 72 end, copy=function() end,
        new=function(kind)
            if kind:find("STARTUPINFO",1,true) or kind:find("PROCESS_INFORMATION",1,true) then
                return { [0]={} }
            end
            return { [0]=0 }
        end
    }
    local env = setmetatable({ require=function(name) assert(name=="ffi") return ffi end,
        getFS=function() return { update_path=function(_, alias)
            return alias=="$game_data$" and (addon.."/bin/pf_irc_bridge.exe") or "unused-test-path"
        end } end,
        pf_irc_chat_config={get_identity_path=function() return "unused-test-identity" end}
    }, { __index=_G })
    env._G=env
    setfenv(assert(loadfile(addon.."/gamedata/scripts/pf_irc_chat_transport.script")), env)()
    return env,control
end
local transport, c = fixture()
local started,status=transport.start(true)
assert(started and status=="starting" and transport.is_started() and c.launches==1)
assert(transport.send({"CREDENTIALS_LOAD","first","server","6697","Example"}))
assert(transport.send({"CREDENTIALS_LOAD","second","server","6697","Example2"}))
for frame=0,35 do
    c.clock=frame*25
    assert(#transport.poll(8)==0 and #c.writes==0, "slow startup wrote before the pipe existed")
end
assert(transport.start(true) and c.launches==1, "repeated autofill spawned a duplicate helper")
c.clock,c.ready=1000,true
assert(#transport.poll(8)==0 and #c.writes==2)
assert(c.writes[1]:find("\tfirst\t",1,true) and c.writes[2]:find("\tsecond\t",1,true),
    "deferred credential requests lost FIFO ordering")
assert(transport.send({"TEST","ready"}) and #c.writes==3)
transport.stop(false)
assert(not transport.is_started() and c.kills==1)

transport,c=fixture()
assert(transport.start(true))
assert(transport.send({"CREDENTIALS_LOAD","cancelled"}))
transport.stop(false)
c.clock,c.ready=1000,true
assert(#transport.poll(8)==0 and #c.writes==0, "cancelled startup replayed a stale request")

transport,c=fixture()
assert(transport.start(true))
c.clock=5999 assert(#transport.poll(8)==0)
c.clock=6000 local errors=transport.poll(8)
assert(#errors==1 and errors[1][2]=="helper_pipe_timeout" and not transport.is_started() and c.kills==1)
assert(#transport.poll(8)==0, "startup timeout was emitted repeatedly")

transport,c=fixture()
c.clock=4294967000
assert(transport.start(true))
c.clock=500 c.ready=true
assert(#transport.poll(8)==0 and transport.is_started(), "tick wrap broke pending startup")
transport.stop(false)

transport,c=fixture()
assert(transport.start(true))
c.exited=true
assert(transport.poll(8)[1][2]=="helper_start_exited" and not transport.is_started())

for _, error_code in ipairs({231,5,121}) do
    transport,c=fixture() c.error=error_code
    local ok=transport.start(true)
    assert(not ok and c.launches==0, "busy/denied surviving helper was replaced")
    assert(not transport.attach(), "busy F9 attachment unexpectedly succeeded")
end
transport,c=fixture()
c.ready=true
local attached,kind=transport.start(true)
assert(attached and kind=="attached" and c.launches==0, "F9 failed to reuse the process-owned helper")
transport.stop(false)

transport,c=fixture()
assert(transport.start(true))
for i=1,8 do assert(transport.send({"CREDENTIALS_LOAD",tostring(i)})) end
assert(not transport.send({"CREDENTIALS_LOAD","overflow"}), "startup command queue was unbounded")
transport.stop(false)
transport,c=fixture()
assert(transport.start(true))
c.ready = true
assert(#transport.poll(8) == 0 and transport.is_started())
c.pipe_lost = true
assert(#transport.poll(8) == 0 and not transport.is_started())
assert(transport.helper_running() and c.kills == 0, "a dropped pipe killed the IRC session")
c.pipe_lost = false
local reused, recovery = transport.attach()
assert(reused and recovery == "attached" and c.launches == 1)
transport.stop(true)
assert(c.kills == 1 and c.writes[#c.writes]:find("QUIT", 1, true), "manual stop did not close the known helper")
print("PASS startup: slow/failed helper without wait/sleep, FIFO, bounded queue, cancel, timeout, process exit, tick wrap, F9 reuse/no duplicate sessions")
