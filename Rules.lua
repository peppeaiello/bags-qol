-- Bags QoL: decides what to do with each item (Keep, Quest, Auction, Disenchant, Sell).
local ADDON, ns = ...

-- This client runs the modern interface: the old global GetItemInfo fails, C_Item.GetItemInfo works
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
ns.GetInfo = GetInfo

ns.ORDER = { "K", "Q", "A", "D", "S" }
ns.VERDICT = {
    K = { label = "Keep",       letter = "K", color = { 0.30, 0.80, 0.40 } },
    Q = { label = "Quest",      letter = "Q", color = { 1.00, 0.82, 0.20 } },
    A = { label = "Auction",    letter = "A", color = { 0.35, 0.65, 1.00 } },
    D = { label = "Disenchant", letter = "D", color = { 0.70, 0.45, 1.00 } },
    S = { label = "Sell",       letter = "S", color = { 0.95, 0.55, 0.20 } },
}

-- Auction wins when, after the cut, it pays clearly more than a vendor: at least 1.5 times as much
-- and at least 50 copper more for the whole stack (so 2 copper vs 1 copper doesn't count).
local AUCTION_MIN_GAIN = 50
local AUCTION_MIN_RATIO = 1.5
-- Auction prices are slow to sell and cost a deposit and a 5% cut.
local AUCTION_FACTOR = 0.95 / 1.15

---------------------------------------------------------------------------
-- Items you always keep
---------------------------------------------------------------------------
local KEEP_IDS = {
    [6948] = true,  -- Hearthstone
    [6265] = true,  -- Soul Shard
    [211527] = true, -- Cozy Sleeping Bag
}
local KEEP_NAMES = { "Healthstone", "Soulstone", "Spellstone", "Firestone", "Hearthstone" }

---------------------------------------------------------------------------
-- What each class can use: armor and weapon subclasses
---------------------------------------------------------------------------
local ARMOR = {
    WARLOCK = { [0] = 1, [1] = 1 },
    MAGE    = { [0] = 1, [1] = 1 },
    PRIEST  = { [0] = 1, [1] = 1 },
    ROGUE   = { [0] = 1, [1] = 1, [2] = 1 },
    DRUID   = { [0] = 1, [1] = 1, [2] = 1, [8] = 1 },
    HUNTER  = { [0] = 1, [1] = 1, [2] = 1, [3] = 1 },
    SHAMAN  = { [0] = 1, [1] = 1, [2] = 1, [3] = 1, [6] = 1, [9] = 1 },
    WARRIOR = { [0] = 1, [1] = 1, [2] = 1, [3] = 1, [4] = 1, [6] = 1 },
    PALADIN = { [0] = 1, [1] = 1, [2] = 1, [3] = 1, [4] = 1, [6] = 1, [7] = 1 },
}
local WEAPON = {
    WARLOCK = { [7] = 1, [10] = 1, [15] = 1, [19] = 1 },
    MAGE    = { [7] = 1, [10] = 1, [15] = 1, [19] = 1 },
    PRIEST  = { [4] = 1, [10] = 1, [15] = 1, [19] = 1 },
    ROGUE   = { [2] = 1, [3] = 1, [4] = 1, [7] = 1, [13] = 1, [15] = 1, [16] = 1, [18] = 1 },
    DRUID   = { [4] = 1, [5] = 1, [6] = 1, [10] = 1, [13] = 1, [15] = 1 },
    HUNTER  = { [0] = 1, [1] = 1, [2] = 1, [3] = 1, [6] = 1, [7] = 1, [8] = 1, [10] = 1, [13] = 1, [15] = 1, [16] = 1, [18] = 1 },
    SHAMAN  = { [0] = 1, [1] = 1, [4] = 1, [5] = 1, [10] = 1, [13] = 1, [15] = 1 },
    WARRIOR = { [0] = 1, [1] = 1, [2] = 1, [3] = 1, [4] = 1, [5] = 1, [6] = 1, [7] = 1, [8] = 1, [10] = 1, [13] = 1, [15] = 1, [16] = 1, [18] = 1 },
    PALADIN = { [0] = 1, [1] = 1, [4] = 1, [5] = 1, [6] = 1, [7] = 1, [8] = 1 },
}

-- Equipment slot(s) for each kind of gear
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 },
    INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
    INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 },
    INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
    INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
    INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}

---------------------------------------------------------------------------
-- Professions: materials and recipes
---------------------------------------------------------------------------
-- Trade goods subclass -> profession that uses it
local GOODS_PROFESSION = {
    [1] = { "Engineering" },                            -- Parts
    [5] = { "Tailoring" },                              -- Cloth
    [6] = { "Leatherworking" },                         -- Leather
    [7] = { "Blacksmithing", "Engineering", "Mining" }, -- Metal & Stone
    [8] = { "Cooking" },                                -- Meat
    [9] = { "Alchemy" },                                -- Herbs
    [12] = { "Enchanting" },                            -- Enchanting
}
-- Recipe subclass -> profession
local RECIPE_PROFESSION = {
    [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing",
    [5] = "Cooking", [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing",
}
-- Cloth: the skill where it starts being used. Kept only when it's within reach of your skill.
local CLOTH_TIER = {
    [2589] = 1, [2996] = 1, [2320] = 1,          -- Linen, Bolt of Linen, Coarse Thread
    [2592] = 75, [2997] = 75, [2321] = 75,       -- Wool, Bolt of Wool, Fine Thread
    [4306] = 125, [4305] = 125, [4291] = 125,    -- Silk, Bolt of Silk, Silken Thread
    [4338] = 175, [4339] = 175, [8343] = 175,    -- Mageweave, Bolt of Mageweave, Heavy Silken Thread
    [14047] = 250, [14048] = 250, [14341] = 250, -- Runecloth, Bolt of Runecloth, Rune Thread
    [14256] = 250, [14342] = 250,                -- Felcloth, Mooncloth
}
local REACH = 75 -- keep cloth up to your skill + 75
-- Dyes, bleach and salt: used by Tailoring and Leatherworking
local DYES = {
    [2604] = true, [2605] = true, [4340] = true, [4341] = true, [4342] = true, [6260] = true,
    [6261] = true, [10290] = true, [2324] = true, [2325] = true, [4289] = true, [8150] = true,
}
-- Consumable subclasses you use yourself: 1 potion, 2 elixir, 3 flask, 4 scroll,
-- 5 food and drink, 6 weapon stones and oils, 7 bandage
local USEFUL_CONSUMABLE = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true }
-- Item enhancements (subclass 6): only the ones your class really uses are kept
local MANA_CLASSES = { MAGE = true, WARLOCK = true, PRIEST = true, DRUID = true, SHAMAN = true, PALADIN = true }
local MELEE_CLASSES = { WARRIOR = true, ROGUE = true, PALADIN = true, SHAMAN = true, DRUID = true, HUNTER = true }
-- Below this Cooking skill, meat is not worth keeping
local COOKING_MIN = 25

---------------------------------------------------------------------------
-- Disenchanting: what an item gives, by item level (classic table)
-- { max item level, dust, dust count, essence, essence count, shard, skill needed }
---------------------------------------------------------------------------
local DE_BANDS = {
    { 15, 10940, 1.5, 10938, 1.5, 10978, 1 },
    { 20, 10940, 2.5, 10939, 1.5, 10978, 1 },
    { 25, 10940, 5.0, 10998, 1.0, 10978, 25 },
    { 30, 11083, 1.5, 11082, 1.0, 11084, 50 },
    { 35, 11083, 3.5, 11134, 1.0, 11138, 75 },
    { 40, 11137, 1.5, 11135, 1.0, 11139, 100 },
    { 45, 11137, 3.5, 11174, 1.5, 11177, 125 },
    { 50, 11176, 1.5, 11175, 1.5, 11178, 150 },
    { 55, 11176, 3.5, 16202, 1.5, 14343, 175 },
    { 60, 16204, 1.5, 16203, 1.5, 14344, 200 },
    { 999, 16204, 3.5, 16203, 2.5, 14344, 225 },
}

---------------------------------------------------------------------------
-- Context, read once per refresh
---------------------------------------------------------------------------
local ctx = {}

-- Your professions and their skill. Tries the modern API, then the classic one,
-- (Bags QoL saves them per character, so your other characters know them too).
local function ReadSkills()
    local t = {}
    if GetProfessions and GetProfessionInfo then
        pcall(function()
            local list = { GetProfessions() }
            for i = 1, 6 do
                local index = list[i]
                if index then
                    local name, _, rank = GetProfessionInfo(index)
                    if name then t[name] = rank or 0 end
                end
            end
        end)
    end
    if next(t) == nil and GetNumSkillLines and GetSkillLineInfo then
        pcall(function()
            for i = 1, GetNumSkillLines() do
                local name, isHeader, _, rank = GetSkillLineInfo(i)
                if name and not isHeader then t[name] = rank or 0 end
            end
        end)
    end
    return t
end

-- Every character of yours that Bags QoL has seen, with its professions: { ["Name-Realm"] = { name, class, profs } }
function ns.SaveMe(skills)
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.chars = BagsQoLDB.chars or {}
    local name, realm = UnitName("player"), ns.Realm()
    if not name or realm == "" then return end
    BagsQoLDB.chars[name .. "-" .. realm] = {
        name = name, realm = realm, class = select(2, UnitClass("player")),
        faction = UnitFactionGroup("player"), profs = skills, t = time(),
    }
end

-- Your other characters on this realm and faction, and their professions
local function ReadAlts()
    local out = {}
    local chars = BagsQoLDB and BagsQoLDB.chars
    local me, realm, faction = UnitName("player"), ns.Realm(), UnitFactionGroup("player")
    if type(chars) ~= "table" then return out end
    for _, c in pairs(chars) do
        if type(c) == "table" and c.name ~= me and c.realm == realm and c.faction == faction and type(c.profs) == "table" then
            out[#out + 1] = { name = c.name, profs = c.profs }
        end
    end
    return out
end

local function EquippedLevel(slots)
    local lowest
    for _, slot in ipairs(slots) do
        local link = GetInventoryItemLink("player", slot)
        local lvl = 0
        if link then lvl = select(4, GetInfo(link)) or 0 end
        if not lowest or lvl < lowest then lowest = lvl end
    end
    return lowest or 0
end

-- Prices, professions, alts and worn gear change rarely: read them again only when asked
-- (bag opened, skill or gear changed) or every 30 seconds at most
local CONTEXT_SECONDS = 30
local contextAt

function ns.ForgetContext()
    contextAt = nil
end

function ns.BeginScan(force)
    ctx.level = UnitLevel("player")
    if not force and contextAt and GetTime() - contextAt < CONTEXT_SECONDS then return end
    contextAt = GetTime()
    ctx.skills = ReadSkills()
    if next(ctx.skills) then ns.SaveMe(ctx.skills) end
    -- right after login the game may not know your faction yet: then read the prices again next time
    local faction = UnitFactionGroup("player")
    ctx.book = (faction and ns.PriceBook) and ns.PriceBook().items or nil
    if not faction or not ns.HasPrices() then contextAt = nil end
    ctx.alts = ReadAlts()
    ctx.class = select(2, UnitClass("player"))
    ctx.equipped, ctx.equippedSub = {}, {}
    for loc, slots in pairs(SLOTS) do
        ctx.equipped[loc] = EquippedLevel(slots)
        local link = GetInventoryItemLink("player", slots[1])
        ctx.equippedSub[loc] = link and select(13, GetInfo(link)) or nil
    end
    -- one-handers: only dual-wielders compare with the lower of both hands; the others with the main hand
    local dual = ctx.class == "WARRIOR" or ctx.class == "ROGUE" or (ctx.class == "HUNTER" and ctx.level >= 20)
    if not dual then ctx.equipped.INVTYPE_WEAPON = EquippedLevel({ 16 }) end
    -- with a two-hander, one-handers and off-hands compete with it, not with the empty off-hand
    local mh = GetInventoryItemLink("player", 16)
    if mh and select(9, GetInfo(mh)) == "INVTYPE_2HWEAPON" then
        local l = ctx.equipped.INVTYPE_2HWEAPON or 0
        for _, k in ipairs({ "INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_SHIELD", "INVTYPE_HOLDABLE" }) do
            ctx.equipped[k] = math.max(ctx.equipped[k] or 0, l)
        end
    end
end

-- true once Bags QoL has scanned the auction house on this realm and faction
function ns.HasPrices()
    return ctx.book ~= nil and next(ctx.book) ~= nil
end

-- how many days old an item's price is (nil: no price)
function ns.PriceAge(itemID)
    local e = ctx.book and ctx.book[itemID]
    if type(e) == "table" and e.t then return (time() - e.t) / 86400 end
end

function ns.AuctionPrice(itemID)
    local e = ctx.book and ctx.book[itemID]
    local p = type(e) == "table" and tonumber(e.p)
    if p and p > 0 then return p end
end

local function DisenchantValue(quality, itemLevel, classID)
    local skill = ctx.skills["Enchanting"]
    if not skill or not itemLevel then return nil end
    local band
    for _, b in ipairs(DE_BANDS) do
        if itemLevel <= b[1] then band = b break end
    end
    if not band or skill < band[7] then return nil end
    local dust = (ns.AuctionPrice(band[2]) or 0) * band[3]
    local ess = (ns.AuctionPrice(band[4]) or 0) * band[5]
    local shard = ns.AuctionPrice(band[6]) or 0
    local value
    if quality == 3 then
        value = shard
    elseif classID == 2 then
        value = 0.20 * dust + 0.75 * ess + 0.05 * shard
    else
        value = 0.75 * dust + 0.20 * ess + 0.05 * shard
    end
    if value > 0 then return value end
end

-- Who can use these materials or this recipe: "you", an alt's name, or nil
local function ProfessionUser(profs, cloth)
    for _, prof in ipairs(profs) do
        local skill = ctx.skills[prof]
        if skill and (not cloth or cloth <= skill + REACH) then
            if prof ~= "Cooking" or skill >= COOKING_MIN then return "you", prof end
        end
    end
    for _, alt in ipairs(ctx.alts) do
        for _, prof in ipairs(profs) do
            local skill = alt.profs[prof]
            if skill and (not cloth or cloth <= skill + REACH) then
                if prof ~= "Cooking" or skill >= COOKING_MIN then return alt.name, prof end
            end
        end
    end
end

-- Our own money text: the game's GetCoinTextureString fails on this client
local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
local function Money(c)
    c = math.floor((tonumber(c) or 0) + 0.5)
    local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. GOLD end
    if s > 0 then parts[#parts + 1] = s .. SILVER end
    if k > 0 or #parts == 0 then parts[#parts + 1] = k .. COPPER end
    return table.concat(parts, " ")
end
ns.Money = Money

-- The best of vendor / auction / disenchant. Returns verdict, reason, value of the whole stack.
local function BestPrice(itemID, vendor, count, de, bound)
    -- no scan yet on this realm: don't guess, keep it
    if not ns.HasPrices() then
        return "K", 0, "No auction prices yet: open the auction house and press \"Bags QoL: Scan\"."
    end
    -- a soulbound item can't go to the auction house, whatever its unbound copies sell for
    local ah = (not bound) and ns.AuctionPrice(itemID) or nil
    local best, bestValue, reason = "S", vendor * count, "Sells to a vendor for " .. Money(vendor * count) .. "."
    local net = ah and ah * AUCTION_FACTOR
    if net and (net - vendor) * count >= AUCTION_MIN_GAIN and net >= vendor * AUCTION_MIN_RATIO then
        best, bestValue = "A", ah * count
        reason = ("Auction house: about %s each, vendor only %s."):format(Money(ah), Money(vendor))
        local age = ns.PriceAge(itemID)
        if age and age > ns.OLD_DAYS then
            reason = reason .. (" (price %d days old: scan again)"):format(math.floor(age))
        end
    end
    if de then
        local deNet = de / 1.15
        local compare = best == "A" and ah * AUCTION_FACTOR or vendor
        if deNet > compare then
            best, bestValue = "D", de
            reason = ("Disenchanting gives about %s in materials, more than selling it."):format(Money(de))
        end
    end
    if best == "S" and vendor == 0 then
        if ah then
            return "A", ah * count, "No vendor price, but it sells on the auction house."
        end
        return "K", 0, "It can't be sold to a vendor."
    end
    return best, bestValue, reason
end

---------------------------------------------------------------------------
-- For the tooltip: vendor, auction and disenchant side by side, for green and blue gear.
-- Returns nil for anything else. { vendor, ah, ahNet, de, deNet, best, rows = { {id, count, chance, price} },
-- needSkill, skill, bound }
---------------------------------------------------------------------------
function ns.SellOptions(link, bound)
    if not link then return nil end
    local name, _, quality, itemLevel, _, _, _, _, _, _, sellPrice, classID, _, bindType = GetInfo(link)
    if not name or not (classID == 2 or classID == 4) or not (quality == 2 or quality == 3) or not itemLevel then
        return nil
    end
    if not ctx.skills then ns.BeginScan() end
    local itemID = tonumber(link:match("item:(%d+)"))
    bound = bound or bindType == 1
    local out = { vendor = sellPrice or 0, bound = bound }
    out.ah = (not bound) and itemID and ns.AuctionPrice(itemID) or nil
    out.ahNet = out.ah and out.ah * AUCTION_FACTOR or nil

    local band
    for _, b in ipairs(DE_BANDS) do
        if itemLevel <= b[1] then band = b break end
    end
    local skill = ctx.skills and ctx.skills["Enchanting"]
    if band and skill then
        out.skill, out.needSkill = skill, band[7]
        local dustP, essP, shardP
        if quality == 3 then dustP, essP, shardP = 0, 0, 1
        elseif classID == 2 then dustP, essP, shardP = 0.20, 0.75, 0.05
        else dustP, essP, shardP = 0.75, 0.20, 0.05 end
        out.rows = {}
        if dustP > 0 then table.insert(out.rows, { id = band[2], count = band[3], chance = dustP, price = ns.AuctionPrice(band[2]) }) end
        if essP > 0 then table.insert(out.rows, { id = band[4], count = band[5], chance = essP, price = ns.AuctionPrice(band[4]) }) end
        table.insert(out.rows, { id = band[6], count = 1, chance = shardP, price = ns.AuctionPrice(band[6]) })
        if skill >= band[7] then
            out.de = DisenchantValue(quality, itemLevel, classID)
            out.deNet = out.de and out.de / 1.15 or nil
        end
    end
    if ns.HasPrices() and itemID then
        out.best = BestPrice(itemID, out.vendor, 1, out.de, bound)
    end
    return out
end

---------------------------------------------------------------------------
-- The verdict of one bag slot
-- info: C_Container item info; quest: true when the game marks it as a quest item
---------------------------------------------------------------------------
function ns.Evaluate(info, isQuest, startsQuest)
    local itemID, link, count = info.itemID, info.hyperlink, info.stackCount or 1
    local name, _, quality, itemLevel, minLevel, _, _, _, equipLoc, _, sellPrice, classID, subclassID = GetInfo(link or itemID)
    if not name then return "K", "Loading item data...", 0, true end
    quality = quality or info.quality or 1
    local vendor = (info.hasNoValue and 0) or sellPrice or 0
    local bound = info.isBound and true or false

    if startsQuest then
        return "Q", "Starts a quest.", 0
    end
    if isQuest or classID == 12 then
        return "Q", "Quest item: RestedXP and your quests decide when it goes.", 0
    end
    if KEEP_IDS[itemID] then return "K", "Always kept.", 0 end
    for _, n in ipairs(KEEP_NAMES) do
        if name:find(n, 1, true) then return "K", "Always kept.", 0 end
    end

    if quality == 0 then
        -- a grey with an auction price is judged by price (some sell well); otherwise vendor trash
        if ns.HasPrices() and ns.AuctionPrice(itemID) and not bound then
            local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
            if v ~= "K" then return v, "Poor quality (grey). " .. why, value end
        end
        return "S", "Poor quality (grey): vendor trash.", vendor * count
    end

    -- Gear
    if classID == 2 or classID == 4 then
        if equipLoc == "INVTYPE_BODY" or equipLoc == "INVTYPE_TABARD" then
            return "K", "Shirt or tabard: kept for looks.", 0
        end
        -- every class can use a fishing pole (only Fishing skill is needed)
        if classID == 2 and subclassID == 20 then
            return "K", "Fishing pole: kept.", 0
        end
        local slots = SLOTS[equipLoc]
        local allowed = (classID == 2 and WEAPON or ARMOR)[ctx.class]
        local usable = slots and allowed and allowed[subclassID]
        -- armor: not lighter than what you wear there (a plate wearer doesn't upgrade to cloth)
        local wornSub = classID == 4 and ctx.equippedSub and ctx.equippedSub[equipLoc]
        local lighter = classID == 4 and subclassID >= 1 and subclassID <= 4
            and wornSub and wornSub >= 1 and wornSub <= 4 and subclassID < wornSub
        if usable and not lighter then
            local worn = ctx.equipped[equipLoc] or 0
            -- an upgrade only if it's for your level: old gear (more than 10 levels below you) is judged by price
            local ml = minLevel or 0
            if (itemLevel or 0) > worn and ml <= ctx.level + 3 and ml >= ctx.level - 10 then
                -- (5th value: an upgrade, for the green arrow on the icon)
                return "K", ("Better than what you wear (item level %d vs %d)."):format(itemLevel, worn), 0, nil, true
            end
        end
        if quality >= 4 then return "K", "Epic: decide yourself.", 0 end
        local de = (quality == 2 or quality == 3) and DisenchantValue(quality, itemLevel, classID) or nil
        local v, value, why = BestPrice(itemID, vendor, count, de, bound)
        if not usable and slots then why = "You can't use it. " .. why end
        return v, why, value
    end

    -- Consumables you use: potions, elixirs, flasks, scrolls, food, weapon stones and oils, bandages.
    -- Anything else (crates, odd items) is judged by its auction price.
    if classID == 0 then
        -- item enhancements: oils for casters, stones for melee; armor kits and the rest go by price
        if subclassID == 6 then
            -- Wizard and Mana Oil help spellcasters; stones and Shadow/Frost Oil go on melee weapons
            local oil = name:find("Wizard Oil", 1, true) or name:find("Mana Oil", 1, true)
            local stone = name:find("Sharpening Stone", 1, true) or name:find("Weightstone", 1, true)
                or name:find("Shadow Oil", 1, true) or name:find("Frost Oil", 1, true)
            local yours = (oil and MANA_CLASSES[ctx.class]) or (stone and MELEE_CLASSES[ctx.class])
            if not yours then
                local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
                return v, "Enhancement kept only if your class uses it (oils for casters, stones for melee). " .. why, value
            end
        end
        if USEFUL_CONSUMABLE[subclassID] then
            -- food and drink go out of date faster (better food every 10 levels); potions and the rest after 20
            local gap = subclassID == 5 and 10 or 20
            if (minLevel or 0) > 0 and minLevel < ctx.level - gap then
                -- too low to be useful to you: it goes, but to whoever pays more (auction house or vendor)
                local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
                return v, ("Too low for you (level %d). "):format(minLevel) .. why, value
            end
            return "K", "Consumable you can still use.", 0
        end
        if bound or not ns.AuctionPrice(itemID) then
            -- something to open (crates, pouches) stays; otherwise nobody sells it at the auction house: vendor
            if info.hasLoot then return "K", "Open it first.", 0 end
            if ns.HasPrices() and vendor > 0 then
                return "S", (bound and "Soulbound, it can't go on the auction house: vendor for "
                    or "Nobody sells it on the auction house: vendor for ") .. Money(vendor * count) .. ".", vendor * count
            end
            if bound then return "K", "Soulbound: it can't go on the auction house.", 0 end
            return "K", "No auction price: kept.", 0
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return v, why, value
    end

    -- Trade goods
    if classID == 7 then
        local profs = GOODS_PROFESSION[subclassID]
        if not profs and DYES[itemID] then profs = { "Tailoring", "Leatherworking" } end
        if profs then
            local who, prof = ProfessionUser(profs, CLOTH_TIER[itemID])
            if who == "you" then return "K", "Used by your " .. prof .. ".", 0 end
            if who then return "K", ("Used by %s's %s: mail it."):format(who, prof), 0 end
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return v, "No profession of yours uses it. " .. why, value
    end

    -- Recipes
    if classID == 9 then
        -- books (subclass 0): class books and grimoires (your demons' spells) are kept
        if subclassID == 0 then return "K", "Book or grimoire: kept.", 0 end
        local prof = RECIPE_PROFESSION[subclassID]
        if prof then
            local who = ProfessionUser({ prof })
            if who == "you" then return "K", "Recipe for your " .. prof .. ".", 0 end
            if who then return "K", ("Recipe for %s's %s: mail it."):format(who, prof), 0 end
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return v, "None of your characters can learn it. " .. why, value
    end

    -- Miscellaneous: pets and mounts are kept; the rest is judged by its price when it has one
    if classID == 15 then
        if subclassID == 2 then return "K", "A pet you can learn.", 0 end
        if subclassID == 5 then return "K", "A mount.", 0 end
        if ns.AuctionPrice(itemID) and not info.isBound then
            local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
            return v, why, value
        end
        if info.isBound then return "K", "Soulbound: it can't go on the auction house.", 0 end
        return "K", "No auction price: kept.", 0
    end

    -- Bags, ammo, reagents, keys: keep
    return "K", "Kept by default.", 0
end
