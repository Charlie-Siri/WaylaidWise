-- Prices: AH listings for the crates and every item a crate can be filled with.
--
-- Two sources:
--   * Full AH scans (ReplicateItems). Read whenever one arrives, whoever asked for it (the shared "Scan the AH?"
--     prompt's Full scan, VendorPrinter, AuctionTides), so every listing of our items is known.
--   * The targeted crate scan: a quick pass (SearchForItemKeys: cheapest price and total count per item, 50 items
--     per request), then per-item searches only for the items of the current best plan, until the best plan is
--     priced from real listings. The quick price is the cheapest possible cost, so a crate that loses at quick
--     prices can't win at real ones: a few searches confirm the winner instead of ~110.
local _, ns = ...
local log = ns.Logger("Prices")

local Pr = {}
ns.Prices = Pr

local FULL_THROTTLE = 15 * 60
local CHUNK = 2000            -- replicate listings read per frame
local BATCH = 50              -- item keys per quick-pass request
local BATCH_TIMEOUT = 10
local ITEM_TIMEOUT = 5
local MAX_DETAIL = 30         -- per-item searches per scan, at most
local AUTO_AGE = 10 * 60      -- auto scan on AH open only if prices are older than this
local PRICE_SORT = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
local SORTS = { { sortOrder = PRICE_SORT, reverseSort = false } }

ns.ahOpen = false

---------------------------------------------------------------------------
-- Listings and costs
---------------------------------------------------------------------------
local watched
function Pr.Watched()
    if not watched then
        watched = {}
        for _, c in ipairs(ns.Crates) do
            watched[c.id] = true
            for _, b in ipairs(c.bundles) do watched[b[1]] = true end
        end
    end
    return watched
end

local function WatchedList()
    local list = {}
    for id in pairs(Pr.Watched()) do list[#list + 1] = id end
    table.sort(list)
    return list
end

local function SetListings(itemID, list, quick)
    table.sort(list, function(a, b) return a[1] < b[1] end)
    ns.db.listings[itemID] = #list > 0 and list or nil
    ns.db.quick[itemID] = (quick and #list > 0) or nil
end

-- What buying `qty` costs, cheapest listings first. Returns cost, short (fewer listed than qty), quick
-- (only the cheapest price is known: the real cost may be higher). nil when nothing is listed.
function Pr.CostFor(itemID, qty)
    if qty <= 0 then return 0, false, false end
    local list = ns.db.listings[itemID]
    if not list then return nil end
    local left, total = qty, 0
    for _, l in ipairs(list) do
        local take = math.min(l[2], left)
        total = total + take * l[1]
        left = left - take
        if left == 0 then break end
    end
    return total, left > 0, ns.db.quick[itemID] == true
end

function Pr.Listed(itemID)
    local n = 0
    for _, l in ipairs(ns.db.listings[itemID] or {}) do n = n + l[2] end
    return n
end

-- After a purchase: those listings are gone.
function Pr.Consume(itemID, qty)
    local list = ns.db.listings[itemID]
    if not list then return end
    for _, l in ipairs(list) do
        local take = math.min(l[2], qty)
        l[2], qty = l[2] - take, qty - take
        if qty == 0 then break end
    end
    for i = #list, 1, -1 do if list[i][2] <= 0 then table.remove(list, i) end end
    if #list == 0 then ns.db.listings[itemID] = nil end
end

---------------------------------------------------------------------------
-- Full AH scan (ReplicateItems), ours or another addon's
---------------------------------------------------------------------------
local replicate = nil   -- nil, "waiting" (our request sent), "arriving", "reading"
local lastRead = -math.huge   -- GetTime() of our last full-scan read (not 0: GetTime is small right after a reboot)

function Pr.FullCooldown() return math.max(0, FULL_THROTTLE - (time() - (ns.db.fullRequested or 0))) end

function Pr.StartFullScan(manual)
    local function refuse(chat) if manual then ns.Print(chat) end end
    if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems) then return refuse("This client has no full AH scan.") end
    if not ns.ahOpen then return refuse("Open the Auction House first.") end
    if replicate then return refuse("A full scan is already running.") end
    local cd = Pr.FullCooldown()
    if cd > 0 then return refuse(("Next full scan in %d:%02d. /waylaid scan checks just the crates."):format(math.floor(cd / 60), cd % 60)) end
    ns.db.fullRequested = time()
    replicate = "waiting"
    log.info("Full scan requested")
    ns.Print("Full AH scan...")
    C_AuctionHouse.ReplicateItems()
    ns.After(90, "FullTimeout", function()
        if replicate == "waiting" then replicate = nil; log.warn("Full scan: no answer in 90 s"); ns.Print("The AH sent no scan data. Try /waylaid scan.") end
        ns.Fire("STATE")
    end)
    ns.Fire("STATE")
end

local function ReadReplicate()
    replicate = "reading"
    local total = C_AuctionHouse.GetNumReplicateItems() or 0
    local want, found, index = Pr.Watched(), {}, 0
    log.info("Reading full scan: %d listings", total)
    local function step()
        local last = math.min(index + CHUNK, total)
        for i = index, last - 1 do
            local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
            if itemID and want[itemID] and buyout and buyout > 0 and count and count > 0 then
                found[itemID] = found[itemID] or {}
                table.insert(found[itemID], { buyout / count, count })
            end
        end
        index = last
        if index < total then ns.After(0, "ReplicateChunk", step) return end
        local priced = 0
        for id in pairs(want) do
            SetListings(id, found[id] or {}, false)
            if found[id] then priced = priced + 1 end
        end
        ns.db.scanTime, ns.db.scanKind = time(), "full"
        replicate, lastRead = nil, GetTime()
        log.info("Full scan read: %d listings, %d of our %d items listed", total, priced, #WatchedList())
        ns.Print("Prices from the full AH scan: %d crates and ingredients listed.", priced)
        ns.Fire("PRICES")
        ns.Fire("STATE")
    end
    step()
end

-- The data streams in and the event fires several times: read it once, after it settles.
local settleToken
ns.On("REPLICATE_ITEM_LIST_UPDATE", function()
    if replicate == "reading" then return end
    if replicate ~= "waiting" and GetTime() - lastRead < 60 then return end
    if replicate ~= "waiting" then ns.db.fullRequested = time() end   -- another addon's scan: the cooldown is shared
    replicate = "arriving"
    local token = {}
    settleToken = token
    ns.After(1, "ReplicateSettle", function() if settleToken == token then ReadReplicate() end end)
end)

---------------------------------------------------------------------------
-- Targeted crate scan
---------------------------------------------------------------------------
local scan = nil

function Pr.Scanning() return scan ~= nil or replicate ~= nil end
function Pr.ScanProgress()
    if replicate then return "Full scan..." end
    if not scan then return nil end
    if scan.phase == "quick" then return ("Quick pass %d/%d"):format(scan.bi, #scan.batches) end
    return ("Checking %s"):format(scan.current and ns.ItemName(scan.current) or "...")
end

local function Finish(reason)
    local s = scan
    if not s then return end
    scan = nil
    if reason then
        log.info("Crate scan stopped: %s", reason)
    else
        ns.db.scanTime, ns.db.scanKind = time(), "crates"
        log.info("Crate scan done in %.1f s: %d quick batches, %d item searches", GetTime() - s.started, s.bi, s.details)
        if s.manual then
            local r = ns.Plan.Current()
            if r and r.per then ns.Print("Prices checked. Best: %s, %s per favor.", r.crate.name, ns.Money(r.per))
            else ns.Print("Prices checked. No crate can be filled from what is listed.") end
        end
    end
    ns.Fire("PRICES")
    ns.Fire("STATE")
end

local function WhenReady(label, fn)
    local function try()
        if not scan then return end
        if not ns.ahOpen then return Finish("AH closed") end
        if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
            ns.After(0.1, label, try)
            return
        end
        fn()
    end
    try()
end

-- Detail pass: search the not-yet-confirmed items of the plan that is best right now, until it is all confirmed.
local DetailLoop

local function SendDetail(id)
    WhenReady("DetailWait", function()
        local token = {}
        scan.token, scan.current = token, id
        C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), SORTS, true)
        ns.Fire("STATE")
        ns.After(ITEM_TIMEOUT, "DetailTimeout", function()
            if scan and scan.token == token then
                scan.token = nil
                log.warn("No search results for %s in %d s; keeping its quick price", ns.ItemName(id), ITEM_TIMEOUT)
                DetailLoop()
            end
        end)
    end)
end

DetailLoop = function()
    if not scan then return end
    scan.phase = "detail"
    if scan.details >= MAX_DETAIL then return Finish() end
    local id = ns.Plan.NextToConfirm(scan.detailed)
    if not id then return Finish() end
    scan.detailed[id] = true
    scan.details = scan.details + 1
    SendDetail(id)
end

local function Detailed(itemID, list)
    if not (scan and scan.token and itemID == scan.current) then return false end
    SetListings(itemID, list, false)
    log.debug("Searched %s: %d listings, %d listed", ns.ItemName(itemID), #list, Pr.Listed(itemID))
    scan.token = nil
    ns.After(0, "NextDetail", DetailLoop)
    return true
end

-- Remember how the AH lists each item: Buy needs to know (commodities are bought by quantity, items per auction).
local function Kind(itemID, kind)
    if itemID and Pr.Watched()[itemID] and ns.db.kind[itemID] ~= kind then
        log.debug("%s is listed as %s", ns.ItemName(itemID), kind == "commodity" and "a commodity" or "single auctions")
        ns.db.kind[itemID] = kind
    end
end

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
    Kind(itemID, "commodity")
    if not (scan and scan.token and itemID == scan.current) then return end
    local list = {}
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0 do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.quantity and info.quantity > 0 then list[#list + 1] = { info.unitPrice, info.quantity } end
    end
    Detailed(itemID, list)
end)

ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
    local itemID = itemKey and itemKey.itemID
    Kind(itemID, "item")
    if not (scan and scan.token and itemID == scan.current) then return end
    local list = {}
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        local q = info and info.quantity or 0
        if info and info.buyoutAmount and q > 0 then list[#list + 1] = { info.buyoutAmount / q, q } end
    end
    Detailed(itemID, list)
end)

-- Quick pass
local NextBatch

local function FinishBatch(timedOut)
    local batch = scan.batches[scan.bi]
    local found = 0
    for _, id in ipairs(batch) do
        local r = scan.results[id]
        if r then SetListings(id, { { r.minPrice, r.quantity } }, true); found = found + 1
        elseif not timedOut then SetListings(id, {}, false) end
    end
    log.debug("Quick batch %d/%d: %d of %d listed%s", scan.bi, #scan.batches, found, #batch, timedOut and " (timed out)" or "")
    scan.batchToken = nil
    if scan.bi < #scan.batches then ns.After(0, "NextBatch", NextBatch) else ns.Fire("PRICES"); DetailLoop() end
end

local function ReadBrowse()
    if not (scan and scan.batchToken) then return end
    for _, r in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
        local id = r.itemKey and r.itemKey.itemID
        if id and scan.batchSet[id] and r.minPrice and r.minPrice > 0 then
            local prev = scan.results[id]
            if prev then prev.minPrice, prev.quantity = math.min(prev.minPrice, r.minPrice), prev.quantity + (r.totalQuantity or 0)
            else scan.results[id] = { minPrice = r.minPrice, quantity = r.totalQuantity or 0 } end
        end
    end
    if C_AuctionHouse.HasFullBrowseResults and not C_AuctionHouse.HasFullBrowseResults() then
        C_AuctionHouse.RequestMoreBrowseResults()
    else
        FinishBatch(false)
    end
end
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", ReadBrowse)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", ReadBrowse)

NextBatch = function()
    if not scan then return end
    scan.bi = scan.bi + 1
    local batch = scan.batches[scan.bi]
    WhenReady("BatchWait", function()
        local keys, set = {}, {}
        for _, id in ipairs(batch) do keys[#keys + 1] = C_AuctionHouse.MakeItemKey(id); set[id] = true end
        local token = {}
        scan.batchToken, scan.batchSet, scan.results = token, set, {}
        C_AuctionHouse.SearchForItemKeys(keys, SORTS)
        ns.Fire("STATE")
        ns.After(BATCH_TIMEOUT, "BatchTimeout", function()
            if scan and scan.batchToken == token then log.warn("Quick batch %d: no full answer in %d s", scan.bi, BATCH_TIMEOUT); FinishBatch(true) end
        end)
    end)
end

function Pr.StartScan(manual)
    local function refuse(chat) if manual then ns.Print(chat) end end
    local AH = C_AuctionHouse
    if not (AH and AH.SendSearchQuery and AH.MakeItemKey) then return refuse("This client has no AH search.") end
    if not ns.ahOpen then return refuse("Open the Auction House first.") end
    if scan then return refuse("Already checking prices.") end
    if replicate then return refuse("A full AH scan is arriving; it covers the crates.") end
    if ns.Buy.Busy() then return refuse("Finish or cancel the purchase first.") end
    scan = { manual = manual, started = GetTime(), batches = {}, bi = 0, detailed = {}, details = 0, phase = "quick" }
    local all = WatchedList()
    log.info("Crate scan started (%s): %d items", manual and "manual" or "auto", #all)
    if AH.SearchForItemKeys and AH.GetBrowseResults then
        for i = 1, #all, BATCH do
            local b = {}
            for j = i, math.min(i + BATCH - 1, #all) do b[#b + 1] = all[j] end
            scan.batches[#scan.batches + 1] = b
        end
        NextBatch()
    else
        log.warn("No SearchForItemKeys: searching item by item")
        DetailLoop()
    end
    ns.Fire("STATE")
end

---------------------------------------------------------------------------
-- The Auction House opening and closing
---------------------------------------------------------------------------
-- settings.scanOnOpen, when prices are over 10 minutes old: "ask" (the shared "Scan the Auction House?" prompt,
-- AHScanAsk.lua: a full scan if it's off cooldown, or the crate check), "auto" (crate check right away), "off".
local function AskToScan(age)
    local offers = {}
    if Pr.FullCooldown() == 0 then
        offers[#offers + 1] = { kind = "full", label = "Full scan", run = function()
            log.info("Prompt: full scan picked")
            Pr.StartFullScan(true)
        end }
    end
    offers[#offers + 1] = { kind = "quick", label = "Check crates", run = function()
        log.info("Prompt: crate check picked")
        Pr.StartScan(true)
    end, tip = "Crates and their ingredients only: a few searches, no cooldown." }
    log.info("Scan prompt: offering full=%s crates=true (prices %s)", tostring(#offers == 2), ns.Ago(ns.db.scanTime))
    AHScanAsk.Offer("WaylaidWise", offers, ns.db.scanTime and ("prices " .. ns.Ago(ns.db.scanTime)) or "no prices yet")
end

AHScanAsk.OnChoice("WaylaidWise", function(choice) log.info("Scan prompt answered: %s", choice) end)

ns.On("AUCTION_HOUSE_SHOW", function()
    ns.ahOpen = true
    local age = ns.db.scanTime and (time() - ns.db.scanTime) or nil
    local mode = ns.db.settings.scanOnOpen
    log.info("AH opened; prices %s, scanOnOpen=%s", ns.Ago(ns.db.scanTime), tostring(mode))
    if ns.db.settings.autoOpen then ns.UI.Show() end
    if age and age <= AUTO_AGE then
        log.info("Scan on open: prices fresh enough")
    elseif mode == "ask" then
        AskToScan(age)
    elseif mode == "auto" then
        -- Give a full scan (another addon's) a moment to start before searching item by item.
        ns.After(1.5, "AutoScan", function() if ns.ahOpen and not Pr.Scanning() then Pr.StartScan(false) end end)
    else
        log.info("Scan on open: off")
    end
    ns.Fire("STATE")
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
    ns.ahOpen = false
    if scan then Finish("AH closed") end
    ns.Fire("STATE")
end)
