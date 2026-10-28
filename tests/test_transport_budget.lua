local addon = assert(arg[1], "addon path is required")
local ffi = require("ffi")
ffi.cdef[[
void* __stdcall CreateNamedPipeA(const char*, unsigned long, unsigned long,
    unsigned long, unsigned long, unsigned long, unsigned long, void*);
int __stdcall ConnectNamedPipe(void*, void*);
]]
local env = setmetatable({}, { __index = _G })
setfenv(assert(loadfile(addon .. "/gamedata/scripts/pf_irc_chat_transport.script")), env)()
local function upvalue(fn, name)
    for index = 1, 40 do
        local key, value = debug.getupvalue(fn, index)
        if key == name then return value end
    end
    error("Missing upvalue: " .. name)
end
local state = upvalue(env.poll, "state")
local kernel = ffi.load("kernel32")
local pipe_name = "\\\\.\\pipe\\pf_amc_budget_test_" .. tonumber(kernel.GetCurrentProcessId())
local server = kernel.CreateNamedPipeA(pipe_name, 3, 1, 1, 65536, 65536, 0, nil)
assert(server ~= ffi.cast("void*", -1), "test pipe creation failed")
local client = kernel.CreateFileA(pipe_name, 0xc0000000, 0, nil, 3, 0, nil)
assert(client ~= ffi.cast("void*", -1), "test pipe attachment failed")
kernel.ConnectNamedPipe(server, nil)
state.started, state.pipe, state.read_buffer = true, client, ""
local function send(text)
    local written = ffi.new("PF_IRC_DWORD[1]")
    assert(kernel.WriteFile(server, text, #text, written, nil) ~= 0 and
        tonumber(written[0]) == #text, "test pipe write failed")
end
local ok, failure = pcall(function()
    local lines = {}
    for index = 1, 80 do lines[index] = "TEST\t" .. index .. "\n" end
    send(table.concat(lines))
    local received = 0
    for pass = 1, 10 do
        local events = env.poll(8)
        assert(#events == 8, "buffered lines waited for another pipe write (pass " .. pass .. ")")
        for _, event in ipairs(events) do
            received = received + 1
            assert(event[1] == "TEST" and tonumber(event[2]) == received, "FIFO order changed")
        end
    end
    assert(received == 80 and #env.poll(8) == 0, "events were duplicated")
    send("ONE\t%")
    assert(#env.poll(8) == 0)
    send("32\nTWO\t3\n")
    local events = env.poll(8)
    assert(#events == 2 and events[1][2] == "2" and events[2][2] == "3")
    send("BIG\t" .. string.rep("x", 18000) .. "\n")
    assert(#env.poll(8) == 0 and #state.read_buffer == 16384, "read budget exceeded")
    events = env.poll(8)
    assert(#events == 1 and #events[1][2] == 18000, "fragmented message was lost")
end)
env.stop(false)
kernel.CloseHandle(server)
assert(ok, failure)
print("PASS real Windows pipe: FIFO 80 events/10 polls, max8, buffered drain, fragmented escapes, 16KiB budget")
