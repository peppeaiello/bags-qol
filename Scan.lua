-- Bags QoL: its own auction house prices.
-- A "Scan" button next to the auction house window reads the whole auction house at once
-- (C_AuctionHouse.ReplicateItems). The game allows that about once every 15 minutes per account.
-- Only the item, its buyout and the stack size are read - never a seller's or bidder's name.
local ADDON, ns = ...

local COOLDOWN = 15 * 60  -- seconds between two full scans
-- The list arrives in pieces for a good while (hundreds of thousands of auctions): it's complete when the number
-- of auctions stops growing.
local SETTLE = 20         -- seconds without growth: the list is complete (the server pauses now and then)
local SHORT_SETTLE = 60   -- the same when it's much shorter than the last one: more is probably coming
local SHORT = 0.8         -- "much shorter": under this share of the last complete list
local SHORT_DAYS = 3      -- how long the length of a short list is remembered
local SHRUNK_HOURS = 3    -- ...and how far from the time of day it was seen at
local NOTHING = 60        -- seconds after the call without a single auction: nothing is coming
local LIMIT = 300         -- seconds after the call: read whatever arrived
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

-- The price of an item, from all its auctions: the cheapest ones, up to 5% of the units listed, are skipped,
-- so one or two pieces thrown in for a few coppers don't hide what it really sells for (with fewer than
-- 20 units listed it's simply the lowest). units: { [copper each] = how many }, n: units in all.
local SKIP_SHARE = 0.05
local function MarketPrice(units, n)
    local prices = {}
    for p in pairs(units) do prices[#prices + 1] = p end
    table.sort(prices)
    local seen = 0
    for _, p in ipairs(prices) do
        seen = seen + units[p]
        if seen > n * SKIP_SHARE then return p end
    end
    return prices[#prices]
end

-- the same from a saved list of auctions: { ["stack:buyout"] = how many } -> price, units listed
local function SnapPrice(snap)
    local units, n = {}, 0
    for k, many in pairs(snap) do
        local count, buyout = k:match("^(%d+):(%d+)$")
        count, buyout = tonumber(count), tonumber(buyout)
        if count and count > 0 then
            local p = math.floor(buyout / count + 0.5)
            units[p] = (units[p] or 0) + count * many
            n = n + count * many
        end
    end
    if n > 0 then return MarketPrice(units, n), n end
    return nil, 0
end
ns.MarketPrice, ns.SnapPrice = MarketPrice, SnapPrice

-- This server and faction's prices: { at = time of the last scan, items = { [itemID] = { p = copper each, n = listed, t = time } },
-- versions = { ["itemID:version"] = the same, for gear that comes in versions: see ns.Version } }
-- (an item's u = true: that scan couldn't tell how many of each version are listed)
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
    -- and what your other characters of this server and faction carry (from the copies saved when you last
    -- played them): one scan follows the prices for all of them
    local db, me = BagsQoLDB, (UnitName("player") or "") .. "-" .. ns.Realm()
    local server, faction = ns.ServerId(), UnitFactionGroup("player")
    -- (seen when that copy was saved: what an alt not played for a while carried is dropped in time)
    local function Follow(slots, t)
        if type(t) ~= "number" then return end
        for _, s in pairs(type(slots) == "table" and slots or {}) do
            if type(s) == "table" and s.id and not s.bound then
                local w = sales[s.id] or {}
                w.seen = math.max(w.seen or 0, t)
                sales[s.id] = w
            end
        end
    end
    for key, c in pairs(db and type(db.inv) == "table" and db.inv or {}) do
        local ch = type(db.chars) == "table" and db.chars[key]
        -- (only characters known to be of this server and faction)
        local same = type(ch) == "table" and ch.server and ch.server == server and ch.faction == faction
        if key ~= me and type(c) == "table" and same then
            if type(c.bagsCopy) == "table" then Follow(c.bagsCopy.slots, c.bagsCopy.t) end
            local b = type(db.banks) == "table" and db.banks[key]
            if type(b) == "table" then Follow(b.slots, b.t) end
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
                    if a.v == b.v then
                        for _, h in ipairs(a.hist) do table.insert(b.hist, h) end
                        table.sort(b.hist, function(x, y) return (x.t or 0) < (y.t or 0) end)
                        for day, d in pairs(a.days) do
                            local have = b.days[day]
                            if have then have.s, have.n = have.s + d.s, have.n + d.n else b.days[day] = d end
                        end
                    elseif a.v == 2 then -- (prices counted in two ways, see CompareSales: only the new way is kept)
                        b.v, b.hist, b.days = a.v, a.hist, a.days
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
            -- price history: price and quantity listed at each complete scan
            local f = found and found[id]
            -- up to 1.6.0 it held the very lowest price: start again from the last scan's auctions, or the
            -- new way of counting would look like a jump in price
            if w.v ~= 2 then
                w.v, w.hist, w.days = 2, {}, {}
                if w.snap and w.at then
                    local p, n = SnapPrice(w.snap)
                    w.hist[1] = { t = w.at, p = p, n = n }
                    AddDayPrice(w, w.at, p)
                end
            end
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
    -- (only the time between two scans that were compared: not the days without scans)
    local gone, covered = 0, 0
    for _, r in ipairs(w.log) do
        gone = gone + (r.n or 0)
        covered = covered + math.max(0, (r.t or 0) - (r.from or 0))
    end
    return { gone = gone, days = covered / 86400, scans = #w.log }
end

-- The average of the price on the days before the latest scan's (every day counts the same):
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
            -- (two scans can be up to 48 hours apart: only the share of that time inside the last 24 hours)
            local span = (r.t or 0) - (r.from or 0)
            local inside = math.min(span, (r.t or 0) - (now - 24 * 3600))
            if span > 0 and inside > 0 then gone = gone + (r.n or 0) * inside / span end
        end
        out.gone24 = math.floor(gone + 0.5)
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
local inside -- the same button, plain, inside the window: when the row of tabs has no room left for ours

local function SetStatus(text)
    if not button or button.status == text then return end
    button.status = text
    button:SetText(text)
    if inside then inside:SetText(text) end
    -- always the same width: a long status never makes the tab grow past the screen or push anything
    if button.isTab and PanelTemplates_TabResize then PanelTemplates_TabResize(button, nil, button.zWidth) end
end

local function SetAlpha(a)
    button:SetAlpha(a)
    if inside then inside:SetAlpha(a) end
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
        SetAlpha(1)
        return
    end
    local left = ns.CooldownLeft()
    if left > 0 then
        SetStatus(("Next scan in %d:%02d"):format(math.floor(left / 60), left % 60))
        SetAlpha(0.6)
    else
        SetStatus("Bags QoL: Scan")
        SetAlpha(1)
    end
end

-- How far the last scan got, saved so a scan that went wrong can be looked into afterwards (numbers only)
local function Trace(stage, more)
    local db = Store()
    db.scanTrace = db.scanTrace or {}
    db.scanTrace.stage, db.scanTrace.t = stage, time()
    for k, v in pairs(more or {}) do db.scanTrace[k] = v end
end

local VERSION_DAYS = 14 -- the price of a version nobody lists any more is kept this long
local function Finish(found, rows, snaps, watch)
    local book = ns.PriceBook()

    local now = time()
    local count = 0
    local partial = scan and (scan.closed or scan.partial)
    local versions, seen, had = {}, {}, book.versions or {}
    -- a list much shorter than the last one is a cut one: its prices (too high, the cheap auctions are missing)
    -- only fill in for items that have none. Twice about the same length: the auction house did shrink.
    -- (once two in a row were about as long, that length is remembered for 3 days, whole scans in between,
    -- with the hour it was seen at: the list is shorter every morning, when many auctions have run out
    -- overnight, and so the next morning's first one counts at once - only within 3 hours of that time of day,
    -- so a list cut in the evening isn't taken for it. A single short one is forgotten at the next whole scan.)
    -- (shortRows: the last short one; shrunkRows: a length seen twice in a row, with the time it was)
    local function Near(n) return n and math.abs(rows - n) <= 0.2 * n end
    -- (t: within 3 days of now, and at about the same time of day)
    local function SameHour(t)
        if not t or now - t > SHORT_DAYS * 86400 then return false end
        local d = (now - t) % 86400
        return math.min(d, 86400 - d) <= SHRUNK_HOURS * 3600
    end
    -- two in a row at about the same hour: the auction house did shrink, and its new length is the one to compare with
    local twice = SameHour(book.shortAt) and Near(book.shortRows)
    local remembered = not twice and SameHour(book.shrunkAt) and Near(book.shrunkRows)
    local sameShort = twice or remembered
    -- (shrunk: shorter than the whole list, but taken as real. Taken from the morning's remembered length,
    -- the whole list's length stays the one to compare with)
    local shrunk = sameShort and rows < SHORT * (book.lastRows or 0)
    local short = rows > 0 and rows < SHORT * (book.lastRows or 0) and not sameShort
    -- many rows came back empty (the window closed while reading): the prices found may not be the lowest, so as
    -- with a cut list they only fill in for items that have none (until a whole scan was read they count: there is nothing better)
    local holes = book.lastRows and not short and scan and (scan.missed or 0) > rows * 0.05
    if holes then short = true end
    for id, e in pairs(found) do
        -- auctions are missing, or the game didn't give all the links: there may be more of each version
        -- (true: anything may be missing; a number: that many of its auctions came without a link)
        local unknown = e.gear and ((short or partial) and true or e.missed) or nil
        if not short or not book.items[id] then
            book.items[id] = { p = e.p, n = e.n, t = now, u = unknown }
        end
        for key, v in pairs(e.versions or {}) do
            local old = had[key]
            -- (a price made by enough of them is not replaced by a few from such a scan)
            if v.n >= ns.MIN_LIKE or not unknown or (unknown ~= true and v.n + unknown < ns.MIN_LIKE)
                or not old or old.n < ns.MIN_LIKE
                or now - (old.t or 0) > VERSION_DAYS * 86400 then
                seen[key] = true
                -- too few to set a price: kept only when they cost more than the rest (the saved file stays small)
                if v.n >= ns.MIN_LIKE or v.p > e.p then versions[key] = { p = v.p, n = v.n, t = now } end
            end
        end
        count = count + 1
    end
    -- versions not listed now keep their price and date for a while, like the items
    -- (the first table comes from a whole scan: until then "none listed" would be said of what it didn't read)
    if count > 0 and not short then
        for key, v in pairs(had) do
            if not seen[key] and now - (v.t or 0) <= VERSION_DAYS * 86400 then versions[key] = v end
        end
        if book.versions or not partial then book.versions = versions end
    end
    if count > 0 and not (scan and (scan.closed or scan.partial)) then
        if short then
            book.shortRows, book.shortAt = rows, now
        else
            -- (from the remembered length: the same hour of the day as before, today - so it doesn't drift)
            if shrunk and remembered then
                book.shrunkRows = rows
                book.shrunkAt = book.shrunkAt + math.floor((now - book.shrunkAt) / 86400 + 0.5) * 86400
            elseif shrunk then
                book.shrunkRows, book.shrunkAt = rows, now
            end
            book.shortRows, book.shortAt = nil, nil
        end
    end
    -- compare with the previous scan only when this one is complete: a cut-short scan (window closed while
    -- reading, data still arriving, many fewer rows than last time) would count every auction as gone
    if snaps and watch and count > 0 and not (scan and (scan.closed or scan.partial))
        and rows >= SHORT * (book.lastRows or 0) then
        CompareSales(snaps, watch, found)
    end
    -- items not listed now keep their old price and date, so you can see how old it is
    if count > 0 and not short then
        book.at, book.lastCount = now, count
        if not (scan and (scan.partial or scan.closed)) then
            if not (shrunk and remembered) then book.lastRows, book.whole = rows, true end -- (how long a whole list is: a cut one doesn't count)
        else
            print("|cffd4a84bBags QoL|r: the list was cut short, so this scan doesn't count for price history. Keep the auction house open until it says Done.")
        end
        if ns.StopGlow then ns.StopGlow() end -- fresh prices: no more reminder
    end
    Trace(short and "short" or count > 0 and "done" or "nothing", { rows = rows, partial = scan and scan.partial,
        closed = scan and scan.closed, missed = scan and scan.missed, links = scan and scan.links, noLinks = scan and scan.noLinks,
        dropped = scan and scan.dropped, waited = scan and scan.waited, ready = scan and scan.ready,
        events = scan and scan.lastData and true or false })
    -- nothing at all came (no rows, not one update from the game): the request most likely never counted
    local prevCall = rows == 0 and scan and not scan.lastData and scan.prevCall
    scan = nil
    if holes then
        doneText = "List cut short"
        print("|cffd4a84bBags QoL|r: the auction house window closed before every auction was read. Your prices were kept: scan again in 15 minutes, and keep it open until it says Done.")
    elseif short then
        doneText = "List cut short"
        print(("|cffd4a84bBags QoL|r: only %s auctions arrived, the last time there were %s. Your prices were kept: scan again in 15 minutes."):format(Num(rows), Num(book.lastRows)))
    elseif count > 0 then
        doneText = ("Done: %s"):format(Num(count))
        print(("|cffd4a84bBags QoL|r: auction house scanned - prices of %s items from %s auctions. The game allows the next full scan in 15 minutes."):format(Num(count), Num(rows)))
    else
        doneText = "Nothing received"
        -- nothing came, so the request most likely never counted: the button is free again at once
        if prevCall then Store().lastScanCall = prevCall end
        print("|cffd4a84bBags QoL|r: the auction house sent nothing. Try again in a minute. If it happens again, another addon probably scanned in the last 15 minutes.")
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
local GetLink = A and A.GetReplicateItemLink
local GetKind = C_Item and C_Item.GetItemInfoInstant

-- counts an auction under its version too, for gear that has versions
-- (a row whose link the game doesn't have yet is put aside, see ReadLinksAgain)
local function AddVersion(s, e, i, itemID, unit, count)
    if e.gear == nil then -- (asked once per item)
        local class = GetKind and select(6, GetKind(itemID))
        e.gear = class == 2 or class == 4
    end
    if not e.gear then return end
    local ok, link
    if GetLink then ok, link = pcall(GetLink, i) end
    if not ok or type(link) ~= "string" then
        local w = s.waiting
        w[#w + 1] = i
        w.id[#w] = itemID
        return
    end
    s.links = s.links + 1
    local key = s.keys[link]
    if key == nil then
        key = ns.Version(link) or false
        s.keys[link] = key
    end
    if not key then return end
    e.versions = e.versions or {}
    local v = e.versions[key]
    if not v then
        v = { n = 0, units = {} }
        e.versions[key] = v
    end
    v.n = v.n + count
    v.units[unit] = (v.units[unit] or 0) + count
end

local function ReadRows(s, from, to)
    local found = s.found
    for i = from, to do
        s.pos = i -- the row being read: if it fails, reading resumes after it
        local _, _, count, quality, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = GetRow(i)
        if not itemID then s.missed = s.missed + 1 end
        if itemID and buyout and buyout > 0 and count and count > 0 then
            local unit = math.floor(buyout / count + 0.5)
            if s.watch[itemID] then
                local snap = s.snaps[itemID]
                if not snap then snap = {}; s.snaps[itemID] = snap end
                local k = count .. ":" .. buyout
                snap[k] = (snap[k] or 0) + 1
            end
            local e = found[itemID]
            if not e then
                e = { n = 0, units = {} }
                found[itemID] = e
            end
            e.n = e.n + count
            e.units[unit] = (e.units[unit] or 0) + count
            -- (grey and white ones have no versions; the quality can be unknown, like the link)
            if quality ~= 0 and quality ~= 1 then AddVersion(s, e, i, itemID, unit, count) end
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

-- The game may not have an item's link at the first call, which makes it load: those rows are tried again,
-- every LINK_WAIT seconds, up to LINK_TRIES times, and while each try still brings back at least LINK_GAIN of them.
-- Returns true when it's over.
-- (LINK_GAIN 5%: the last tries brought back 2-3% each, half the wait for a few more versions)
local LINK_TRIES, LINK_WAIT, LINK_GAIN = 20, 2, 0.05
local function ReadLinksAgain(s, elapsed, start)
    local redo = s.redo
    if not redo then
        if #s.waiting == 0 or not GetLink then return true end
        if s.tries >= LINK_TRIES then return true end
        if s.tries >= 3 and #s.waiting > s.lastLeft * (1 - LINK_GAIN) then return true end -- (hardly any came back)
        s.wait = (s.wait or 0) + elapsed
        if s.wait < LINK_WAIT then return false end
        s.wait, s.tries = 0, s.tries + 1
        s.left = (s.left and s.left .. "," or "") .. #s.waiting -- (how many were missing at each try)
        s.lastLeft = #s.waiting
        SetStatus(("Gear: %s to go"):format(Num(#s.waiting)))
        s.redo, s.at, s.waiting = s.waiting, 1, { id = {} }
        redo = s.redo
    end
    while s.at <= #redo and debugprofilestop() - start < BUDGET_MS do
        for k = s.at, math.min(s.at + 99, #redo) do
            local i, itemID = redo[k], redo.id[k]
            local ok, _, _, count, _, _, _, _, _, _, buyout = pcall(GetRow, i)
            if ok and count and count > 0 and buyout then
                AddVersion(s, s.found[itemID], i, itemID, math.floor(buyout / count + 0.5), count)
            else
                local w = s.waiting
                w[#w + 1] = i
                w.id[#w] = itemID
            end
        end
        s.at = s.at + 100
    end
    if s.at > #redo then s.redo = nil end
    return false
end

local reader = CreateFrame("Frame")
reader:Hide()
reader:SetScript("OnUpdate", function(self, elapsed)
    local s = scan
    if not s then self:Hide() return end
    local start = debugprofilestop()
    while s.i < s.n and debugprofilestop() - start < BUDGET_MS do
        local last = math.min(s.i + BLOCK - 1, s.n - 1)
        ReadRowsSafe(s, s.i, last)
        s.i = last + 1
    end
    -- (once all is read, the status says what comes next: the reading would stay at 100% all along)
    if not s.allRead then SetStatus(("Reading %d%%"):format(math.floor(s.i / s.n * 100))) end
    if s.i >= s.n and s.tries == 0 and not s.allRead then
        s.allRead = true
        Trace("links", { noLinks = #s.waiting })
        if #s.waiting > 0 and GetLink then SetStatus(("Gear: %s to go"):format(Num(#s.waiting))) end
    end
    if s.i >= s.n and not s.linked and ReadLinksAgain(s, elapsed or 0, start) then
        s.linked, s.noLinks = true, #s.waiting
        Trace("prices", { left = s.left })
        SetStatus("Pricing...")
        for _, itemID in pairs(s.waiting.id) do
            local e = s.found[itemID]
            e.missed = (e.missed or 0) + 1
        end
    end
    -- then each item's price, a few milliseconds per frame too
    while s.linked and not s.priced and debugprofilestop() - start < BUDGET_MS do
        local id, e = next(s.found, s.lastPriced)
        s.lastPriced = id
        if id then
            e.p, e.units = MarketPrice(e.units, e.n), nil
            for _, v in pairs(e.versions or {}) do v.p, v.units = MarketPrice(v.units, v.n), nil end
        else
            s.priced = true
        end
    end
    if s.priced then
        self:Hide()
        if s.missed > s.n * 0.05 then s.partial = true end -- rows the game didn't give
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
    s.keys, s.links, s.tries = {}, 0, 0 -- keys: link -> its version (false: none)
    Trace("reading", { rows = n })
    s.waiting = { id = {} } -- rows whose link hasn't come yet, and their items
    s.watch, s.snaps = WatchList(), {}
    SetStatus("Reading 0%")
    reader:Show()
end

---------------------------------------------------------------------------
-- Old prices: when you open the auction house and the last scan is older than OLD_DAYS (or there is
-- none), one line in chat and the Scan button glows, until you scan or close the auction house.
---------------------------------------------------------------------------
local function Glow(on)
    for _, f in ipairs({ button, inside }) do
        if on and not f.zGlow then
        local g = f:CreateTexture(nil, "OVERLAY")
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
        f.zGlow, f.zGlowAnim = g, anim
        end
        if f.zGlow then
            f.zGlow:SetShown(on)
            if on then f.zGlowAnim:Play() else f.zGlowAnim:Stop() end
        end
    end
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

local SendScan -- (below)
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "REPLICATE_ITEM_LIST_UPDATE" and scan and not scan.reading then
        scan.lastData = GetTime()
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and scan and scan.sent and not scan.reading then
        -- (only counted, for the trace: the event doesn't say which message it was, so ours is never sent twice)
        scan.dropped = (scan.dropped or 0) + 1
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and scan and not scan.sent and not scan.reading then
        SendScan()
    elseif event == "AUCTION_HOUSE_SHOW" then
        ns.MakeScanButton()
        if ns.RemindOldPrices then pcall(ns.RemindOldPrices) end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        if ns.StopGlow then ns.StopGlow() end
        if scan and not scan.reading then
            Trace("stopped", { rows = scan.count })
            -- closed before a single auction came: the request most likely never counted
            if scan.prevCall and not scan.lastData and (scan.count or 0) == 0 then Store().lastScanCall = scan.prevCall end
            scan = nil
            print("|cffd4a84bBags QoL|r: scan stopped, because the auction house was closed before the whole list arrived.")
        end
        -- (once every row is read, closing the window cuts nothing)
        if scan and scan.reading and scan.i < scan.n then scan.closed = true end
    end
end)
events:RegisterEvent("AUCTION_HOUSE_SHOW")
pcall(events.RegisterEvent, events, "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
pcall(events.RegisterEvent, events, "AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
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
    if not s.sent then
        -- the game is still busy with other auction house messages (the window's own searches when it
        -- opens): ours goes out once it's free, or after 10 seconds anyway
        local ready = not A.IsThrottledMessageSystemReady or A.IsThrottledMessageSystemReady()
        if ready or now - s.started >= 10 then SendScan() end
        if scan ~= s then return end -- the auction house refused it
        if not s.sent then SetStatus(("Waiting... %ds"):format(math.floor(now - s.started))) return end
    end
    local ok, n = pcall(A.GetNumReplicateItems)
    n = ok and tonumber(n) or 0
    if n ~= s.count then
        s.count = n
        s.grownAt = n > 0 and now or nil
    end
    local grown = s.grownAt and now - s.grownAt
    -- (book.whole: lastRows was read with these longer waits; before, it could be a cut list's)
    local book = ns.PriceBook()
    local short = not book.whole or n < SHORT * (book.lastRows or 0)
    local wait = short and SHORT_SETTLE or SETTLE
    local done = grown and grown >= wait
    local nothing = not grown and now - math.max(s.started, s.lastData or 0) >= NOTHING
    if done or nothing or now - s.started >= LIMIT then
        self:Hide()
        if not grown then Finish({}, 0) return end -- nothing new came: never read the old list
        -- stopped by the time limit while data was still coming: prices yes, price history no
        if not done then s.partial = true end
        StartReading()
        return
    end
    if grown and grown >= 4 then -- (nothing more for a while: say that it is still working)
        SetStatus(("%s, more? %ds"):format(Num(n), math.ceil(wait - grown)))
    elseif grown then
        SetStatus(("Receiving %s"):format(Num(n)))
    else
        SetStatus(("Waiting... %ds"):format(math.floor(now - s.started)))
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
    scan = { started = GetTime(), count = okN and tonumber(before) or 0, prevCall = Store().lastScanCall or 0 }
    if ns.StopGlow then ns.StopGlow() end
    SetStatus("Waiting...")
    Store().scanTrace = nil
    Trace("waiting", { start = time() })
    waiter:Show() -- sends the request as soon as the game can (SendScan)
end

-- The request itself, sent once: the waiter (or the game's "ready" event) calls it as soon as the
-- auction house can take a message.
function SendScan()
    local s = scan
    if not s or s.sent or s.reading then return end
    if A.IsThrottledMessageSystemReady then s.ready = A.IsThrottledMessageSystemReady() and true or false end
    local ok = pcall(A.ReplicateItems)
    if not ok then
        scan = nil
        Store().lastScanCall = s.prevCall
        print("|cffd4a84bBags QoL|r: the auction house refused the scan. Try again later.")
        UpdateButton()
        return
    end
    local now = GetTime()
    s.waited = s.waited or math.floor(now - s.started)
    s.sent, s.started = true, now
    Store().lastScanCall = time() -- the 15 minutes start only when the request really went out
end

---------------------------------------------------------------------------
-- The button: a tab like the others under the auction house window (Buy, Sell, Auctions...),
-- placed after the last one. It doesn't open a page: it starts the scan.
---------------------------------------------------------------------------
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

-- the rightmost tab under the window (the game's and other addons' tabs)
local function LastTab(parent)
    local bottom = parent:GetBottom()
    if not bottom then return nil end
    -- (a tab may reach past the window, up to the edge of the screen)
    local left = parent:GetLeft()
    local rightEdge = (UIParent:GetRight() or 0) * UIParent:GetEffectiveScale() / parent:GetEffectiveScale()
    local best, bestRight
    local function Check(child)
        if child ~= button and child:IsShown() and child:IsObjectType("Button") and not AnchoredTo(child, button) then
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
    -- some addons keep their tabs in a small holder frame of their own, sitting in the row of tabs
    -- (Auctionator's): look inside those too
    local function Look(frame, sameScale, depth)
        for _, child in ipairs({ frame:GetChildren() }) do
            SafeCheck(child, sameScale)
            if depth < 3 and child ~= button and not (child.IsForbidden and child:IsForbidden()) then
                pcall(function()
                    local top = child:GetTop()
                    if child:IsShown() and not child:IsObjectType("Button") and top and math.abs(top - bottom) < 12 then
                        Look(child, sameScale, depth + 1)
                    end
                end)
            end
        end
    end
    Look(parent, false, 1)
    -- some addons parent their tab elsewhere: look at the top-level frames too
    Look(UIParent, true, 3)
    return best
end

-- another addon's button (or the game's) under ours inside the window: the frames of the window,
-- three levels down, that take clicks; pages and panels (big frames) don't count
local function Hit(parent, mine)
    local l, r, b, t = mine:GetLeft(), mine:GetRight(), mine:GetBottom(), mine:GetTop()
    if not (l and r and b and t) then return nil end
    local found
    local function Look(frame, depth)
        for _, child in ipairs({ frame:GetChildren() }) do
            if found then return end
            if child ~= mine and child ~= button and not (child.IsForbidden and child:IsForbidden()) then
                pcall(function()
                    if not child:IsShown() then return end
                    local cl, cr, cb, ct = child:GetLeft(), child:GetRight(), child:GetBottom(), child:GetTop()
                    if not (cl and cr and cb and ct) then return end
                    local small = cr - cl < 300 and ct - cb < 60
                    if small and (child:IsObjectType("Button") or child:IsMouseEnabled())
                        and child:GetEffectiveScale() == mine:GetEffectiveScale()
                        and cl < r and cr > l and cb < t and ct > b then
                        found = child
                    elseif depth < 3 then
                        Look(child, depth + 1)
                    end
                end)
            end
        end
    end
    Look(parent, 1)
    return found
end

-- the plain button at the bottom of the window, right of the money, clear of any other button there;
-- false if it doesn't fit
local function PlaceInside(parent)
    if not inside then return false end
    local money = parent.MoneyFrameBorder
    local pl, pb, pr = parent:GetLeft(), parent:GetBottom(), parent:GetRight()
    if not (money and pl and pb and pr and money:GetRight() and money:GetTop()) then inside:Hide() return false end
    local x, y = money:GetRight() - pl + 12, (money:GetTop() + money:GetBottom()) / 2 - pb
    inside:Show()
    for _ = 1, 8 do
        if x + inside:GetWidth() > pr - pl - 4 then break end
        inside:ClearAllPoints()
        inside:SetPoint("LEFT", parent, "BOTTOMLEFT", x, y)
        local hit = Hit(parent, inside)
        if not hit then return true end
        x = hit:GetRight() - pl + 6
    end
    inside:Hide()
    return false
end

-- Ours goes last, after every tab already there (the game's, Auctionator's, RestedXP's...). It is
-- not in the window's list of tabs, so no addon hangs its tabs on ours and moving ours never moves
-- theirs. No room left in the row (past the window's right edge): a plain button inside the window,
-- at the bottom next to the money; no room there either: above the window, clear of the close button
-- (or, with no room above, inside the window's top bar).
local function PlaceButton(parent)
    if not button then return end
    local last = LastTab(parent)
    button:ClearAllPoints()
    if last and pcall(button.SetPoint, button, "TOPLEFT", last, "TOPRIGHT", 3, 0) then
        local right, edge = button:GetRight(), parent:GetRight()
        if right and edge and right * button:GetEffectiveScale() <= (edge + 2) * parent:GetEffectiveScale() then
            button:Show()
            if inside then inside:Hide() end
            return
        end
    end
    if PlaceInside(parent) then
        button:Hide()
        return
    end
    button:ClearAllPoints()
    button:Show()
    local top, screenTop = parent:GetTop(), UIParent:GetTop()
    if top and screenTop and (top + 2 + (button:GetHeight() or 32)) * button:GetEffectiveScale() > screenTop * UIParent:GetEffectiveScale() then
        button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -160, -2)
    else
        button:SetPoint("BOTTOMRIGHT", parent, "TOPRIGHT", -160, 2)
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
            -- the tab template puts it in the window's list of tabs: take it out, so other addons
            -- line their tabs up after the game's (or each other's), never after ours
            if type(parent.Tabs) == "table" then
                for i = #parent.Tabs, 1, -1 do
                    if parent.Tabs[i] == button then table.remove(parent.Tabs, i) end
                end
            end
            if PanelTemplates_DeselectTab then PanelTemplates_DeselectTab(button) end
        else
            -- no tab template on this client: a plain button in the same place
            button = CreateFrame("Button", "BagsQoLScanButton", parent, "UIPanelButtonTemplate")
            button:SetSize(150, 22)
        end
        -- the tab's width: enough for its longest status (a longer one is cut short, never wider)
        if button.isTab and PanelTemplates_TabResize then
            button:SetText("Next scan in 00:00")
            PanelTemplates_TabResize(button, 20, nil, 70)
            button.zWidth = button:GetWidth()
            button.status = nil
            -- the game's tab sizes itself to its text each time it shows: back to ours
            button:HookScript("OnShow", function(self) PanelTemplates_TabResize(self, nil, self.zWidth) end)
        end
        local function OnClick() ns.StartScan() end
        local function OnEnter(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Bags QoL: Scan", 1, 1, 1)
            GameTooltip:AddLine("Reads the whole auction house at once: the price of every item and how many are listed. It takes a few minutes: keep the auction house open until it says Done.", 0.8, 0.8, 0.8, true)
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
        end
        local function OnLeave() GameTooltip:Hide() end
        -- the countdown on the button; the inside one also steps aside if a button has come under it
        -- (and every 5 seconds looks whether the row of tabs has room again)
        local wait, ticks = 0, 0
        local function OnUpdate(self, elapsed)
            wait = wait + elapsed
            if wait < 1 then return end
            wait = 0
            UpdateButton()
            if self ~= inside then return end
            ticks = ticks + 1
            if ticks >= 5 or Hit(parent, inside) then
                ticks = 0
                PlaceButton(parent)
            end
        end
        inside = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        inside:SetSize(button.zWidth or 150, 22)
        inside:Hide()
        for _, f in ipairs({ button, inside }) do
            f:SetScript("OnClick", OnClick)
            f:SetScript("OnEnter", OnEnter)
            f:SetScript("OnLeave", OnLeave)
            f:SetScript("OnUpdate", OnUpdate)
        end
        -- the game's pages change what sits at the bottom of the window: look again
        if parent.SetDisplayMode then
            hooksecurefunc(parent, "SetDisplayMode", function() C_Timer.After(0, function() PlaceButton(parent) end) end)
        end
    end
    UpdateButton()
    -- other addons add their tabs when the window opens: place ours after them
    PlaceButton(parent)
    C_Timer.After(0.3, function() PlaceButton(parent) end)
    C_Timer.After(1.0, function() PlaceButton(parent) end)
end
