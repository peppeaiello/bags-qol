-- Bags QoL: its own auction house prices.
-- A "Scan" button next to the auction house window reads the whole auction house at once
-- (C_AuctionHouse.ReplicateItems). The game allows that about once every 15 minutes per account.
-- Only the item, its buyout and the stack size are read - never a seller's or bidder's name.
local ADDON, ns = ...

local COOLDOWN = 15 * 60  -- seconds between two full scans
-- The list arrives in pieces for a good while (hundreds of thousands of auctions): it's complete when the number
-- of auctions stops growing.
local SETTLE = 8          -- seconds without growth (and 2 without the game's event): the list is complete
local STILL = 20          -- seconds without growth, whatever the game's event says
local NOTHING = 30        -- seconds after the call without a single auction: nothing is coming
local LIMIT = 240         -- seconds after the call: read whatever arrived
ns.OLD_DAYS = 3           -- a price older than this is shown as old

local function Store()
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.prices = BagsQoLDB.prices or {}
    return BagsQoLDB
end

-- What tells two characters with the same name apart, used in the keys of what is saved per character.
-- On WoW Forever it's the character's SURNAME (UnitFullName's second name), not a realm: two characters of
-- one server have different ones. For the server itself (auction prices) see ns.ServerId.
-- The surname comes first: GetRealmName() is empty at times and the server's name at others.
function ns.Realm()
    local r = select(2, UnitFullName("player"))
    if not r or r == "" then r = GetRealmName() end
    if (not r or r == "") and GetNormalizedRealmName then r = GetNormalizedRealmName() end
    if not r or r == "" then
        local guid = UnitGUID("player")
        local server = guid and guid:match("^Player%-(%d+)%-")
        if server then r = "server" .. server end
    end
    return r or ""
end

-- The server you play on: "<region>:<number>", the number from your character's GUID ("Player-6938-...").
-- All your characters of one server share it, and its auction house. nil while the game doesn't know it yet.
local serverId
function ns.ServerId()
    if not serverId then
        local guid = UnitGUID("player")
        local n = guid and guid:match("^Player%-(%d+)%-")
        if n then serverId = (GetCurrentRegion and GetCurrentRegion() or 0) .. ":" .. n end
    end
    return serverId
end

-- the key of this server and faction's prices and sales, or nil when they aren't known yet
local function BookKey()
    local server, faction = ns.ServerId(), UnitFactionGroup("player")
    return server and faction and (server .. "-" .. faction) or nil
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

-- Up to 1.4.2 prices and sales were saved under the character's surname, so each of your characters had its
-- own. When a character logs in, its old ones join those of its server (further down, after the sales).
local JoinServerBooks
local joinedNames = {} -- old names already looked for in this session

-- this character's bags, bank and professions saved as "Name-<server's name>": now "Name-Surname"
local function RenameMe(db, oldRealm)
    local me = UnitName("player")
    if not me then return end
    local old, key = me .. "-" .. oldRealm, me .. "-" .. ns.Realm()
    local c = (db.inv and db.inv[old]) or (db.chars and db.chars[old])
    -- (a character of yours with the same name and another class may have saved it)
    if not (c and c.class == select(2, UnitClass("player"))) then return end
    local inv, banks, chars = db.inv or {}, db.banks or {}, db.chars or {}
    local o, n = inv[old], inv[key]
    if o and n then
        -- both exist: the newest bags of the two, and the old bank only when there is no new one
        local bn = banks[key]
        if o.bank and not n.bank and not bn then n.bank = o.bank end
        if o.bagsCopy and (not n.bagsCopy or (o.bagsCopy.t or 0) > (n.bagsCopy.t or 0)) then
            n.bagsCopy, n.money, n.bags = o.bagsCopy, o.money, o.bags or n.bags
        end
        n.bags = n.bags or o.bags
    elseif o then
        o.realm = ns.Realm()
        inv[key] = o
    end
    inv[old] = nil
    banks[key] = banks[key] or banks[old]
    banks[old] = nil
    local co = chars[old]
    if co and co.class == c.class then
        if not chars[key] or (co.t or 0) > (chars[key].t or 0) then chars[key] = co end
        chars[old] = nil
    end
    if chars[key] then chars[key].realm = ns.Realm() end
end

-- This server and faction's prices: { at = time of the last scan, items = { [itemID] = { p = copper each, n = listed, t = time } } }
function ns.PriceBook()
    local db = Store()
    local faction = UnitFactionGroup("player")
    -- never create a book for an unknown faction or server: that would hide the real prices
    local key = BookKey()
    if not key then return { items = {} } end
    -- the old books join once the surname is known (it can come a little after the rest at login)
    local surname = select(2, UnitFullName("player"))
    if surname == "" then surname = nil end
    if surname and not joinedNames[surname] then
        joinedNames[surname] = true
        MigrateOldRealm(db, faction)
        JoinServerBooks(db, surname .. "-" .. faction, key)
    end
    -- saved at a time when the game gave the server instead of the surname
    for _, name in ipairs({ GetRealmName() or "", GetNormalizedRealmName and GetNormalizedRealmName() or "",
            "server" .. ns.ServerId():match(":(%d+)$") }) do
        if name ~= "" and name ~= surname then
            if not joinedNames[name] then
                joinedNames[name] = true
                JoinServerBooks(db, name .. "-" .. faction, key)
            end
            if surname and joinedNames[name] ~= "renamed" then
                joinedNames[name] = "renamed"
                RenameMe(db, name)
            end
        end
    end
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
    local key = BookKey()
    if not key then return {} end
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

-- from: the old key (the character's surname), to: its server's. Prices: the newest of each item.
-- Sales: the price history of both; for what was sold, the log that covers more time (adding both would
-- count the same auctions twice), and the latest list of auctions to compare the next scan with.
local function LogCover(w) -- seconds of the last days its log covers
    local sum, now = 0, time()
    for _, r in ipairs(w.log or {}) do
        if now - (r.t or 0) <= HISTORY_DAYS * 86400 then sum = sum + math.max(0, (r.t or 0) - (r.from or 0)) end
    end
    return sum
end

function JoinServerBooks(db, from, to)
    if from == to then return end
    local old = db.prices and db.prices[from]
    if type(old) == "table" then
        local new = db.prices[to]
        if type(new) ~= "table" then
            db.prices[to] = old
        else
            new.items = new.items or {}
            for id, e in pairs(old.items or {}) do
                local have = new.items[id]
                if type(e) == "table" and (type(have) ~= "table" or (e.t or 0) > (have.t or 0)) then new.items[id] = e end
            end
            if (old.at or 0) > (new.at or 0) then
                new.at, new.lastCount, new.lastRows = old.at, old.lastCount, old.lastRows
            end
        end
        db.prices[from] = nil
    end
    old = db.sales and db.sales[from]
    if type(old) == "table" then
        local new = db.sales[to]
        if type(new) ~= "table" then
            db.sales[to] = old
        else
            for id, a in pairs(old) do
                local b = new[id]
                if type(b) ~= "table" then
                    new[id] = a
                elseif type(a) == "table" then
                    for _, w in ipairs({ a, b }) do
                        w.hist = w.hist or {}
                        if not w.days then
                            w.days = {}
                            for _, h in ipairs(w.hist) do AddDayPrice(w, h.t, h.p) end
                        end
                    end
                    for _, h in ipairs(a.hist) do table.insert(b.hist, h) end
                    table.sort(b.hist, function(x, y) return (x.t or 0) < (y.t or 0) end)
                    for day, d in pairs(a.days) do
                        local have = b.days[day]
                        if have then have.s, have.n = have.s + d.s, have.n + d.n else b.days[day] = d end
                    end
                    if LogCover(a) > LogCover(b) then b.log = a.log end
                    if (a.at or 0) > (b.at or 0) then b.at, b.snap = a.at, a.snap end
                    b.seen = math.max(a.seen or 0, b.seen or 0)
                end
            end
        end
        db.sales[from] = nil
    end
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
        book.at, book.lastCount = now, count
        if not (scan and (scan.partial or scan.closed)) then
            book.lastRows = rows -- (how long a whole list is: a cut one doesn't count)
        else
            print("|cffd4a84bBags QoL|r: the list was cut short, so this scan doesn't count for price history. Keep the auction house open until it says Done.")
        end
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
        if not itemID then s.missed = s.missed + 1 end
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
        s.missed = s.missed + 1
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
        if s.missed > s.n * 0.05 then s.partial = true end -- rows the game didn't give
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
    s.reading, s.n, s.i, s.found, s.missed = true, n, 0, {}, 0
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
        if scan and not scan.reading then
            scan = nil
            print("|cffd4a84bBags QoL|r: scan stopped, because the auction house was closed before the whole list arrived.")
        end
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
    waitTick = waitTick + elapsed
    if waitTick < 0.25 then return end
    waitTick = 0
    local now = GetTime()
    local ok, n = pcall(A.GetNumReplicateItems)
    n = ok and tonumber(n) or 0
    if n ~= s.count then
        s.count = n
        s.grownAt = n > 0 and now or nil
    end
    local grown = s.grownAt and now - s.grownAt
    local done = grown and (grown >= STILL or (grown >= SETTLE and now - (s.lastData or 0) >= 2))
    local nothing = not grown and now - math.max(s.started, s.lastData or 0) >= NOTHING
    if done or nothing or now - s.started >= LIMIT then
        self:Hide()
        if not grown then Finish({}, 0) return end -- nothing new came: never read the old list
        -- stopped by the time limit while data was still coming: prices yes, price history no
        if not done then s.partial = true end
        StartReading()
        return
    end
    if grown then
        SetStatus(("Receiving %s auctions..."):format(Num(n)))
    else
        SetStatus(("Waiting for the auction house... %ds"):format(math.floor(now - s.started)))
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
    -- an earlier scan's list (ours or another addon's) is still there: only a change of its size means new data
    local okN, before = pcall(A.GetNumReplicateItems)
    scan = { started = GetTime(), count = okN and tonumber(before) or 0 }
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
            GameTooltip:AddLine("Reads the whole auction house at once: the lowest price of every item and how many are listed. It takes about a minute: keep the auction house open until it says Done.", 0.8, 0.8, 0.8, true)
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

---------------------------------------------------------------------------
-- TEST ONLY (/qb bridge): do hidden addon messages pass through a channel on this server?
-- Joins a channel of its own, sends one message and waits for it to come back, then sends a few at once to see
-- how many the game lets through. Nothing about your items, gold or prices is sent: only a random number.
-- Nothing here runs until you type the command. /qb bridge off leaves the channel.
---------------------------------------------------------------------------
do
    local PREFIX, CHANNEL, BURST = "BagsQoLTest", "BagsQoLTest", 12
    local run               -- the test going on
    local listening = false -- in the channel, answering another player's test
    local leaving = false   -- for 3 seconds after /qb bridge off
    local lastAnswer = -100

    local function Say(text) print("|cffd4a84bBags QoL test|r: " .. text) end

    local function Secret(v) return issecretvalue and issecretvalue(v) or false end

    local function ChannelId()
        local id = GetChannelName(CHANNEL)
        if Secret(id) or type(id) ~= "number" or id <= 0 then return nil end
        return id
    end

    -- why messages can't be sent now, or nil
    local function Blocked()
        if InCombatLockdown() then return "you are in combat" end
        local lockdown = C_ChatInfo.InChatMessagingLockdown
        if lockdown then
            local ok, on = pcall(lockdown)
            if not ok or Secret(on) or on == true then return "the game is blocking chat messages right now" end
        end
    end

    -- true when the game took the message; and its answer in words
    local function Send(text)
        local id = ChannelId()
        if not id then return false, "not in the channel" end
        local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, text, "CHANNEL", id)
        if not ok then return false, "error: " .. tostring(result) end
        if result == nil or result == true or result == 0 then return true, "accepted" end
        for name, value in pairs(Enum and Enum.SendAddonMessageResult or {}) do
            if value == result then return false, name .. " (" .. tostring(result) .. ")" end
        end
        return false, tostring(result)
    end

    local events = CreateFrame("Frame")
    events:SetScript("OnEvent", function(_, _, prefix, text, kind, sender)
        if Secret(prefix) or Secret(text) or Secret(kind) or Secret(sender) then
            if run then run.secret = true end
            return
        end
        if prefix ~= PREFIX or kind ~= "CHANNEL" or type(text) ~= "string" then return end
        local what, id, n = text:match("^(%u) (%d+) (%d+)$")
        if not what then return end
        n = tonumber(n)
        if what == "T" and run and id == run.id then
            -- our own message came back
            if n == 0 then
                run.back = run.back or GetTime()
            else
                run.burstBack = run.burstBack + 1
            end
        elseif what == "T" and n == 0 then
            Say(("message received from another player: %s."):format(tostring(sender)))
            if GetTime() - lastAnswer >= 10 and not Blocked() then
                lastAnswer = GetTime()
                Send(("R %s 0"):format(id))
            end
        elseif what == "R" and run and id == run.id then
            Say(("|cff40ff40%s received your message and answered.|r"):format(tostring(sender)))
        end
    end)

    local function Finish()
        run.done = true
        Say("finished. You stay in the channel, so another player can try too (after a /reload, type /qb bridge again). /qb bridge off leaves it.")
    end

    local function Burst(r)
        if run ~= r then return end
        local taken, refused = 0, nil
        r.secret = nil
        for i = 1, BURST do
            local ok, why = Send(("T %s %d"):format(r.id, i))
            if ok then taken = taken + 1 else refused = refused or why end
        end
        C_Timer.After(6, function()
            if run ~= r then return end
            Say(("3/3 %d messages at once: the game accepted %d, came back %d.%s%s"):format(
                BURST, taken, r.burstBack, refused and (" The first refusal: " .. refused .. ".") or "",
                r.secret and " Some addon messages arrived hidden by the game." or ""))
            Finish()
        end)
    end

    local function First(r, try)
        if run ~= r then return end
        local ok, answer = Send(("T %s 0"):format(r.id))
        if ok then r.sentAt = r.sentAt or GetTime() end
        C_Timer.After(5, function()
            if run ~= r then return end
            if r.back then
                Say(("2/3 |cff40ff40the message came back|r after %.1f seconds: hidden messages work here."):format(r.back - (r.sentAt or r.back)))
                Burst(r)
            elseif try < 2 then
                First(r, try + 1) -- right after joining the game can refuse the first one
            else
                Say(("2/3 |cffff5050the message did not come back|r. The game's answer: %s.%s"):format(
                    answer, r.secret and " Some addon messages arrived hidden by the game." or ""))
                Finish()
            end
        end)
    end

    local function WaitForChannel(r, tries)
        if run ~= r then return end
        if ChannelId() then
            Say(("1/3 joined the channel %s (number %d)."):format(CHANNEL, ChannelId()))
            C_Timer.After(2, function() First(r, 1) end)
        elseif tries <= 0 then
            Say("1/3 |cffff5050the game did not let the addon join the channel|r (too many channels, or blocked).")
            run.done = true
        else
            C_Timer.After(0.5, function() WaitForChannel(r, tries - 1) end)
        end
    end

    function ns.BridgeTest(off)
        if leaving then Say("leaving the channel, try again in a few seconds.") return end
        if off then
            local why = Blocked()
            if why then Say("can't leave the channel now: " .. why .. ".") return end
            run, listening = nil, false
            events:UnregisterEvent("CHAT_MSG_ADDON")
            leaving = true
            if ChannelId() then pcall(LeaveChannelByName, CHANNEL) end
            -- joining and leaving take a moment: look again before saying it's done
            C_Timer.After(2, function()
                if ChannelId() then pcall(LeaveChannelByName, CHANNEL) end
                C_Timer.After(1, function()
                    leaving = false
                    Say(ChannelId() and "still in the channel: type /qb bridge off again." or "off, channel left.")
                end)
            end)
            return
        end
        if run and not run.done then Say("already running, wait for it to finish.") return end
        if not (C_ChatInfo and C_ChatInfo.SendAddonMessage and C_ChatInfo.RegisterAddonMessagePrefix and JoinTemporaryChannel) then
            Say("this game client has no addon messages.")
            return
        end
        if (IsTrialAccount and IsTrialAccount()) or (IsVeteranTrialAccount and IsVeteranTrialAccount()) then
            Say("trial accounts can't send addon messages.")
            return
        end
        local why = Blocked()
        if why then Say("can't start: " .. why .. ".") return end
        if not listening then
            C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
            local registered = C_ChatInfo.IsAddonMessagePrefixRegistered
            if registered and not registered(PREFIX) then
                Say("the game refused the addon's message name (too many addons using messages).")
                return
            end
            events:RegisterEvent("CHAT_MSG_ADDON")
            listening = true
        end
        run = { id = tostring(math.random(100000, 999999)), burstBack = 0 }
        Say("started, it takes about 20 seconds.")
        if not ChannelId() then pcall(JoinTemporaryChannel, CHANNEL) end
        WaitForChannel(run, 30)
    end
end
