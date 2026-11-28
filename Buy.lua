-- Buy: purchase the plan's next item, one click per purchase (the game needs the click).
--
--   Stackable items (commodities): click 1 asks the AH for the live price of the amount needed; if it is within
--   the tolerance of the scanned price, the button turns into "Confirm ... for <price>"; click 2 buys.
--   Single items: click 1 searches the item's auctions and picks the cheapest; click 2 buys it out.
-- A price above scanned + tolerance cancels the purchase and says so: the AH changed, scan again.
local _, ns = ...
local log = ns.Logger("Buy")

local B = { state = nil }
ns.Buy = B

local ANSWER_TIMEOUT = 8

function B.Busy() return B.state ~= nil end

-- Stackable (bought by quantity) or single auctions? Not C_AuctionHouse.GetItemCommodityStatus: on this client it
-- takes an item in your bags (an ItemLocation), not an item ID. In order of trust:
--   1. what the AH answered when we searched the item (commodity results or item results; remembered in ns.db.kind)
--   2. the AH's item key info (isCommodity), once the client has the item cached
--   3. the stack size
local function IsCommodity(id)
    local seen = ns.db.kind[id]
    if seen then log.debug("Item %d: %s (seen in an AH search)", id, seen) return seen == "commodity" end
    local AH = C_AuctionHouse
    if AH.GetItemKeyInfo and AH.MakeItemKey then
        local ok, info = pcall(AH.GetItemKeyInfo, AH.MakeItemKey(id))
        if ok and type(info) == "table" and info.isCommodity ~= nil then
            log.debug("Item %d: %s (item key info)", id, info.isCommodity and "commodity" or "single item")
            return info.isCommodity and true or false
        end
        if not ok then log.debug("Item %d: GetItemKeyInfo failed: %s", id, tostring(info)) end
    end
    local stack = (C_Item and C_Item.GetItemMaxStackSizeByID and C_Item.GetItemMaxStackSizeByID(id)) or select(8, GetItemInfo(id))
    log.debug("Item %d: decided by stack size %s", id, tostring(stack))
    if stack then return stack > 1 end
    return true   -- unknown: try it as a commodity; the AH says so (COMMODITY_PRICE_UNAVAILABLE) if it isn't
end

-- Call an AH purchase API; an error is logged with its stack and ends the purchase instead of leaving it stuck.
local function Call(what, fn, ...)
    if type(fn) ~= "function" then
        log.error("%s: not available on this client", what)
        return false, "not available on this client"
    end
    log.debug("Calling %s(%s)", what, table.concat({ tostringall(...) }, ", "))
    local ok, err = pcall(fn, ...)
    if not ok then log.error("%s failed: %s\n%s", what, tostring(err), debugstack and debugstack(2) or "") end
    return ok, err
end

local function Done(msg, ...)
    if msg then ns.Print(msg, ...) end
    B.state = nil
    ns.Fire("STATE")
end

local function Timeout(st, what)
    ns.After(ANSWER_TIMEOUT, "BuyTimeout", function()
        if B.state == st and st.phase == what then
            if not st.item and what == "price" then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
            log.warn("No answer from the AH (%s) for %s", what, ns.ItemName(st.id))
            Done("The Auction House didn't answer. Try again.")
        end
    end)
end

-- For the button: text, enabled.
function B.Label()
    if not ns.ahOpen then return "Open the Auction House to buy", false end
    local st = B.state
    if st then
        if st.phase == "confirm" then
            return ("Confirm: %dx %s for %s"):format(st.qty, st.name, ns.Money(st.total)), true
        end
        return st.phase == "price" and "Asking the AH for the price..." or "Buying...", false
    end
    if ns.Prices.Scanning() then return ns.Prices.ScanProgress() or "Checking prices...", false end
    local plan = ns.Plan.Current()
    if not (plan and plan.per) then return "No crate can be filled from the AH", false end
    local step = ns.Plan.NextStep()
    if not step then return "You have everything: fill the crate", false end
    if not step.cost then return ("Not enough %s listed"):format(ns.Plan.StepName(step)), false end
    return ("Buy %dx %s (%s)"):format(step.buy, ns.Plan.StepName(step), ns.Money(step.cost)), true
end

local function Start()
    local step = ns.Plan.NextStep()
    if not (step and step.cost) or not ns.ahOpen or ns.Prices.Scanning() then
        log.warn("Buy clicked but nothing to start: step %s, cost %s, AH open %s, scanning %s", step and step.id or "none",
            tostring(step and step.cost), tostring(ns.ahOpen), tostring(ns.Prices.Scanning()))
        return
    end
    local tol = ns.db.settings.tolerance / 100
    local st = { id = step.id, qty = step.buy, name = ns.Plan.StepName(step), expected = step.cost,
        limit = math.floor(step.cost * (1 + tol) + 0.5), phase = "price", item = not IsCommodity(step.id) }
    B.state = st
    log.info("Buying %dx %s (item %d; need %d, have %d): expected %d, limit %d, money %d, %s, %d listed at last scan",
        st.qty, st.name, st.id, step.need, step.have, st.expected, st.limit, GetMoney(),
        st.item and "single-item auctions" or "commodity", ns.Prices.Listed(st.id))
    local ok, err
    if st.item then
        ok, err = Call("C_AuctionHouse.SendSearchQuery", C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(st.id), {}, true)
    else
        ok, err = Call("C_AuctionHouse.StartCommoditiesPurchase", C_AuctionHouse.StartCommoditiesPurchase, st.id, st.qty)
    end
    if not ok then return Done("Couldn't start buying %s: %s (/waylaid log has details).", st.name, tostring(err)) end
    Timeout(st, "price")
    ns.Fire("STATE")
end

local function Confirm()
    local st = B.state
    if GetMoney() < st.total then
        if not st.item then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
        return Done("Not enough money: %s needed.", ns.Money(st.total))
    end
    st.phase = "buying"
    log.info("Confirming %dx %s for %d (money %d)", st.qty, st.name, st.total, GetMoney())
    local ok, err
    if st.item then ok, err = Call("C_AuctionHouse.PlaceBid", C_AuctionHouse.PlaceBid, st.auctionID, st.total)
    else ok, err = Call("C_AuctionHouse.ConfirmCommoditiesPurchase", C_AuctionHouse.ConfirmCommoditiesPurchase, st.id, st.qty) end
    if not ok then return Done("Couldn't buy %s: %s (/waylaid log has details).", st.name, tostring(err)) end
    Timeout(st, "buying")
    ns.Fire("STATE")
end

function B.Click()
    local st = B.state
    log.info("Buy button clicked: %s", st and ("purchase of %s in phase %s"):format(st.name, st.phase) or "no purchase running")
    ns.SafeCall("BuyClick", function()
        if B.state and B.state.phase == "confirm" then Confirm() elseif not B.state then Start() end
    end)
end

function B.Cancel()
    local st = B.state
    if not st then return end
    if not st.item and (st.phase == "price" or st.phase == "confirm") then pcall(C_AuctionHouse.CancelCommoditiesPurchase) end
    Done()
end

local function TooExpensive(st, total)
    log.info("%s: live price %d is over the limit %d", st.name, total, st.limit)
    Done("%dx %s now costs %s, more than the %s scanned (+%d%%). Prices changed: scan again.", st.qty, st.name,
        ns.Money(total), ns.Money(st.expected), ns.db.settings.tolerance)
end

ns.On("COMMODITY_PRICE_UPDATED", function(_, unitPrice, totalPrice)
    local st = B.state
    if not (st and not st.item and st.phase == "price") then return end
    if totalPrice > st.limit then
        pcall(C_AuctionHouse.CancelCommoditiesPurchase)
        return TooExpensive(st, totalPrice)
    end
    st.total, st.phase = totalPrice, "confirm"
    ns.Fire("STATE")
end)

ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
    local st = B.state
    if not (st and not st.item and st.phase == "buying") then return end
    ns.Prices.Consume(st.id, st.qty)
    Done("Bought %dx %s for %s.", st.qty, st.name, ns.Money(st.total))
    ns.After(0.5, "AfterBuy", function() ns.Fire("PRICES") end)
end)

ns.On("COMMODITY_PURCHASE_FAILED", function()
    local st = B.state
    if not (st and not st.item and st.phase == "buying") then return end
    Done("The purchase of %s failed. Scan again and retry.", st.name)
end)

-- Single items: pick the cheapest auction that doesn't buy far more than needed.
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
    local st = B.state
    if not (st and st.item and st.phase == "price" and itemKey and itemKey.itemID == st.id) then return end
    local best
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        local q = info and info.quantity or 0
        if info and info.buyoutAmount and q > 0 and q <= st.qty then
            if not best or info.buyoutAmount / q < best.buyoutAmount / best.quantity then best = info end
        end
    end
    if not best then return Done("No auction of %s fits (%d needed). Scan again.", st.name, st.qty) end
    local limitPerUnit = st.limit / st.qty
    if best.buyoutAmount / best.quantity > limitPerUnit then return TooExpensive(st, math.floor(best.buyoutAmount * st.qty / best.quantity)) end
    st.auctionID, st.total, st.qty, st.phase = best.auctionID, best.buyoutAmount, best.quantity, "confirm"
    ns.Fire("STATE")
end)

ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
    local st = B.state
    if not (st and st.item and st.phase == "buying" and auctionID == st.auctionID) then return end
    ns.Prices.Consume(st.id, st.qty)
    Done("Bought %dx %s for %s.", st.qty, st.name, ns.Money(st.total))
    ns.After(0.5, "AfterBuy", function() ns.Fire("PRICES") end)
end)

ns.On("AUCTION_HOUSE_CLOSED", function() if B.state then B.Cancel() end end)
ns.On("BAG_UPDATE_DELAYED", function() if not B.state then ns.Fire("STATE") end end)

---------------------------------------------------------------------------
-- Diagnostics: everything the AH and the client say while a purchase runs
---------------------------------------------------------------------------
-- The AH has no price for the amount (sold out since the scan, or fewer listed than needed).
ns.On("COMMODITY_PRICE_UNAVAILABLE", function()
    local st = B.state
    log.warn("COMMODITY_PRICE_UNAVAILABLE (purchase: %s)", st and (st.name .. ", phase " .. st.phase) or "none")
    if st and not st.item and st.phase == "price" then
        Done("The AH has no price for %dx %s anymore (sold out?). Scan again.", st.qty, st.name)
    end
end)

-- The AH refused something (not enough money, item gone, database busy...).
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, err)
    local st = B.state
    log.warn("AUCTION_HOUSE_SHOW_ERROR %s (purchase: %s)", tostring(err), st and (st.name .. ", phase " .. st.phase) or "none")
    if st and st.phase ~= "confirm" then Done("The Auction House refused the purchase of %s (error %s). Scan again.", st.name, tostring(err)) end
end)

for _, event in ipairs({ "AUCTION_HOUSE_SHOW_NOTIFICATION", "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" }) do
    ns.On(event, function(ev, ...)
        if B.state then log.info("%s (%s) during purchase of %s, phase %s", ev, table.concat({ tostringall(...) }, ", "), B.state.name, B.state.phase) end
    end)
end

ns.On("UI_ERROR_MESSAGE", function(_, errorType, message)
    if B.state or ns.ahOpen then log.warn("UI error %s: %s (purchase: %s)", tostring(errorType), tostring(message), B.state and B.state.name or "none") end
end)

-- The client refused a call because of where it came from (needs a click, or Blizzard-only).
local function Blocked(ev, addon, func)
    log.error("%s: %s tried %s (purchase: %s)", ev, tostring(addon), tostring(func), B.state and (B.state.name .. ", phase " .. B.state.phase) or "none")
    if addon == ns.name then
        ns.Print("|cffff4040The game blocked %s.|r /waylaid log has the details; please report it.", tostring(func))
        if B.state then Done() end
    end
end
ns.On("ADDON_ACTION_BLOCKED", Blocked)
ns.On("ADDON_ACTION_FORBIDDEN", Blocked)

-- Every purchase event, with its arguments, so the log shows exactly what the AH answered.
for _, event in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
    "AUCTION_HOUSE_PURCHASE_COMPLETED", "ITEM_SEARCH_RESULTS_UPDATED" }) do
    ns.On(event, function(ev, ...)
        local st = B.state
        if st then log.debug("%s (%s); purchase %s, phase %s", ev, table.concat({ tostringall(...) }, ", "), st.name, st.phase) end
    end)
end
