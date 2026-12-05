-- Core: namespace, saved variables, event dispatch, shared helpers, slash commands.
local addonName, ns = ...

WaylaidWise = ns   -- for /dump
ns.name = addonName
ns.title = "Waylaid Wise"
local log = ns.Logger("Core")

local DB_DEFAULTS = {
    version = 1,
    settings = {
        tolerance = 10,        -- % a live AH price may be above the scanned one before a purchase is cancelled
        usableOnly = false,    -- true: list only crates your level can use (default: every crate)
        autoOpen = false,      -- open the window with the Auction House (else the button under the AH window)
        scanOnOpen = "ask",    -- prices over 10 minutes old when the AH opens: "ask" (prompt), "auto" (check right away), "off"
        point = { "CENTER", "CENTER", 0, 40 },
    },
    favor = {},       -- [crateID] = favor you entered (beats the data and the guess)
    listings = {},    -- [itemID] = { { unitPrice, quantity }, ... } cheapest first, from the last scan
    quick = {},       -- [itemID] = true: only the cheapest price and the total count are known (quick pass)
    kind = {},        -- [itemID] = "commodity" or "item": how the AH answered a search for it
    scanTime = nil,   -- time() of the newest prices
    scanKind = nil,   -- "full" (whole AH) or "crates" (targeted scan)
    fullRequested = 0,
}

local function ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            if type(v) == "table" then target[k] = {}; ApplyDefaults(target[k], v) else target[k] = v end
        elseif type(v) == "table" and type(target[k]) == "table" and k ~= "listings" and k ~= "quick" and k ~= "favor" and k ~= "kind" then
            ApplyDefaults(target[k], v)
        end
    end
end

---------------------------------------------------------------------------
-- Events and messages
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
    if not handlers[event] then
        local ok, err = pcall(eventFrame.RegisterEvent, eventFrame, event)
        if not ok then
            log.warn("Event %s not available on this client, handler skipped: %s", event, tostring(err))
            return false
        end
        handlers[event] = {}
    end
    table.insert(handlers[event], fn)
    return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do ns.SafeCall("Event:" .. event, list[i], event, ...) end
end)

local listeners = {}
function ns.Listen(msg, fn) listeners[msg] = listeners[msg] or {}; table.insert(listeners[msg], fn) end
function ns.Fire(msg, ...)
    for _, fn in ipairs(listeners[msg] or {}) do ns.SafeCall("Msg:" .. msg, fn, ...) end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function StripColors(text) return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

function ns.Print(msg, ...)
    if select("#", ...) > 0 then msg = msg:format(...) end
    print("|cffe0b050Waylaid Wise|r: " .. msg)
    log.info("Chat: %s", StripColors(msg))
end

function ns.After(delay, label, fn) C_Timer.After(delay, function() ns.SafeCall(label, fn) end) end

-- 12345 -> "1g 23s 45c"; copper is dropped from 1 gold up.
function ns.Money(c)
    if not c then return "-" end
    c = math.floor(c + 0.5)
    local g, s, co = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "|cffffd100g|r" end
    if s > 0 then parts[#parts + 1] = s .. "|cffc0c0c0s|r" end
    if g == 0 and (co > 0 or s == 0) then parts[#parts + 1] = co .. "|cffd08040c|r" end
    return table.concat(parts, " ")
end

function ns.ItemName(id)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if not name and GetItemInfo then name = GetItemInfo(id) end
    if not name then
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        return "item " .. id
    end
    return name
end

function ns.Count(id)
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    return fn and fn(id) or 0
end

function ns.Ago(t)
    if not t then return "never" end
    local s = time() - t
    if s < 90 then return "just now" end
    if s < 3600 then return ("%d min ago"):format(math.floor(s / 60 + 0.5)) end
    if s < 86400 then return ("%.1f h ago"):format(s / 3600) end
    return ("%d days ago"):format(math.floor(s / 86400))
end

---------------------------------------------------------------------------
-- Loading
---------------------------------------------------------------------------
-- FojjiCore may know favor values this copy of the data doesn't yet (it updates more often).
local function MergeFojji()
    local D = FojjiCoreNS and FojjiCoreNS.ProfessionData
    if not (D and type(D.crates) == "table") then return end
    local byID, learned = {}, 0
    for _, c in ipairs(D.crates) do byID[c.id] = c end
    for _, c in ipairs(ns.Crates) do
        local f = byID[c.id]
        if f and f.favor and not c.favor then c.favor = f.favor; learned = learned + 1 end
    end
    if learned > 0 then log.info("FojjiCore knew %d favor values we didn't", learned) end
end

ns.On("ADDON_LOADED", function(_, name)
    if name ~= addonName then return end
    ns.InitLog()
    WaylaidWiseDB = WaylaidWiseDB or {}
    -- 0.2.0: autoScan became scanOnOpen (ask by default). Auto scan off stays off.
    local old = WaylaidWiseDB.settings
    if old and old.scanOnOpen == nil then
        if old.autoScan == false then old.scanOnOpen = "off" end
        old.autoScan = nil
    end
    -- 0.3.0: the window no longer opens with the AH (a button under it does that); turned off once for everyone.
    if old and not WaylaidWiseDB.autoOpenOff then old.autoOpen = false end
    WaylaidWiseDB.autoOpenOff = true
    ApplyDefaults(WaylaidWiseDB, DB_DEFAULTS)
    ns.db = WaylaidWiseDB
    local priced = 0
    for _ in pairs(ns.db.listings) do priced = priced + 1 end
    log.info("Loaded %s %s: %d crates, %d items priced (%s, %s), client %s", addonName,
        tostring(C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version") or "?"),
        #ns.Crates, priced, tostring(ns.db.scanKind), ns.Ago(ns.db.scanTime), tostring((select(1, GetBuildInfo()))))
    ns.Fire("LOADED")
end)

ns.On("PLAYER_LOGIN", function() MergeFojji(); ns.Fire("PRICES") end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function FindCrate(words)
    words = words:lower()
    local found
    for _, c in ipairs(ns.Crates) do
        if c.name:lower() == words then return c end
        if c.name:lower():find(words, 1, true) then
            if found then return nil, "several" end
            found = c
        end
    end
    return found
end

local function PrintBest()
    local r = ns.Plan.Current()
    if not (r and r.per) then ns.Print("No crate can be priced yet. Open the Auction House and scan.") return end
    ns.Print("Best now: %s for %s per favor (%s favor%s), prices %s.", r.crate.name, ns.Money(r.per), r.favor,
        r.guessed and ", guessed" or "", ns.Ago(ns.db.scanTime))
    print(("  1x Waylaid Crate: %s - %s"):format(r.crate.name, ns.Money(r.crateCost)))
    print(("  %dx %s - %s"):format(r.fill.qty, ns.ItemName(r.fill.item), ns.Money(r.fill.cost)))
end

SLASH_WAYLAIDWISE1, SLASH_WAYLAIDWISE2 = "/waylaid", "/ww"
SlashCmdList.WAYLAIDWISE = function(msg)
    ns.SafeCall("Slash", function()
        local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
        cmd = cmd:lower()
        local s = ns.db.settings
        log.info("Command: /waylaid %s", msg or "")
        if cmd == "" then
            ns.UI.Toggle()
        elseif cmd == "help" then
            ns.Print("Which Waylaid Crate gives Merchant's Favor cheapest right now, and buys what it needs.")
            for _, line in ipairs({
                "/waylaid - open or close the window",
                "/waylaid best - the best crate and what to buy, in chat",
                "/waylaid scan - check crate and ingredient prices (AH open)",
                "/waylaid full - full AH scan (once per 15 min)",
                "/waylaid favor <crate> <n> - set a crate's real favor (e.g. /waylaid favor artisan ore 20); reset <crate> undoes it",
                ("/waylaid tolerance <0-50> - cancel a purchase if the live price is this %% above the scan (now %d%%)"):format(s.tolerance),
                ("/waylaid filter - rank only crates you can use, or all (now %s)"):format(s.usableOnly and "usable only" or "all"),
                ("/waylaid autoopen - open the window with the AH (now %s)"):format(s.autoOpen and "on" or "off"),
                ("/waylaid onopen ask|auto|off - old prices when the AH opens: ask whether to scan, scan, or nothing (now %s)"):format(s.scanOnOpen),
                "/waylaid log [n] | level <debug|info|warn|error> | echo | clear",
            }) do print("  " .. line) end
        elseif cmd == "best" then
            PrintBest()
        elseif cmd == "scan" then
            ns.Prices.StartScan(true)
        elseif cmd == "full" then
            ns.Prices.StartFullScan(true)
        elseif cmd == "favor" then
            local reset, words = rest:match("^(reset)%s+(.+)$")
            local name, n = rest:match("^(.-)%s+(%d+)$")
            local c, why = FindCrate(reset and words or name or rest)
            if not c then
                ns.Print(why == "several" and "That matches several crates; type more of the name." or
                    "Use /waylaid favor <crate name> <favor>, e.g. /waylaid favor artisan ore 20.")
            elseif reset then
                ns.db.favor[c.id] = nil
                ns.Print("%s: favor back to %s.", c.name, c.favor and tostring(c.favor) or "the guess")
                ns.Fire("PRICES")
            elseif n then
                ns.db.favor[c.id] = tonumber(n)
                ns.Print("%s gives %d favor.", c.name, tonumber(n))
                ns.Fire("PRICES")
            else
                local f, guessed = ns.Plan.Favor(c)
                ns.Print("%s gives %d favor%s.", c.name, f, guessed and " (a guess; set it with /waylaid favor <crate> <n>)" or "")
            end
        elseif cmd == "tolerance" then
            local n = tonumber(rest)
            if n and n >= 0 and n <= 50 then s.tolerance = n; ns.Print("Purchases are cancelled if the price is over %d%% above the scan.", n)
            else ns.Print("Use /waylaid tolerance <0-50> (now %d%%).", s.tolerance) end
        elseif cmd == "filter" then
            s.usableOnly = not s.usableOnly
            ns.Print("Ranking %s.", s.usableOnly and "only crates your level can use" or "every crate")
            ns.Fire("PRICES")
        elseif cmd == "autoopen" then
            s.autoOpen = rest == "on" or (rest == "" and not s.autoOpen)
            ns.Print("Open the window with the Auction House: %s.", s.autoOpen and "on" or "off")
        elseif cmd == "onopen" or cmd == "autoscan" then
            local mode = rest:lower()
            if mode == "ask" or mode == "auto" or mode == "off" then s.scanOnOpen = mode; log.info("scanOnOpen set to %s", mode) end
            ns.Print("Old prices when the AH opens: %s. Change: /waylaid onopen ask|auto|off.",
                ({ ask = "ask whether to scan", auto = "scan right away", off = "don't scan" })[s.scanOnOpen] or "?")
        elseif cmd == "log" then
            ns.LogCommand(rest)
        else
            ns.Print("Unknown command. /waylaid help")
        end
    end)
end
