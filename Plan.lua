-- Plan: rank the crates by cost per favor and turn the chosen one into a shopping list.
--
-- A crate's cost = 1 crate + the cheapest bundle that fills it, both bought from the cheapest listings up, at full
-- market price (items already in your bags still count, so crates compare fairly). The shopping list then buys only
-- what you are missing.
local _, ns = ...

local P = { selected = nil }   -- selected crate ID; nil follows the best
ns.Plan = P

-- Favor: what you set, else the data, else a guess (20 raw goods, 40 made goods: the tiers go 5/10/15 and double).
function P.Favor(c)
    local mine = ns.db.favor[c.id]
    if mine then return mine, false end
    if c.favor then return c.favor, false end
    return c.made and 40 or 20, true
end

function P.Usable(c) return (UnitLevel("player") or 0) >= c.level end

function P.Evaluate(c)
    local Pr = ns.Prices
    local crateCost, crateShort, crateQuick = Pr.CostFor(c.id, 1)
    local fill
    for _, b in ipairs(c.bundles) do
        local cost, short, quick = Pr.CostFor(b[1], b[2])
        if cost and not short and (not fill or cost < fill.cost) then fill = { item = b[1], qty = b[2], cost = cost, quick = quick } end
    end
    local favor, guessed = P.Favor(c)
    local r = { crate = c, favor = favor, guessed = guessed, fill = fill, usable = P.Usable(c) }
    if crateCost and not crateShort then r.crateCost, r.crateQuick = crateCost, crateQuick end
    if r.crateCost and fill then
        r.total = r.crateCost + fill.cost
        r.per = r.total / favor
        r.quick = r.crateQuick or fill.quick
    end
    return r
end

-- Every crate, cheapest favor first; crates that can't be priced go last.
function P.Rank()
    local rows, usableOnly = {}, ns.db.settings.usableOnly
    for _, c in ipairs(ns.Crates) do
        if not usableOnly or P.Usable(c) then rows[#rows + 1] = P.Evaluate(c) end
    end
    table.sort(rows, function(a, b)
        if (a.per ~= nil) ~= (b.per ~= nil) then return a.per ~= nil end
        if a.per and a.per ~= b.per then return a.per < b.per end
        return a.crate.id < b.crate.id
    end)
    return rows
end

-- The best crate you can use (the list also shows crates above your level, marked).
function P.Best()
    for _, r in ipairs(P.Rank()) do
        if r.per and r.usable then return r end
    end
    return nil
end

-- The plan shown and bought: the crate you clicked, or the best one.
function P.Current()
    if P.selected then
        for _, c in ipairs(ns.Crates) do if c.id == P.selected then return P.Evaluate(c) end end
    end
    return P.Best()
end

function P.Select(id)
    local best = P.Best()
    if id and best and best.crate.id == id then id = nil end   -- picking the best = follow the best again
    P.selected = id
    ns.Fire("PRICES")
    -- a crate picked by hand whose prices are only quick ones: check them now
    if id and ns.ahOpen and not ns.Prices.Scanning() then
        local r = P.Current()
        if r and r.quick then ns.Prices.StartScan(false) end
    end
end

-- The next item to search for real listings: the current plan's items still priced from the quick pass.
function P.NextToConfirm(skip)
    local r = P.Current()
    if not (r and r.per) then return nil end
    if r.crateQuick and not skip[r.crate.id] then return r.crate.id end
    if r.fill.quick and not skip[r.fill.item] then return r.fill.item end
    return nil
end

-- What the plan still needs, in order: the crate, then the bundle. have/need count your bags.
function P.Steps(r)
    r = r or P.Current()
    if not (r and r.fill) then return {} end
    local steps = {}
    for _, part in ipairs({ { id = r.crate.id, need = 1, crate = true }, { id = r.fill.item, need = r.fill.qty } }) do
        local have = ns.Count(part.id)
        local buy = math.max(0, part.need - have)
        local cost, short = ns.Prices.CostFor(part.id, buy)
        steps[#steps + 1] = { id = part.id, crate = part.crate, need = part.need, have = have, buy = buy,
            cost = (not short) and cost or nil, short = short }
    end
    return steps
end

function P.NextStep()
    for _, s in ipairs(P.Steps()) do if s.buy > 0 then return s end end
    return nil
end

function P.StepName(step)
    if step.crate then
        for _, c in ipairs(ns.Crates) do if c.id == step.id then return "Waylaid Crate: " .. c.name end end
    end
    return ns.ItemName(step.id)
end
