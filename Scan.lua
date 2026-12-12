-- Bags QoL: its own auction house prices.
-- A "Scan" button next to the auction house window reads the whole auction house at once
-- (C_AuctionHouse.ReplicateItems). The game allows that about once every 15 minutes per account.
-- Only the item, its buyout and the stack size are read - never a seller's or bidder's name.
local ADDON, ns = ...

local COOLDOWN = 15 * 60  -- seconds between two full scans
local SETTLE = 2          -- seconds without new data: the list is complete
local LIMIT = 30          -- seconds after the call: read whatever arrived
ns.OLD_DAYS = 3           -- a price older than this is shown as old

local function Store()
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.prices = BagsQoLDB.prices or {}
    return BagsQoLDB
end

-- The realm's name. On this client GetRealmName() can be empty: then the other realm functions,
-- and as a last resort the server number in your character's GUID ("Player-<server>-...").
function ns.Realm()
    local r = GetRealmName()
    if (not r or r == "") and GetNormalizedRealmName then r = GetNormalizedRealmName() end
    if not r or r == "" then r = select(2, UnitFullName("player")) end
    if not r or r == "" then
        local guid = UnitGUID("player")
        local server = guid and guid:match("^Player%-(%d+)%-")
        if server then r = "server" .. server end
    end
    return r or ""
end

local function BookKey()
    return ns.Realm() .. "-" .. (UnitFactionGroup("player") or "")
end

-- Older versions saved everything with an empty realm ("-Horde", "Name-"). Those prices were scanned by
-- the character saved as "Name-": when that character logs in, its data moves to the real realm.
local function MigrateOldRealm(db, faction)
    local realm = ns.Realm()
    if realm == "" then return end
    local old, key = "-" .. faction, realm .. "-" .. faction
    local me = UnitName("player")
    local c = db.chars and me and db.chars[me .. "-"]
    if not (c and c.class == select(2, UnitClass("player")) and c.faction == faction) then return end
    if db.prices and db.prices[old] and not db.prices[key] then db.prices[key] = db.prices[old] end
    if db.sales and db.sales[old] and not db.sales[key] then db.sales[key] = db.sales[old] end
    if db.prices then db.prices[old] = nil end
    if db.sales then db.sales[old] = nil end
    db.chars[me .. "-"] = nil
end

-- This realm and faction's prices: { at = time of the last scan, items = { [itemID] = { p = copper each, n = listed, t = time } } }
function ns.PriceBook()
    local db = Store()
    local faction = UnitFactionGroup("player")
    -- never create a book for an unknown faction ("-"): that would hide the real prices
    if not faction or ns.Realm() == "" then return { items = {} } end
    MigrateOldRealm(db, faction)
    local key = BookKey()
    db.prices[key] = db.prices[key] or { items = {} }
    return db.prices[key]
end

---------------------------------------------------------------------------
-- "Sold or expired": for the items you own, each scan remembers its auctions (stack size and price).
-- At the next scan, the auctions that are gone were sold or ran out. Only your items are kept,
-- so the saved file stays small.
---------------------------------------------------------------------------
local HISTORY_DAYS = 7        -- how far back the "sold or expired" count goes
local MAX_GAP = 48 * 3600     -- two scans further apart than this are not compared (every auction has expired)
local WATCH_DAYS = 14         -- an item not seen in your bags for this long is no longer followed

local function SalesBook()
    local db = Store()
    db.sales = db.sales or {}
    if not UnitFactionGroup("player") or ns.Realm() == "" then return {} end
    local key = BookKey()
    db.sales[key] = db.sales[key] or {}
    return db.sales[key]
end

-- the items to follow: what is in your bags now, plus what was followed recently
local function WatchList()
    local sales, now = SalesBook(), time()
    local C = C_Container
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or ((NUM_BAG_SLOTS or 4) + (NUM_REAGENTBAG_SLOTS or 0))
    for bag = 0, last do
        for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
            local info = C.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.isBound then
                local w = sales[info.itemID] or {}
                w.seen = now
                sales[info.itemID] = w
            end
        end
    end
    -- and what is in your bank (from the copy saved at the banker)
    local bank = BagsQoLDB and BagsQoLDB.banks and BagsQoLDB.banks[(UnitName("player") or "") .. "-" .. ns.Realm()]
    for _, s in ipairs(bank and bank.slots or {}) do
        if s.id and not s.bound then
            local w = sales[s.id] or {}
            w.seen = now
            sales[s.id] = w
        end
    end
    local watch = {}
    for id, w in pairs(sales) do
        if now - (w.seen or 0) > WATCH_DAYS * 86400 then
            sales[id] = nil
        else
            watch[id] = true
        end
    end
    return watch
end

-- after a scan: compare each followed item's auctions with the previous scan
local TREND_HOURS = 48 -- price history kept for the trend
local AVG_DAYS = 14    -- one price a day is kept this long, for the average
local AVG_MIN_DAYS = 2 -- days with a price, before the latest scan's, needed for an average

-- one more price for a day: w.days[day] = { s = sum, n = how many }
local function AddDayPrice(w, t, p)
    if not p then return end
    local day = math.floor(t / 86400)
    local d = w.days[day] or { s = 0, n = 0 }
    d.s, d.n = d.s + p, d.n + 1
    w.days[day] = d
end

local function CompareSales(snaps, watch, found)
    local sales, now = SalesBook(), time()
    for id in pairs(watch) do
        local w = sales[id]
        if w then
            -- price history: lowest price and quantity listed at each complete scan
            local f = found and found[id]
            w.hist = w.hist or {}
            if not w.days then
                w.days = {}
                for _, h in ipairs(w.hist) do AddDayPrice(w, h.t, h.p) end -- (from before averages were kept)
            end
            AddDayPrice(w, now, f and f.p)
            for day in pairs(w.days) do
                if day < math.floor(now / 86400) - AVG_DAYS then w.days[day] = nil end
            end
            table.insert(w.hist, { t = now, p = f and f.p or nil, n = f and f.n or 0 })
            for i = #w.hist, 1, -1 do
                if now - w.hist[i].t > TREND_HOURS * 3600 then table.remove(w.hist, i) end
            end
            local cur = snaps[id] or {}
            if w.snap and w.at and now - w.at <= MAX_GAP then
                local gone = 0
                for k, n in pairs(w.snap) do
                    local left = cur[k] or 0
                    if n > left then gone = gone + (n - left) end
                end
                w.log = w.log or {}
                table.insert(w.log, { from = w.at, t = now, n = gone })
            end
            w.snap, w.at = cur, now
            -- forget what is older than the history
            if w.log then
                for i = #w.log, 1, -1 do
                    if now - w.log[i].t > HISTORY_DAYS * 86400 then table.remove(w.log, i) end
                end
            end
        end
    end
end

-- Does it really sell? Auctions gone per day against auctions listed (both counted in auctions).
-- An auction that never sells still disappears when it expires (12-48 hours), so about one
-- "gone" a day per listed auction is what expiry alone gives: clearly more means buyers take
-- them before they expire, clearly less means they sit there.
-- { level = "fast" | "slow" | "rare", perDay, listed } or nil when the scans don't cover enough time.
local LIQ_MIN_HOURS = 12
function ns.Liquidity(itemID)
    local w = SalesBook()[itemID]
    if not (w and w.log and #w.log > 0 and w.snap) then return nil end
    local gone, covered = 0, 0
    for _, r in ipairs(w.log) do
        gone = gone + (r.n or 0)
        covered = covered + math.max(0, (r.t or 0) - (r.from or 0))
    end
    if covered < LIQ_MIN_HOURS * 3600 then return nil end
    local listed = 0
    for _, n in pairs(w.snap) do listed = listed + n end
    local perDay = gone / (covered / 86400)
    local ratio = perDay / math.max(listed, 1)
    local level
    if ratio >= 1.5 and perDay >= 1 then
        level = "fast"
    elseif ratio < 0.5 or perDay < 0.3 then
        level = "rare"
    else
        level = "slow"
    end
    return { level = level, perDay = perDay, listed = listed }
end

-- true when the next scan will compare this item (it was followed at a recent scan)
function ns.SalesPending(itemID)
    local w = SalesBook()[itemID]
    return (w and w.snap and w.at and (time() - w.at) <= MAX_GAP) and true or false
end

-- { gone = auctions gone, days = period covered } or nil when there is no comparison yet
function ns.SoldOrExpired(itemID)
    local w = SalesBook()[itemID]
    if not w or not w.log or #w.log == 0 then return nil end
    local gone, first = 0, nil
    for _, r in ipairs(w.log) do
        gone = gone + r.n
        if not first or r.from < first then first = r.from end
    end
    return { gone = gone, days = math.max(0, (time() - first) / 86400), scans = #w.log }
end

-- The average of the lowest price on the days before the latest scan's (every day counts the same):
-- { avg, days, fresh = the latest scan is less than a day old, pct = how far today's price is from it, nil when the latest scan is over a day old or
-- found none listed }, or nil when there aren't enough days yet.
function ns.AveragePrice(itemID)
    local w = SalesBook()[itemID]
    local last = w and w.days and w.hist and w.hist[#w.hist]
    if not last then return nil end
    local today, sum, n = math.floor(last.t / 86400), 0, 0
    local oldest = math.floor(time() / 86400) - AVG_DAYS -- (after weeks without scans: no average)
    for day, d in pairs(w.days) do
        if day < today and day >= oldest and d.n > 0 then sum, n = sum + d.s / d.n, n + 1 end
    end
    if n < AVG_MIN_DAYS or sum <= 0 then return nil end
    local out = { avg = sum / n, days = n, fresh = time() - last.t <= 86400 }
    if last.p and out.fresh then out.pct = (last.p - out.avg) / out.avg * 100 end
    return out
end
ns.GOOD_PCT = 15 -- this far over the average: a good time to sell (this far under: better wait)

-- How the price moved: { windows = { {h = 8, pct = 12}, ... }, listedFrom, listedTo, gone24 } or nil.
-- A window shows only when a scan was made close enough to that many hours before the latest one.
function ns.PriceTrend(itemID)
    local w = SalesBook()[itemID]
    local hist = w and w.hist
    if not hist or #hist < 2 then return nil end
    local last = hist[#hist]
    local out = { windows = {} }
    local function Near(hours)
        local target, best, bestGap = last.t - hours * 3600, nil, nil
        for i = 1, #hist - 1 do
            local h = hist[i]
            local age = last.t - h.t
            if age >= hours * 3600 * 0.6 and age <= hours * 3600 * 1.5 then
                local gap = math.abs(h.t - target)
                if not bestGap or gap < bestGap then best, bestGap = h, gap end
            end
        end
        return best
    end
    for _, hours in ipairs({ 8, 12, 24 }) do
        local old = Near(hours)
        if old and old.p and last.p and old.p > 0 then
            out.windows[#out.windows + 1] = { h = hours, pct = (last.p - old.p) / old.p * 100 }
        end
    end
    local day = Near(24)
    if day then out.listedFrom, out.listedTo = day.n or 0, last.n or 0 end
    if w.log then
        local gone, now = 0, time()
        for _, r in ipairs(w.log) do
            if now - r.t <= 24 * 3600 then gone = gone + r.n end
        end
        out.gone24 = gone
    end
    if #out.windows == 0 and not out.listedFrom then return nil end
    return out
end

function ns.CooldownLeft()
    local last = Store().lastScanCall or 0
    return math.max(0, COOLDOWN - (time() - last))
end

---------------------------------------------------------------------------
-- The scan
---------------------------------------------------------------------------
local A = C_AuctionHouse
local scan -- nil when idle
local button

local function SetStatus(text)
    if not button or button.status == text then return end
    button.status = text
    button:SetText(text)
    if button.isTab and PanelTemplates_TabResize then PanelTemplates_TabResize(button, 20, nil, 70) end
end

local function Num(n)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end

local doneText, doneUntil -- the result, shown for a few seconds after a scan

-- "3h 23m", "12m", "2 days"
local function Ago(seconds)
    if seconds >= 2 * 86400 then return ("%d days"):format(math.floor(seconds / 86400)) end
    local h, m = math.floor(seconds / 3600), math.floor(seconds / 60) % 60
    if h > 0 then return ("%dh %dm"):format(h, m) end
    return ("%dm"):format(m)
end

-- Your different items (in your bags, quest items left out) and how many of them the last scan found listed
local function YourItemsListed(book)
    local C = C_Container
    local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or ((NUM_BAG_SLOTS or 4) + (NUM_REAGENTBAG_SLOTS or 0))
    local seen, mine, listed = {}, 0, 0
    for bag = 0, last do
        for slot = 1, (C.GetContainerNumSlots(bag) or 0) do
            local info = C.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id and not seen[id] and not info.isBound then
                seen[id] = true
                local classID = select(6, C_Item.GetItemInfoInstant(id))
                if classID ~= 12 then
                    mine = mine + 1
                    local e = book.items[id]
                    if e and e.t and book.at and e.t >= book.at then listed = listed + 1 end
                end
            end
        end
    end
    return mine, listed
end

local function UpdateButton()
    if not button then return end
    if scan then return end
    if doneUntil and GetTime() < doneUntil then
        SetStatus(doneText)
        button:SetAlpha(1)
        return
    end
    local left = ns.CooldownLeft()
    if left > 0 then
        SetStatus(("Next scan in %d:%02d"):format(math.floor(left / 60), left % 60))
        button:SetAlpha(0.6)
    else
        SetStatus("Bags QoL: Scan")
        button:SetAlpha(1)
    end
end

local function Finish(found, rows, snaps, watch)
    local book = ns.PriceBook()

    local now = time()
    local count = 0
    for id, e in pairs(found) do
        book.items[id] = { p = e.p, n = e.n, t = now }
        count = count + 1
    end
    -- compare with the previous scan only when this one is complete: a cut-short scan (window closed while
    -- reading, data still arriving, many fewer rows than last time) would count every auction as gone
    if snaps and watch and count > 0 and not (scan and (scan.closed or scan.partial))
        and rows >= 0.8 * (book.lastRows or 0) then
        CompareSales(snaps, watch, found)
    end
    -- items not listed now keep their old price and date, so you can see how old it is
    if count > 0 then
        book.at, book.lastCount, book.lastRows = now, count, rows
        if ns.StopGlow then ns.StopGlow() end -- fresh prices: no more reminder
    end
    scan = nil
    if count > 0 then
        doneText = ("Done: %s prices"):format(Num(count))
        print(("|cffd4a84bBags QoL|r: auction house scanned - prices of %s items from %s auctions. The game allows the next full scan in 15 minutes."):format(Num(count), Num(rows)))
    else
        doneText = "Nothing received"
        print("|cffd4a84bBags QoL|r: the auction house sent nothing. It allows a full scan about once every 15 minutes: try again later.")
    end
    doneUntil = GetTime() + 8
    UpdateButton()
    if ns.ForgetContext then ns.ForgetContext() end
    if ns.Refresh then ns.Refresh(true) end
end

---------------------------------------------------------------------------
-- Reading: as many rows as fit in a few milliseconds each frame, so the game stays smooth
---------------------------------------------------------------------------
local BUDGET_MS = 4   -- time spent reading per frame
local BLOCK = 250     -- rows read between two clock checks
local GetRow = A and A.GetReplicateItemInfo

local function ReadRows(s, from, to)
    local found = s.found
    for i = from, to do
        s.pos = i -- the row being read: if it fails, reading resumes after it
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetRow(i)
        if itemID and buyout and buyout > 0 and count and count > 0 then
            local unit = buyout / count
            if s.watch[itemID] then
                local snap = s.snaps[itemID]
                if not snap then snap = {}; s.snaps[itemID] = snap end
                local k = count .. ":" .. buyout
                snap[k] = (snap[k] or 0) + 1
            end
            local e = found[itemID]
            if not e then
                found[itemID] = { p = unit, n = count }
            else
                if unit < e.p then e.p = unit end
                e.n = e.n + count
            end
        end
    end
end

-- a row that fails is skipped and reading goes on after it (rows already read are not read twice)
local function ReadRowsSafe(s, from, to)
    local start = from
    while start <= to do
        s.pos = start
        if pcall(ReadRows, s, start, to) then return end
        start = s.pos + 1
    end
end

local reader = CreateFrame("Frame")
reader:Hide()
reader:SetScript("OnUpdate", function(self)
    local s = scan
    if not s then self:Hide() return end
    local start = debugprofilestop()
    while s.i < s.n and debugprofilestop() - start < BUDGET_MS do
        local last = math.min(s.i + BLOCK - 1, s.n - 1)
        ReadRowsSafe(s, s.i, last)
        s.i = last + 1
    end
    SetStatus(("Reading %d%%"):format(math.floor(s.i / s.n * 100)))
    if s.i >= s.n then
        self:Hide()
        for _, e in pairs(s.found) do e.p = math.floor(e.p + 0.5) end
        Finish(s.found, s.n, s.snaps, s.watch)
    end
end)

local function StartReading()
    local s = scan
    if not s or s.reading then return end
    local ok, n = pcall(A.GetNumReplicateItems)
    n = ok and tonumber(n) or 0
    if n <= 0 then Finish({}, 0) return end
    s.reading, s.n, s.i, s.found = true, n, 0, {}
    s.watch, s.snaps = WatchList(), {}
    SetStatus("Reading 0%")
    reader:Show()
end

---------------------------------------------------------------------------
-- Old prices: when you open the auction house and the last scan is older than OLD_DAYS (or there is
-- none), one line in chat and the Scan button glows, until you scan or close the auction house.
---------------------------------------------------------------------------
local function Glow(on)
    if not button then return end
    if on and not button.zGlow then
        local g = button:CreateTexture(nil, "OVERLAY")
        g:SetTexture("Interface\\Buttons\\UI-Panel-Button-Glow")
        g:SetTexCoord(0, 0.75, 0, 0.609375)
        g:SetBlendMode("ADD")
        g:SetPoint("TOPLEFT", -10, 8)
        g:SetPoint("BOTTOMRIGHT", 10, -8)
        g:SetVertexColor(1, 0.8, 0.3)
        local anim = g:CreateAnimationGroup()
        anim:SetLooping("BOUNCE")
        local a = anim:CreateAnimation("Alpha")
        a:SetFromAlpha(0.25)
        a:SetToAlpha(1)
        a:SetDuration(0.8)
        button.zGlow, button.zGlowAnim = g, anim
    end
    if not button.zGlow then return end
    button.zGlow:SetShown(on)
    if on then button.zGlowAnim:Play() else button.zGlowAnim:Stop() end
end

function ns.StopGlow() Glow(false) end

function ns.RemindOldPrices()
    if scan then Glow(false) return end -- a scan is already running
    local book = ns.PriceBook()
    local days = book.at and (time() - book.at) / 86400
    if days and days <= ns.OLD_DAYS then Glow(false) return end
    if days then
        print(("|cffd4a84bBags QoL|r: your auction prices are %d days old: press Scan (the tab under this window)."):format(math.floor(days)))
    else
        print("|cffd4a84bBags QoL|r: no auction prices yet: press Scan (the tab under this window) to read them.")
    end
    Glow(true)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "REPLICATE_ITEM_LIST_UPDATE" and scan and not scan.reading then
        scan.lastData = GetTime()
    elseif event == "AUCTION_HOUSE_SHOW" then
        ns.MakeScanButton()
        if ns.RemindOldPrices then pcall(ns.RemindOldPrices) end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        if ns.StopGlow then ns.StopGlow() end
        if scan and not scan.reading then scan = nil end
        if scan and scan.reading then scan.closed = true end
    end
end)
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")

-- Waiting: shows the seconds and how many auctions arrived so far; reads them when no more come (or at the limit)
local waiter = CreateFrame("Frame")
waiter:Hide()
local waitTick = 0
waiter:SetScript("OnUpdate", function(self, elapsed)
    local s = scan
    if not s or s.reading then self:Hide() return end
    local now = GetTime()
    if (s.lastData and now - s.lastData >= SETTLE) or now - s.started >= LIMIT then
        self:Hide()
        -- stopped by the time limit while data was still coming: prices yes, sold-or-expired no
        if not (s.lastData and now - s.lastData >= SETTLE) then s.partial = true end
        StartReading()
        return
    end
    waitTick = waitTick + elapsed
    if waitTick >= 0.25 then
        waitTick = 0
        local ok, n = pcall(A.GetNumReplicateItems)
        n = ok and tonumber(n) or 0
        if n > 0 then
            SetStatus(("Receiving %s auctions..."):format(Num(n)))
        else
            SetStatus(("Waiting for the auction house... %ds"):format(math.floor(now - s.started)))
        end
    end
end)

function ns.StartScan()
    if scan then return end
    if not (A and A.ReplicateItems and A.GetNumReplicateItems and A.GetReplicateItemInfo) then
        print("|cffd4a84bBags QoL|r: this game client can't read the whole auction house.")
        return
    end
    local left = ns.CooldownLeft()
    if left > 0 then
        print(("|cffd4a84bBags QoL|r: the auction house allows a full scan about once every 15 minutes. Try again in %d:%02d."):format(math.floor(left / 60), left % 60))
        return
    end
    scan = { started = GetTime() }
    if ns.StopGlow then ns.StopGlow() end
    SetStatus("Waiting for the auction house...")
    local ok = pcall(A.ReplicateItems)
    if not ok then
        scan = nil
        print("|cffd4a84bBags QoL|r: the auction house refused the scan. Try again later.")
        UpdateButton()
        return
    end
    Store().lastScanCall = time() -- the 15 minutes start only when the request really went out
    waiter:Show()
end

---------------------------------------------------------------------------
-- The button: a tab like the others under the auction house window (Buy, Sell, Auctions...),
-- placed after the last one. It doesn't open a page: it starts the scan.
---------------------------------------------------------------------------
-- the rightmost tab under the window (the game's and other addons' tabs)
local function LastTab(parent)
    local bottom = parent:GetBottom()
    if not bottom then return nil end
    local left, rightEdge = parent:GetLeft(), parent:GetRight()
    local best, bestRight
    local function Check(child)
        if child ~= button and child:IsShown() and child:IsObjectType("Button") then
            local top, l, right = child:GetTop(), child:GetLeft(), child:GetRight()
            -- a tab hangs below the window: its top is near the window's bottom edge
            if top and l and right and math.abs(top - bottom) < 12 and l >= left - 5 and l <= rightEdge
                and (not bestRight or right > bestRight) then
                best, bestRight = child, right
            end
        end
    end
    -- protected game frames can't be read by addons: skip them, and never let one frame break the search
    local function SafeCheck(child, sameScale)
        if child.IsForbidden and child:IsForbidden() then return end
        pcall(function()
            if not sameScale or child:GetEffectiveScale() == parent:GetEffectiveScale() then Check(child) end
        end)
    end
    for _, child in ipairs({ parent:GetChildren() }) do SafeCheck(child, false) end
    -- some addons parent their tab elsewhere: look at the top-level frames too
    for _, child in ipairs({ UIParent:GetChildren() }) do SafeCheck(child, true) end
    return best
end

-- true if frame is placed (directly or through others) relative to target: anchoring target to it
-- would make a loop, which the game refuses
local function AnchoredTo(frame, target, depth)
    depth = depth or 0
    if depth > 20 or not frame or not frame.GetNumPoints then return false end
    local ok, n = pcall(frame.GetNumPoints, frame)
    if not ok or not n then return false end
    for i = 1, n do
        local _, rel = frame:GetPoint(i)
        if rel == target or (rel and AnchoredTo(rel, target, depth + 1)) then return true end
    end
    return false
end

local function PlaceButton(parent)
    if not button then return end
    local last = LastTab(parent)
    if last and AnchoredTo(last, button) then last = nil end -- another addon's tab placed after ours
    -- (if the place to the right of the tabs is taken by a tab hanging on ours, stay where we are)
    if not last and button:GetNumPoints() > 0 then
        local _, rel = button:GetPoint(1)
        if rel and rel ~= parent then return end
    end
    button:ClearAllPoints()
    local ok = last and pcall(button.SetPoint, button, "TOPLEFT", last, "TOPRIGHT", 3, 0)
    if not ok then
        button:ClearAllPoints()
        button:SetPoint("TOPRIGHT", parent, "BOTTOMRIGHT", -10, 2)
    end
end

function ns.MakeScanButton()
    local parent = _G.AuctionHouseFrame or _G.AuctionFrame
    if not parent then return end
    if not button then
        local ok, b = pcall(CreateFrame, "Button", "BagsQoLScanButton", parent, "AuctionHouseFrameDisplayModeTabTemplate")
        if ok and b then
            button = b
            button.isTab = true
            if PanelTemplates_DeselectTab then PanelTemplates_DeselectTab(button) end
        else
            -- no tab template on this client: a plain button in the same place
            button = CreateFrame("Button", "BagsQoLScanButton", parent, "UIPanelButtonTemplate")
            button:SetSize(150, 22)
        end
        button:SetScript("OnClick", function() ns.StartScan() end)
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Bags QoL: Scan", 1, 1, 1)
            GameTooltip:AddLine("Reads the whole auction house at once: the lowest price of every item and how many are listed. It takes a few seconds.", 0.8, 0.8, 0.8, true)
            GameTooltip:AddLine("The game allows it about once every 15 minutes.", 0.8, 0.8, 0.8, true)
            local book = ns.PriceBook()
            GameTooltip:AddLine(" ")
            if book.at then
                GameTooltip:AddLine(("Last scan %s ago: %s items on the auction house."):format(Ago(time() - book.at), Num(book.lastCount or 0)), 0.6, 0.8, 1, true)
                local mine, listed = YourItemsListed(book)
                if mine > 0 then
                    GameTooltip:AddLine(("%s of your %s items were listed."):format(Num(listed), Num(mine)), 0.6, 0.8, 1, true)
                end
                local total = 0
                for _ in pairs(book.items) do total = total + 1 end
                GameTooltip:AddLine(("%s prices remembered in total."):format(Num(total)), 0.6, 0.8, 1, true)
            else
                GameTooltip:AddLine("No scan yet.", 1, 0.5, 0.3)
            end
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- the countdown on the button
        local wait = 0
        button:SetScript("OnUpdate", function(_, elapsed)
            wait = wait + elapsed
            if wait >= 1 then wait = 0 UpdateButton() end
        end)
    end
    button:Show()
    UpdateButton()
    -- other addons add their tabs when the window opens: place ours after them
    PlaceButton(parent)
    C_Timer.After(0.3, function() PlaceButton(parent) end)
    C_Timer.After(1.0, function() PlaceButton(parent) end)
end
