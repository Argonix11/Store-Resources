--[[
    Argonix VIP Store — FiveM server resource.

    This resource PULLS your store's purchased commands from Argonix and runs them in this
    server's console. Argonix never connects to your server. In server.cfg:

        set argonix_store_secret "YOUR-STORE-SECRET"      # from your Argonix store settings
        add_ace resource.argonix-store command allow      # lets it run console commands
        ensure argonix-store

    Optional (only if your Argonix is on a different host than the default):
        set argonix_store_url "https://argonix.dev/api/store/gameserver"
]]

local INTERVAL = 30 -- seconds between two questions; Argonix can ask for another pause
local LONGEST = 300 -- the pause grows up to this while something is wrong
local JOINED = 60 -- seconds a player has to be on the server before {id} commands run
local TIMEOUT = 60 -- seconds to wait for an answer

local resource = GetCurrentResourceName()
local version = GetResourceMetadata(resource, 'version', 0) or ''

local function log(msg)
    print(('[%s] %s'):format(resource, msg))
end

-- The same trouble is told once, not every half a minute.
local trouble
local function complain(msg)
    if msg ~= trouble then log(msg) end
    trouble = msg
end

-- What makes this server different from another one with the same key.
math.randomseed(os.time() + math.floor(os.clock() * 1000000))
local instance = GetResourceKvpString('instance')
if not instance then
    -- Two servers may start in the same second; the address of a new table differs as well.
    local address = tostring({}):gsub('%W', ''):sub(-12)
    instance = ('%x%x%s'):format(os.time(), math.random(0, 0x7fffffff), address)
    SetResourceKvp('instance', instance)
end

-- Commands this server has run and Argonix does not know about yet. Kept on the disk, so that neither
-- a restart nor a lost confirmation makes any of them run again.
local done = {}
for id in (GetResourceKvpString('done') or ''):gmatch('%d+') do done[id] = true end

local function doneIds()
    local ids = {}
    for id in pairs(done) do ids[#ids + 1] = id end
    return ids
end

local function saveDone()
    SetResourceKvp('done', table.concat(doneIds(), ','))
end

-- Ask Argonix; returns the answer, or nil after telling what is wrong. The secret is never printed.
local function ask(method, path)
    local url = GetConvar('argonix_store_url', 'https://argonix.dev/api/store/gameserver'):gsub('/+$', '')
    local answer
    PerformHttpRequest(url .. path, function(status, body)
        answer = { status = status, body = body }
    end, method, '', {
        ['X-Argonix-Secret'] = GetConvar('argonix_store_secret', ''),
        ['X-Argonix-Instance'] = instance,
        ['X-Argonix-Version'] = version,
        ['Accept'] = 'application/json',
    }, { followLocation = false })

    local asked = GetGameTimer()
    while not answer and GetGameTimer() - asked < TIMEOUT * 1000 do Wait(50) end

    local status = answer and answer.status or 0
    if status == 200 then
        local ok, data = pcall(json.decode, answer.body or '')
        if ok and type(data) == 'table' then return data end
        complain('Argonix sent an answer that makes no sense. Is argonix_store_url correct?')
    elseif status == 403 then
        complain('Argonix does not accept the key. Copy it again from your store settings to argonix_store_secret in server.cfg.')
    elseif status >= 300 and status < 500 and status ~= 429 then
        complain(('Argonix refused the question (status %d). Is argonix_store_url correct?'):format(status))
    else
        complain(('Argonix cannot be reached now (status %d). Purchases wait and are delivered later.'):format(status))
    end
end

-- Tell Argonix what has been run. Until it answers, nothing new is fetched.
local function confirm()
    local ids = doneIds()
    if #ids == 0 then return true end
    if not ask('DELETE', '/queue?ids[]=' .. table.concat(ids, '&ids[]=')) then return false end
    for _, id in ipairs(ids) do done[id] = nil end
    saveDone()
    return true
end

-- Players on the server and since when they are here.
local since = {}
local function lookAround()
    local now, here = GetGameTimer(), {}
    for _, src in ipairs(GetPlayers()) do here[src] = since[src] or now end
    since = here
end

-- The number of a player on this server, or nil when they are not here (long enough).
local function numberOf(player)
    for _, src in ipairs(GetPlayers()) do
        if since[src] and GetGameTimer() - since[src] >= JOINED * 1000 then
            for _, identifier in ipairs(GetPlayerIdentifiers(src)) do
                if identifier:lower() == player:lower() then return tostring(src) end
            end
        end
    end
end

-- FiveM only prints "Access denied" for a forbidden command, so it has to be found out beforehand.
local function mayRun(command)
    local name = command:match('^%s*(%S+)') or ''
    return IsPrincipalAceAllowed('resource.' .. resource, 'command.' .. name)
end

-- Fetch and run what waits: for everybody, or for one player who is here. Returns false when it did not go well.
local function deliver(path, player)
    local data = ask('GET', path)
    if not data then return false end

    local count, fine = 0, true
    for _, cmd in ipairs(type(data.commands) == 'table' and data.commands or {}) do
        local id, command = ('%d'):format(cmd.id), cmd.command
        if player then
            local number = numberOf(player)
            if not number then break end
            command = command:gsub('{id}', number)
        end
        if not done[id] then
            if mayRun(command) then
                -- Written down first: a crash right now must not grant the purchase twice.
                done[id] = true
                saveDone()
                local ok, err = pcall(ExecuteCommand, command)
                if not ok then log(('command %s failed: %s'):format(id, tostring(err))) end
                count = count + 1
                Wait(0)
            else
                fine = false
                complain(('This resource may not run console commands, purchases wait. Add to server.cfg:  add_ace resource.%s command allow'):format(resource))
            end
        end
    end
    if count > 0 then log(('%d command(s) run'):format(count)) end
    return confirm() and fine
end

-- One round. Returns the seconds until the next one, or nil when something is wrong.
local function round()
    if GetConvar('argonix_store_secret', '') == '' then
        complain('No key set. Add to server.cfg:  set argonix_store_secret "your key"')
        return
    end
    if not confirm() then return end
    local queue = ask('GET', '/queue')
    if not queue then return end

    local meta = type(queue.meta) == 'table' and queue.meta or {}
    local pause = math.max(5, tonumber(meta.next_check) or INTERVAL)
    if meta.busy then
        complain('Another server uses the same key, purchases are delivered there. One store belongs to one server.')
        return pause
    end

    lookAround()
    local fine = true
    if meta.execute_offline then fine = deliver('/queue/offline-commands') end
    for _, player in ipairs(type(queue.players) == 'table' and queue.players or {}) do
        if numberOf(player) then fine = deliver('/queue/online-commands/' .. player, player) and fine end
    end
    if not fine then return end

    if trouble then log('Everything works again.') end
    trouble = nil
    return pause
end

CreateThread(function()
    log(('version %s started'):format(version))
    local pause = INTERVAL
    while true do
        local ok, result = pcall(round)
        if not ok then complain('Unexpected error: ' .. tostring(result)) end
        if ok and result then
            pause = result
        else
            -- Longer and longer, and not all servers at the same moment after an outage.
            pause = math.min(math.max(pause, INTERVAL / 2) * 2, LONGEST)
        end
        Wait(math.floor((pause + (ok and result and 0 or math.random() * pause / 4)) * 1000))
    end
end)
