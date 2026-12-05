-- UI: the ranking, the chosen crate's shopping list, and the Buy button.
local _, ns = ...

local UI = {}
ns.UI = UI
local log = ns.Logger("UI")
local lastLabel

local ROWS = 10        -- rows in view; the list scrolls through every crate
local ROW_H = 20
local LIST_W = 522
local COLS = { { "Crate", 150, "LEFT" }, { "Favor", 44, "RIGHT" }, { "Fill it with", 150, "LEFT" },
    { "Total", 74, "RIGHT" }, { "Per favor", 74, "RIGHT" } }
local DIM, GOOD, WARN = "|cff8a8f98", "|cff7fd18a", "|cffffb040"

local frame, rows, ranked = nil, {}, {}

local function Tip(row)
    local r = row.result
    if not r then return end
    local c = r.crate
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText("Waylaid Crate: " .. c.name, 1, 1, 1)
    GameTooltip:AddDoubleLine("Merchant's Favor", r.guessed and ("~" .. r.favor .. " (a guess)") or tostring(r.favor), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("Level", c.level .. "+", 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("1 crate", r.crateCost and ns.Money(r.crateCost) or "none listed", 0.85, 0.87, 0.9, 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Fill it with any one of these:", 1, 0.82, 0)
    for _, b in ipairs(c.bundles) do
        local cost, short = ns.Prices.CostFor(b[1], b[2])
        local text = not cost and "none listed" or short and ("only " .. ns.Prices.Listed(b[1]) .. " listed") or ns.Money(cost)
        local best = r.fill and r.fill.item == b[1]
        GameTooltip:AddDoubleLine((best and "> " or "  ") .. b[2] .. "x " .. ns.ItemName(b[1]), text,
            best and 0.5 or 0.85, best and 0.82 or 0.87, best and 0.54 or 0.9, 1, 1, 1)
    end
    if r.quick then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Cheapest-listing prices only: the real cost can be a little higher. Click to check.", 0.6, 0.62, 0.66, true)
    end
    GameTooltip:Show()
end

local function Cell(parent, x, w, justify, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetPoint("LEFT", x, 0)
    fs:SetWidth(w)
    fs:SetJustifyH(justify)
    fs:SetWordWrap(false)
    return fs
end

local function Row(i)
    if rows[i] then return rows[i] end
    local row = CreateFrame("Button", nil, frame.content)
    row:SetSize(LIST_W, ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(1, 1, 1, 0)
    row.cells = {}
    local cx = 6
    for c, col in ipairs(COLS) do
        row.cells[c] = Cell(row, cx, col[2], col[3])
        cx = cx + col[2] + 6
    end
    row:SetScript("OnEnter", Tip)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self) if self.result then ns.Plan.Select(self.result.crate.id) end end)
    rows[i] = row
    return row
end

local function Build()
    frame = CreateFrame("Frame", "WaylaidWiseFrame", UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(560, 470)
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, rel, x, y = self:GetPoint()
        ns.db.settings.point = { point, rel, x, y }
    end)
    if frame.TitleText then frame.TitleText:SetText("Waylaid Wise") end
    tinsert(UISpecialFrames, "WaylaidWiseFrame")

    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.status:SetPoint("TOPLEFT", 14, -32)
    frame.status:SetWidth(330)
    frame.status:SetJustifyH("LEFT")

    frame.scan = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.scan:SetSize(100, 22)
    frame.scan:SetPoint("TOPRIGHT", -12, -28)
    frame.scan:SetText("Scan crates")
    frame.scan:SetScript("OnClick", function() ns.Prices.StartScan(true) end)

    frame.filter = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.filter:SetSize(96, 22)
    frame.filter:SetPoint("RIGHT", frame.scan, "LEFT", -6, 0)
    frame.filter:SetScript("OnClick", function() SlashCmdList.WAYLAIDWISE("filter") end)

    -- header
    local x = 14
    for _, col in ipairs(COLS) do
        local h = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        h:SetPoint("TOPLEFT", x + (col[3] == "RIGHT" and 0 or 0), -62)
        h:SetWidth(col[2])
        h:SetJustifyH(col[3])
        h:SetText(col[1])
        x = x + col[2] + 6
    end

    -- every crate, scrolling (the scrollbar sits to the right of the list)
    local list = CreateFrame("ScrollFrame", "WaylaidWiseList", frame, "UIPanelScrollFrameTemplate")
    local content = CreateFrame("Frame", nil, list)
    content:SetSize(LIST_W, ROW_H)
    list:SetPoint("TOPLEFT", 8, -76)
    list:SetSize(LIST_W, ROWS * ROW_H)
    list:SetScrollChild(content)
    frame.list, frame.content = list, content

    -- plan
    frame.planTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.planTitle:SetPoint("TOPLEFT", 14, -(84 + ROWS * ROW_H))
    frame.planTitle:SetWidth(530)
    frame.planTitle:SetJustifyH("LEFT")
    frame.lines = {}
    for i = 1, 3 do
        local l = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        l:SetPoint("TOPLEFT", 22, -(106 + ROWS * ROW_H + (i - 1) * 18))
        l:SetWidth(520)
        l:SetJustifyH("LEFT")
        frame.lines[i] = l
    end
    frame.hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.hint:SetPoint("BOTTOMLEFT", 14, 44)
    frame.hint:SetWidth(530)
    frame.hint:SetJustifyH("LEFT")

    frame.buy = CreateFrame("Button", "WaylaidWiseBuyButton", frame, "UIPanelButtonTemplate")
    frame.buy:SetSize(420, 26)
    frame.buy:SetPoint("BOTTOMLEFT", 12, 12)
    frame.buy:SetScript("OnClick", function() ns.Buy.Click() end)

    frame.cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.cancel:SetSize(100, 26)
    frame.cancel:SetPoint("LEFT", frame.buy, "RIGHT", 8, 0)
    frame.cancel:SetText("Cancel")
    frame.cancel:SetScript("OnClick", function() ns.Buy.Cancel() end)

    frame:SetScript("OnShow", function() UI.Refresh() end)
    frame:Hide()
end

local function Place()
    local p = ns.db.settings.point
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

function UI.Show() if not frame then Build() end Place() frame:Show() UI.Refresh() end
function UI.Toggle() if frame and frame:IsShown() then frame:Hide() else UI.Show() end end

-- Under the AH window, in the row of addon buttons the AH addons share (AHButtons.lua).
AHButtonRow.Add("WaylaidWise", 3, "Waylaid Wise", "Waylaid Wise",
    "Which Waylaid Crate gets you Merchant's Favor cheapest right now, and buys it.", function() UI.Toggle() end)

local function FavorText(r) return r.guessed and (DIM .. "~" .. r.favor .. "|r") or tostring(r.favor) end

function UI.Refresh()
    if not (frame and frame:IsShown()) then return end
    local db = ns.db
    ranked = ns.Plan.Rank()
    local plan, best = ns.Plan.Current(), ns.Plan.Best()

    local priced, high = 0, 0
    for _, r in ipairs(ranked) do
        if r.per then priced = priced + 1 end
        if not r.usable then high = high + 1 end
    end
    local count = ("%d crates, %d priced%s"):format(#ranked, priced, high > 0 and (", " .. high .. " above your level") or "")
    local kind = db.scanKind == "full" and "full AH scan" or db.scanKind == "crates" and "crate scan" or nil
    frame.status:SetText((kind and ("Prices: %s, %s"):format(kind, ns.Ago(db.scanTime))
        or (WARN .. "No prices yet: open the Auction House.|r")) .. "\n" .. DIM .. count .. "|r")
    frame.filter:SetText(db.settings.usableOnly and "Usable only" or "All crates")
    local busy = ns.Prices.Scanning()
    frame.scan:SetEnabled(ns.ahOpen and not busy and not ns.Buy.Busy())
    frame.scan:SetText(busy and "Scanning..." or "Scan crates")

    frame.content:SetHeight(math.max(1, #ranked) * ROW_H)
    for i = 1, math.max(#ranked, #rows) do
        local r = ranked[i]
        local row = r and Row(i) or rows[i]
        row.result = r
        if r then
            local c = r.crate
            local chosen = plan and plan.crate.id == c.id
            row.bg:SetColorTexture(1, 0.82, 0, chosen and 0.12 or ((i % 2 == 0) and 0.03 or 0))
            local name = (c.made and "|cff1eff00" or "|cffffffff") .. c.name .. "|r"
            if not r.usable then name = name .. WARN .. " (level " .. c.level .. ")|r" end
            row.cells[1]:SetText(name)
            row.cells[2]:SetText(FavorText(r))
            row.cells[3]:SetText(r.fill and (r.fill.qty .. "x " .. ns.ItemName(r.fill.item)) or (DIM .. "none listed|r"))
            local q = r.quick and DIM .. "*|r" or ""
            row.cells[4]:SetText(r.total and (ns.Money(r.total) .. q) or (DIM .. (r.crateCost and "-" or "no crate") .. "|r"))
            row.cells[5]:SetText(r.per and ((best and best.crate.id == c.id and GOOD or "") .. ns.Money(r.per) .. "|r") or (DIM .. "-|r"))
            row:Show()
        else
            row:Hide()
        end
    end

    for _, l in ipairs(frame.lines) do l:SetText("") end
    if plan and plan.per then
        local tag = (best and best.crate.id == plan.crate.id) and (GOOD .. "best now|r") or (WARN .. "your pick|r: click it again or the green one to follow the best")
        frame.planTitle:SetText(("Plan: %s - %s per favor (%s favor) - %s"):format(plan.crate.name, ns.Money(plan.per),
            FavorText(plan), tag))
        local toBuy = 0
        for i, s in ipairs(ns.Plan.Steps(plan)) do
            local status
            if s.buy == 0 then status = GOOD .. "have " .. s.have .. "|r"
            elseif not s.cost then status = WARN .. "not enough listed|r"
            else
                toBuy = toBuy + s.cost
                status = ("buy %d for %s"):format(s.buy, ns.Money(s.cost)) .. (s.have > 0 and (DIM .. " (have " .. s.have .. ")|r") or "")
            end
            frame.lines[i]:SetText(("%dx %s: %s"):format(s.need, ns.Plan.StepName(s), status))
        end
        frame.lines[3]:SetText(("Still to buy: %s"):format(toBuy > 0 and ns.Money(toBuy) or (GOOD .. "nothing|r")))
        frame.hint:SetText(plan.quick and "* cheapest-listing price: Scan crates checks the real listings."
            or "Hover a crate for every way to fill it. Click one to plan it instead of the best.")
    else
        frame.planTitle:SetText("Plan: none yet")
        frame.hint:SetText("Open the Auction House: the crates and their ingredients are priced from it.")
    end

    local label, enabled = ns.Buy.Label()
    if label ~= lastLabel then
        log.debug("Buy button: %q (%s)", label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), enabled and "enabled" or "disabled")
        lastLabel = label
    end
    frame.buy:SetText(label)
    frame.buy:SetEnabled(enabled)
    frame.cancel:SetShown(ns.Buy.Busy())
end

ns.Listen("PRICES", UI.Refresh)
ns.Listen("STATE", UI.Refresh)
ns.On("GET_ITEM_INFO_RECEIVED", function()
    if frame and frame:IsShown() then ns.After(0.2, "NamesArrived", UI.Refresh) end
end)
