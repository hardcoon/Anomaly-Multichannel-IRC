local root = assert(arg[1], "temporary history root is required")
PF_IRC_SQLITE_PATH = assert(arg[2], "sqlite3.dll path is required")
local known_directories = {}

package.preload.lfs = function()
    local function quote(path)
        return '"' .. tostring(path):gsub('"', '\\"') .. '"'
    end
    return {
        attributes = function(path, field)
            if known_directories[path] then
                return field == "mode" and "directory" or { mode = "directory" }
            end
            return nil
        end,
        mkdir = function(path)
            local result = os.execute("mkdir " .. quote(path) .. " >NUL 2>&1")
            if result == 0 or result == true then
                known_directories[path] = true
                return true
            end
            return false
        end,
        dir = function(path)
            local values = { ".", ".." }
            local prefix = path .. "\\"
            for candidate in pairs(known_directories) do
                if candidate:sub(1, #prefix) == prefix then
                    local rest = candidate:sub(#prefix + 1)
                    if rest ~= "" and not rest:find("\\", 1, true) then
                        values[#values + 1] = rest
                    end
                end
            end
            local index = 0
            return function()
                index = index + 1
                return values[index]
            end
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

local function create_history(name, count, payload)
    local entry = assert(ensure_entry("channel", "channel:#" .. name, { nick = "#" .. name }))
    for index = 1, count do
        assert(append(entry, message(index, payload and payload(index) or nil)))
    end
    return entry
end

assert(activate("hybridirc"))
assert(get_database_path() == root .. "\\hybridirc\\history.sqlite3")

for _, count in ipairs({ 20, 21, 100, 1000 }) do
    local entry = create_history("count" .. count, count)
    local latest, page = assert(read_latest(entry, 20))
    assert(#latest == math.min(20, count))
    assert(latest[1].text == "message-" .. tostring(math.max(1, count - 19)))
    assert(latest[#latest].text == "message-" .. tostring(count))
    assert(page.has_older == (count > 20))
    if count > 20 then
        local older, older_page = assert(read_older(entry, page.start_offset, 20))
        assert(#older == math.min(20, count - 20))
        assert(older[#older].text == "message-" .. tostring(count - 20))
        local newer, newer_page = assert(read_newer(entry, older_page.end_offset, 20))
        assert(#newer == 20)
        assert(newer[1].text == latest[1].text)
        assert(newer_page.has_newer == false)
    end
end

local special = "UTF-8: Привет 😀 100%\tline one\nline two"
local special_entry = create_history("special", 1, function() return special end)
local special_messages = assert(read_latest(special_entry, 20))
assert(special_messages[1].text == special)
assert(special_messages[1].own == false)

local private_entry = assert(ensure_entry("private", "identity:peer", {
    nick = "Peer", identity = "install:peer", unread = 4
}))
assert(append(private_entry, message(1, "private-only")))
assert(get_log_path(private_entry) == get_log_path(special_entry))
assert(read_latest(private_entry, 20)[1].text == "private-only")

local database_path = assert(get_database_path())
assert(close())
-- F9-style script reload: FFI declarations survive while module locals do not.
dofile("gamedata/scripts/pf_irc_chat_history.script")
assert(activate("hybridirc"))
special_entry = assert(get_entry("channel", "channel:#special"))
private_entry = assert(get_entry("private", "identity:peer"))
assert(read_latest(special_entry, 20)[1].text == special)
assert(read_latest(private_entry, 20)[1].text == "private-only")

local large_payload = string.rep("x", 4090)
local started = os.clock()
local large_entry = create_history("large", 7600, function(index)
    return tostring(index) .. large_payload
end)
assert(close())
local large_file = assert(io.open(database_path, "rb"))
local large_size = assert(large_file:seek("end"))
large_file:close()
assert(large_size >= 30 * 1024 * 1024)
assert(activate("hybridirc"))
large_entry = assert(get_entry("channel", "channel:#large"))
local large_latest = assert(read_latest(large_entry, 20))
assert(#large_latest == 20)
assert(large_latest[20].text:sub(1, 4) == "7600")
local read_seconds = os.clock() - started

assert(io.open(root .. "\\hybridirc\\index.ltx", "rb") == nil)
assert(io.open(root .. "\\hybridirc\\channels\\000001.log", "rb") == nil)

private_entry = assert(get_entry("private", "identity:peer"))
assert(clear(private_entry))
assert(#assert(read_latest(private_entry, 20)) == 0)
assert(remove_entry(private_entry))
assert(get_entry("private", "identity:peer") == nil)
local database_probe = assert(io.open(database_path, "rb"))
database_probe:close()

assert(activate("isolated"))
assert(get_entry("channel", "channel:#count100") == nil)
local isolated_entry = assert(ensure_entry("channel", "channel:#only-here", {
    nick = "#only-here" }))
assert(append(isolated_entry, message(1, "isolated-message")))
local isolated_private = assert(ensure_entry("private", "identity:isolated", {
    nick = "Isolated", identity = "install:isolated" }))
assert(append(isolated_private, message(1, "isolated-private")))
assert(activate("hybridirc"))
assert(get_entry("channel", "channel:#only-here") == nil)
assert(get_entry("channel", "channel:#count100") ~= nil)

local current_private = assert(ensure_entry("private", "identity:current", {
    nick = "Current", identity = "install:current" }))
assert(append(current_private, message(1, "current-private")))
assert(remove_private_logs_all())
assert(get_entry("private", "identity:current") == nil)
assert(activate("isolated"))
assert(get_entry("private", "identity:isolated") == nil)
assert(get_entry("channel", "channel:#only-here") ~= nil)

assert(close())
print(string.format("SQLite history paging tests passed; database %.2f MiB; total %.2fs",
    large_size / 1024 / 1024, read_seconds))
