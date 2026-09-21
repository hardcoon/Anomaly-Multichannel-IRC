local root = assert(arg[1], "temporary history root is required")
local known_directories = {}

package.preload.lfs = function()
    local function quote(path)
        return '"' .. tostring(path):gsub('"', '\\"') .. '"'
    end
    return {
        attributes = function(path, field)
            if known_directories[path] then return field == "mode" and "directory" or { mode = "directory" } end
            return nil
        end,
        mkdir = function(path)
            local result = os.execute("mkdir " .. quote(path) .. " >NUL 2>&1")
            if result == 0 or result == true then known_directories[path] = true return true end
            return false
        end,
        dir = function()
            local values, index = { ".", ".." }, 0
            return function() index = index + 1 return values[index] end
        end
    }
end

pf_irc_chat_config = {
    get_history_root = function() return root end
}

dofile("gamedata/scripts/pf_irc_chat_history.script")

local function message(number, text)
    return {
        kind = "chat", nick = "Tester", identity = "install:test",
        text = text or ("message-" .. tostring(number)), own = number % 2 == 0,
        mentioned = number % 7 == 0, time = "12:34", date = "2026-09-21"
    }
end

local function create_log(name, count, payload)
    local entry = assert(ensure_entry("channel", "channel:#" .. name, { nick = "#" .. name }))
    for index = 1, count do assert(append(entry, message(index, payload and payload(index) or nil))) end
    return entry
end

assert(activate("hybridirc"))

for _, count in ipairs({ 20, 21, 100, 1000 }) do
    local entry = create_log("count" .. count, count)
    local latest, page = assert(read_latest(entry, 20))
    assert(#latest == math.min(20, count))
    assert(latest[1].text == "message-" .. tostring(math.max(1, count - 19)))
    assert(latest[#latest].text == "message-" .. tostring(count))
    assert(page.has_older == (count > 20))
    if count > 20 then
        local older, older_page = assert(read_older(entry, page.start_offset, 20))
        assert(#older == math.min(20, count - 20))
        assert(older[#older].text == "message-" .. tostring(count - 20))
        local newer = assert(read_newer(entry, older_page.end_offset, 20))
        assert(#newer == 20)
        assert(newer[1].text == latest[1].text)
    end
end

local special = "UTF-8: Привет 😀 100%\tline one\nline two"
local special_entry = create_log("special", 1, function() return special end)
local special_messages = assert(read_latest(special_entry, 20))
assert(special_messages[1].text == special)

local corrupt_entry = create_log("corrupt", 2)
local corrupt_path = assert(get_log_path(corrupt_entry))
local corrupt_file = assert(io.open(corrupt_path, "ab"))
assert(corrupt_file:write("BROKEN\r\n"))
corrupt_file:close()
assert(append(corrupt_entry, message(3)))
corrupt_file = assert(io.open(corrupt_path, "ab"))
assert(corrupt_file:write("M\tchat\tunfinished"))
corrupt_file:close()
local recovered = assert(read_latest(corrupt_entry, 20))
assert(#recovered == 3 and recovered[3].text == "message-3")
assert(append(corrupt_entry, message(4)))
recovered = assert(read_latest(corrupt_entry, 20))
assert(#recovered == 4 and recovered[4].text == "message-4")

local private_entry = assert(ensure_entry("private", "identity:peer", {
    nick = "Peer", identity = "install:peer", unread = 4
}))
assert(append(private_entry, message(1, "private-only")))
assert(get_log_path(private_entry) ~= get_log_path(special_entry))
assert(read_latest(private_entry, 20)[1].text == "private-only")

local large_payload = string.rep("x", 4090)
local started = os.clock()
local large_entry = create_log("large", 7600, function(index)
    return tostring(index) .. large_payload
end)
local large_file = assert(io.open(get_log_path(large_entry), "rb"))
local large_size = assert(large_file:seek("end"))
large_file:close()
assert(large_size >= 30 * 1024 * 1024)
local large_latest = assert(read_latest(large_entry, 20))
assert(#large_latest == 20)
assert(large_latest[20].text:sub(1, 4) == "7600")
local read_seconds = os.clock() - started

local index_file = assert(io.open(root .. "\\hybridirc\\index.ltx", "rb"))
local index_content = index_file:read("*a")
index_file:close()
assert(not index_content:find("private%-only"))
assert(not index_content:find("message%-1000"))

assert(clear(private_entry))
assert(#assert(read_latest(private_entry, 20)) == 0)
local removed_private_path = get_log_path(private_entry)
assert(remove_entry(private_entry))
assert(io.open(removed_private_path, "rb") == nil)

assert(activate("isolated"))
assert(get_entry("channel", "channel:#count100") == nil)
local isolated_entry = assert(ensure_entry("channel", "channel:#only-here", {
    nick = "#only-here" }))
assert(append(isolated_entry, message(1, "isolated-message")))
assert(activate("hybridirc"))
assert(get_entry("channel", "channel:#only-here") == nil)
assert(get_entry("channel", "channel:#count100") ~= nil)

print(string.format("history paging tests passed; large log %.2f MiB; total %.2fs",
    large_size / 1024 / 1024, read_seconds))
