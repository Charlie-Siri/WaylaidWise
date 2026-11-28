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

local function IsCommodity(id)
    local AH = C_AuctionHouse
    if AH.GetItemCommodityStatus and Enum.ItemCommodityStatus then
        local s = AH.GetItemCommodityStatus(id)
        if s == Enum.ItemCommodityStatus.Commodity then return true end
        if s == Enum.ItemCommodityStatus.Item then return false end
    end
    local stack = (C_Item and C_Item.GetItemMaxStackSizeByID and C_Item.GetItemMaxStackSizeByID(id)) or select(8, GetItemInfo(id))
    return (stack or 1) > 1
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
    if not (step and step.cost) or not ns.ahOpen or ns.Prices.Scanning() then return end
    local tol = ns.db.settings.tolerance / 100
    local st = { id = step.id, qty = step.buy, name = ns.Plan.StepName(step), expected = step.cost,
        limit = math.floor(step.cost * (1 + tol) + 0.5), phase = "price", item = not IsCommodity(step.id) }
    B.state = st
    log.info("Buying %dx %s: expected %d, limit %d (%s)", st.qty, st.name, st.expected, st.limit, st.item and "item auctions" or "commodity")
    if st.item then
        C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(st.id), {}, true)
    else
        C_AuctionHouse.StartCommoditiesPurchase(st.id, st.qty)
    end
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
    log.info("Confirming %dx %s for %d", st.qty, st.name, st.total)
    if st.item then C_AuctionHouse.PlaceBid(st.auctionID, st.total)
    else C_AuctionHouse.ConfirmCommoditiesPurchase(st.id, st.qty) end
    Timeout(st, "buying")
    ns.Fire("STATE")
end

function B.Click()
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
