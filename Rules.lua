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
    -- what lets you into a raid or a dungeon (it's no key: it doesn't go on the keyring)
    [16309] = "It lets you into Onyxia's Lair: always kept.",       -- Drakefire Amulet
    [12344] = "It lets you into Upper Blackrock Spire: always kept.", -- Seal of Ascension
    [12846] = "Wear it in the Plaguelands to loot Scourgestones for the Argent Dawn: always kept.", -- Argent Dawn Commission
}
-- Healthstones, Soulstones, Spellstones, Firestones and Hearthstones by their ID, so they are kept in every
-- language of the game (the names below only catch new ones on English clients)
for _, id in ipairs({ 1199, 1229, 1254, 5232, 5509, 5510, 5511, 5512, 5522, 5721, 9421, 13602, 13603, 13699, 13700,
    13701, 16892, 16893, 16895, 16896, 19004, 19005, 19006, 19007, 19008, 19009, 19010, 19011, 19012, 19013,
    268646, 278162, 282006, 284163, 284164 }) do
    KEEP_IDS[id] = true
end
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
    DRUID   = { [4] = 1, [5] = 1, [10] = 1, [13] = 1, [15] = 1 }, -- (no polearms in the Classic era)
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
-- (the two tables above are only for materials the game's recipes don't name: see Data_Professions.lua)
local REACH = 75 -- a material is kept when its first skill-up is within your skill + 75
-- Dyes, bleach and salt: used by Tailoring and Leatherworking
local DYES = {
    [2604] = true, [2605] = true, [4340] = true, [4341] = true, [4342] = true, [6260] = true,
    [6261] = true, [10290] = true, [2324] = true, [2325] = true, [4289] = true, [8150] = true,
}
-- Classes that shoot arrows and bullets (for the others ammo and quivers go by price)
local AMMO_CLASSES = { HUNTER = true, WARRIOR = true, ROGUE = true }
-- Consumable subclasses you use yourself: 1 potion, 2 elixir, 3 flask, 4 scroll, 5 food and drink, 7 bandage
local USEFUL_CONSUMABLE = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [7] = true }
-- Engineering's bombs, dynamite, dummies and devices: kept by an engineer, who can use them
local EXPLOSIVE = {}
for _, id in ipairs({ 4358, 4360, 4365, 4366, 4367, 4370, 4374, 4378, 4380, 4384, 4388, 4390, 4392, 4394, 4395, 4398, 4403, 4852, 6714,
    10507, 10514, 10562, 10586, 10646, 15993, 16005, 16023, 16040, 18232, 18588, 18594, 18641,
    260792, 260793, 260795, 260797, 260798, 260800, 260803, 260805, 260809, 260814, 260816, 260817, 260818 }) do -- (WoW Forever's own)
    EXPLOSIVE[id] = true
end
local MANA_CLASSES = { MAGE = true, WARLOCK = true, PRIEST = true, DRUID = true, SHAMAN = true, PALADIN = true }
local MELEE_CLASSES = { WARRIOR = true, ROGUE = true, PALADIN = true, SHAMAN = true, DRUID = true, HUNTER = true }
-- Stones and oils for weapons, by item ID (the game files them under "other", and some oils under Enchanting)
local WEAPON_BUFF = {}
for _, id in ipairs({ 20744, 20745, 20746, 20747, 20748, 20749, 20750, 23123, 287979 }) do
    WEAPON_BUFF[id] = MANA_CLASSES   -- Wizard and Mana Oils
end
for _, id in ipairs({ 2862, 2863, 2871, 7964, 12404, 18262, 23122, 211845, 287978, 287980, -- Sharpening Stones
    3239, 3240, 3241, 7965, 12643,   -- Weightstones
    3824, 3829 }) do                 -- Shadow Oil, Frost Oil
    WEAPON_BUFF[id] = MELEE_CLASSES
end
-- (never too low: the best stones and the only oils of their kind, and two strong ones that need level 1)
local LAST_BUFF = { [12404] = true, [12643] = true, [3824] = true, [3829] = true, [287979] = true, [287980] = true }
-- Low level, but nothing better replaces them: never "too low" for the classes that use them
local ANY_CLASS = setmetatable({}, { __index = function() return true end })
local STILL_GOOD = {
    -- potions: Swiftness, Free Action, Swim Speed, Lesser Invisibility, Invisibility, Magic Resistance,
    -- Lesser Stoneshield, Dreamless Sleep, Jungle Remedy
    [2459] = ANY_CLASS, [5634] = ANY_CLASS, [6372] = ANY_CLASS, [3823] = ANY_CLASS, [9172] = ANY_CLASS,
    [9036] = ANY_CLASS, [4623] = ANY_CLASS, [12190] = ANY_CLASS, [2633] = ANY_CLASS,
    -- (the same Swiftness and Free Action, needing level 1), Restorative
    [287975] = ANY_CLASS, [288898] = ANY_CLASS, [287976] = ANY_CLASS, [9030] = ANY_CLASS,
    -- Holy, Shadow, Fire, Frost and Nature Protection
    [6051] = ANY_CLASS, [6048] = ANY_CLASS, [6049] = ANY_CLASS, [6050] = ANY_CLASS, [6052] = ANY_CLASS,
    -- Water Breathing (both), Water Walking, Detect Lesser Invisibility, Catseye, Detect Undead, Dream Vision
    [5996] = ANY_CLASS, [18294] = ANY_CLASS, [8827] = ANY_CLASS, [3828] = ANY_CLASS, [10592] = ANY_CLASS,
    [9154] = ANY_CLASS, [9197] = ANY_CLASS,
    -- elixirs: Arcane, Greater Intellect, Fire Power, Frost Power, Sages; Greater Agility, Gift of Arthas
    [9155] = MANA_CLASSES, [9179] = MANA_CLASSES, [6373] = MANA_CLASSES, [17708] = { MAGE = true }, [13447] = MANA_CLASSES,
    [9187] = MELEE_CLASSES, [9088] = MELEE_CLASSES,
    -- food: Nightfin Soup, Runn Tum Tuber Surprise, Sagefish Delight; Grilled Squid, Dragonbreath Chili; Thistle Tea
    [13931] = MANA_CLASSES, [18254] = MANA_CLASSES, [21217] = MANA_CLASSES,
    [13928] = MELEE_CLASSES, [12217] = MELEE_CLASSES, [7676] = { ROGUE = true, DRUID = true },
}
local LAST_FOOD = 45 -- no better everyday food after this required level
-- What your spells and poisons use up
local REAGENT = {
    [17020] = { MAGE = true }, [17031] = { MAGE = true }, [17032] = { MAGE = true }, -- Arcane Powder, Runes
    [17056] = { MAGE = true, PRIEST = true },                                        -- Light Feather
    [17028] = { PRIEST = true }, [17029] = { PRIEST = true },                        -- Candles
    [17033] = { PALADIN = true }, [21177] = { PALADIN = true },                      -- Symbols
    [17030] = { SHAMAN = true }, [17057] = { SHAMAN = true }, [17058] = { SHAMAN = true }, -- Ankh, Scales, Fish Oil
    [5565] = { WARLOCK = true }, [16583] = { WARLOCK = true },                       -- Infernal Stone, Figurine
}
for _, id in ipairs({ 17021, 17026, 17034, 17035, 17036, 17037, 17038 }) do REAGENT[id] = { DRUID = true } end -- Wild plants, Seeds
-- (Flash and Blinding Powder, the poisons' ingredients, and the vials they go in)
for _, id in ipairs({ 5140, 5530, 2928, 2930, 5173, 8923, 8924, 3371, 3372, 8925 }) do REAGENT[id] = { ROGUE = true } end
-- The tools of a profession, kept while you have it
local TOOLS = {
    [2901] = { "Mining" }, [7005] = { "Skinning" }, [269716] = { "Skinning" }, [12709] = { "Skinning" },
    [5956] = { "Blacksmithing", "Engineering" }, [285279] = { "Blacksmithing", "Engineering" },
    [285280] = { "Blacksmithing", "Engineering" }, [285281] = { "Blacksmithing", "Engineering" },
    [6219] = { "Engineering" }, [10498] = { "Engineering" }, [7148] = { "Engineering" }, [18587] = { "Engineering" },
    [260811] = { "Engineering", "Mining", "Skinning", "Blacksmithing" }, -- Gnomish Army Knife
    [6218] = { "Enchanting" }, [6339] = { "Enchanting" }, [11130] = { "Enchanting" }, [11145] = { "Enchanting" },
    [16207] = { "Enchanting" }, -- Runed Copper, Silver, Golden, Truesilver and Arcanite Rods
    [9149] = { "Alchemy" }, [13503] = { "Alchemy" }, [15846] = { "Leatherworking" }, [4471] = { "Cooking" }, [4470] = { "Cooking" },
}
-- Below this Cooking skill, meat is not worth keeping
local COOKING_MIN = 25

---------------------------------------------------------------------------
-- Disenchanting: what an item gives comes from Data_Money.lua (ns.Disenchant)
-- (on WoW Forever any Enchanting skill disenchants any item, as in the original game)
---------------------------------------------------------------------------
-- Green weapons of item level 21 to 30: sources disagree on their essence (Astral, or still Greater Magic).
-- A disenchant can't be undone, so the cheaper of the two is counted.
local GREATER_MAGIC, ASTRAL = 10939, { [10998] = true, [11082] = true }

---------------------------------------------------------------------------
-- Context, read once per refresh
---------------------------------------------------------------------------
local ctx = {}
local noDisenchant = {} -- itemID -> does its tooltip say it can't be disenchanted? (ns.NoDisenchant)
local knownRecipe = {} -- recipe -> do you know it already? (KnowsRecipe); the "no" answers are asked again with the context

-- The game names professions in your language, Bags QoL by their English name (ns.PROF_NAME).
-- Each profession's own spell has the profession's name in every language, so it tells which one it is.
local PROF_SPELL = {
    [129] = 3273, [164] = 2018, [165] = 2108, [171] = 2259, [182] = 2366, [185] = 2550,
    [186] = 2575, [197] = 3908, [202] = 4036, [333] = 7411, [356] = 7620, [393] = 8613,
}
local profLocal -- the name in your language -> the English name
local function English(name, line)
    local names = ns.PROF_NAME or {}
    if line and names[line] then return names[line] end
    if not profLocal then
        local t = {}
        local Name = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
        for l, spell in pairs(PROF_SPELL) do
            local ok, n = pcall(Name, spell)
            if ok and type(n) == "string" and n ~= "" and names[l] then t[n] = names[l] end
        end
        if next(t) then profLocal = t end -- (else asked again next time)
    end
    return profLocal and profLocal[name] or name
end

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
                    local name, _, rank, _, _, _, line = GetProfessionInfo(index)
                    if name then t[English(name, line)] = rank or 0 end
                end
            end
        end)
    end
    if next(t) == nil and GetNumSkillLines and GetSkillLineInfo then
        pcall(function()
            for i = 1, GetNumSkillLines() do
                local name, isHeader, _, rank = GetSkillLineInfo(i)
                if name and not isHeader then t[English(name)] = rank or 0 end
            end
        end)
    end
    return t
end

-- Every character of yours that Bags QoL has seen, with its professions: { ["Name-Surname"] = { name, class, profs } }
-- (realm is the surname on this client: see ns.Realm)
function ns.SaveMe(skills)
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.chars = BagsQoLDB.chars or {}
    local name, realm = UnitName("player"), ns.Realm()
    if not name or realm == "" then return end
    BagsQoLDB.chars[name .. "-" .. realm] = {
        name = name, realm = realm, server = ns.ServerId(), class = select(2, UnitClass("player")),
        faction = UnitFactionGroup("player"), profs = skills, t = time(),
    }
end

-- Your other characters on this server and faction, and their professions
-- (ofKey: the others as seen by that character of yours, you included)
local function ReadAlts(ofKey)
    local out = {}
    local chars = BagsQoLDB and BagsQoLDB.chars
    local me, realm, faction = UnitName("player"), ns.Realm(), UnitFactionGroup("player")
    if type(chars) ~= "table" then return out end
    local myKey, server = ofKey or (me or "") .. "-" .. realm, ns.ServerId()
    local of = ofKey and chars[ofKey]
    if type(of) == "table" then
        server, faction = of.server or server, of.faction or faction
        if not of.server then realm = of.realm or realm end
    end
    local function Here(c)
        if c.server then return c.server == server end
        -- (saved before 1.4.3, without its server)
        return c.realm and c.realm ~= "" and (c.realm == realm or c.realm == GetRealmName())
    end
    local times = {}
    for key, c in pairs(chars) do
        if type(c) == "table" and key ~= myKey and Here(c) and c.faction == faction and type(c.profs) == "table" then
            out[#out + 1] = { key = key, name = c.name, realm = c.realm, profs = c.profs }
            times[c.name or ""] = (times[c.name or ""] or 0) + 1
        end
    end
    -- the surname too when it has your name, or two of them share one
    for _, a in ipairs(out) do
        if a.realm and (a.name == me or times[a.name or ""] > 1) then a.name = a.name .. " " .. a.realm end
    end
    table.sort(out, function(a, b) return a.key < b.key end) -- (always the same one first)
    return out
end

-- How strong gear is, as the item level a green would need to match it: at the same item level a blue has more stats
-- than a green, and an epic more than a blue (a green's stats grow with (level - 4) / 2, a blue's with
-- (level - 1.84) / 1.6, an epic's with (level - 1.3) / 1.3). Weapons are mostly damage, where quality counts less.
local function Strength(quality, itemLevel, classID)
    quality, itemLevel = quality or 1, itemLevel or 0
    if itemLevel <= 0 then return 0 end
    if quality < 2 then return itemLevel * 0.85 end
    if quality == 2 then return itemLevel end
    if classID == 2 then return itemLevel + 6 * (math.min(quality, 4) - 2) end
    if quality == 3 then return (itemLevel - 1.84) * 1.25 + 4 end
    return (itemLevel - 1.3) * 2 / 1.3 + 4
end

-- the lowest item level in these slots, and the lowest strength: nil when one of them holds the other kind of item
-- (a shield where a weapon could go), as the two can't be compared. weapon: is the place for a weapon.
local function EquippedLevel(slots, weapon)
    local lowest, weakest, mixed
    for _, slot in ipairs(slots) do
        local link = GetInventoryItemLink("player", slot)
        local lvl, pow = 0, 0
        if link then
            local _, _, quality, itemLevel, _, _, _, _, _, _, _, classID = GetInfo(link)
            lvl, pow = itemLevel or 0, Strength(quality, itemLevel, classID)
            if (classID == 2) ~= weapon then mixed = true end
        end
        if not lowest or lvl < lowest then lowest = lvl end
        if not weakest or pow < weakest then weakest = pow end
    end
    return lowest or 0, not mixed and (weakest or 0) or nil
end

-- Prices, professions, alts and worn gear change rarely: read them again only when asked
-- (bag opened, skill or gear changed) or every 30 seconds at most
local CONTEXT_SECONDS = 30
local contextAt
local otherCtx = {} -- the same for your other characters, from what was saved: see OtherContext

-- What you wear: item level and armor type by slot, whether you fight with two weapons, false while the game is
-- still loading an item (its level would read 0), and the strength by slot
local function ReadWorn(class, level)
    local eq, sub, loaded, pow = {}, {}, true, {}
    for loc, slots in pairs(SLOTS) do
        eq[loc], pow[loc] = EquippedLevel(slots, (loc:find("WEAPON") or loc:find("RANGED") or loc:find("THROWN")) and true or false)
        local link = GetInventoryItemLink("player", slots[1])
        sub[loc] = link and select(13, GetInfo(link)) or nil
        for _, slot in ipairs(slots) do
            local l = GetInventoryItemLink("player", slot)
            if l and not GetInfo(l) then loaded = false end
        end
    end
    -- one-handers: only dual-wielders compare with the lower of both hands; the others with the main hand
    local dual = class == "WARRIOR" or class == "ROGUE" or (class == "HUNTER" and level >= 20)
    if not dual then eq.INVTYPE_WEAPON, pow.INVTYPE_WEAPON = EquippedLevel({ 16 }, true) end
    -- (an off-hand weapon is usable once Dual Wield is learned: warriors and hunters at 20, rogues at 10)
    if IsPlayerSpell then dual = IsPlayerSpell(674) end
    -- with a two-hander, one-handers and off-hands compete with it, not with the empty off-hand
    local mh = GetInventoryItemLink("player", 16)
    if mh and select(9, GetInfo(mh)) == "INVTYPE_2HWEAPON" then
        local l, p = eq.INVTYPE_2HWEAPON or 0, pow.INVTYPE_2HWEAPON or 0
        for _, k in ipairs({ "INVTYPE_WEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_SHIELD", "INVTYPE_HOLDABLE" }) do
            eq[k] = math.max(eq[k] or 0, l)
            -- (a shield or something held in the off-hand isn't compared with it by quality)
            pow[k] = k:find("WEAPON") and math.max(pow[k] or 0, p) or nil
        end
    end
    return eq, sub, dual, loaded, pow
end

-- Your level and what you wear, saved with your bags (me: BagsQoLDB.inv["Name-Surname"]), so your other characters
-- judge your items as yours. Not saved while the game is loading them, or when it says you wear nothing at all.
function ns.SaveWorn(me)
    local level, class = UnitLevel("player"), select(2, UnitClass("player"))
    if not level or level < 1 then return end
    local eq, sub, dual, loaded, pow = ReadWorn(class, level)
    local any = false
    for _, l in pairs(eq) do if l > 0 then any = true end end
    if not loaded or not (any or not me.worn) then return end
    me.level, me.worn = level, { eq = eq, pow = pow, sub = sub, dual = dual and true or false }
end

-- Another character of yours ("Name-Surname") in the place of you: class, level, professions and gear as they were
-- when you last played it. No level (not played since Bags QoL saves it): its gear is kept, see ns.Evaluate.
local function OtherContext(key)
    local c = otherCtx[key]
    if not c then
        local inv = BagsQoLDB and BagsQoLDB.inv and BagsQoLDB.inv[key]
        local char = BagsQoLDB and BagsQoLDB.chars and BagsQoLDB.chars[key]
        inv, char = type(inv) == "table" and inv or {}, type(char) == "table" and char or {}
        local worn = type(inv.worn) == "table" and inv.worn or {}
        local name, realm = inv.name or char.name or key:match("^([^-]+)") or key, inv.realm or char.realm
        if name == UnitName("player") and realm then name = name .. " " .. realm end -- (its surname)
        c = { name = name, class = inv.class or char.class, level = inv.worn and inv.level or nil,
            skills = type(char.profs) == "table" and char.profs or {}, alts = ReadAlts(key),
            equipped = worn.eq or {}, strength = worn.pow or {}, equippedSub = worn.sub or {}, dual = worn.dual }
        otherCtx[key] = c
    end
    c.book, c.prices = ctx.book, ctx.prices -- (one price book for all)
    return c
end

-- Runs one of the functions below as if you were that character of yours (at most 5 results)
local function As(key, fn, ...)
    local mine = ctx
    ctx = OtherContext(key)
    local ok, a, b, c, d, e = pcall(fn, ...)
    ctx = mine
    if not ok then error(a, 0) end
    return a, b, c, d, e
end

-- Our reasons talk to you: about another character's items they name it
local ABOUT = {
    { "Used by your ", "Used by %s's " }, { "Tool for your ", "Tool for %s's " }, { "For your Engineering", "For %s's Engineering" }, { "Recipe for your ", "Recipe for %s's " },
    { "Reagent for your class", "Reagent for %s's class" }, { "you have ", "has " },
    { "than what you wear", "than what %s wears" }, { "You can wear it", "%s can wear it" },
    { "You can't use it", "%s can't use it" }, { "Too low for you", "Too low for %s" },
    { "For your weapon: you can still use it.", "For its weapon: %s can still use it." },
    { "Consumable you can still use.", "Consumable %s can still use." }, { "Your class doesn't use it", "%s's class doesn't use it" },
}
local function About(why, name)
    if type(why) ~= "string" then return why end
    for _, p in ipairs(ABOUT) do
        local a, b = why:find(p[1], 1, true)
        if a then why = why:sub(1, a - 1) .. p[2]:gsub("%%s", function() return name end) .. why:sub(b + 1) end
    end
    return why
end

function ns.ForgetContext()
    contextAt = nil
end

function ns.BeginScan(force)
    ctx.level = UnitLevel("player")
    if not force and contextAt and GetTime() - contextAt < CONTEXT_SECONDS then return end
    contextAt = GetTime()
    otherCtx = {}
    for id, known in pairs(knownRecipe) do if not known then knownRecipe[id] = nil end end
    for id, no in pairs(noDisenchant) do if not no then noDisenchant[id] = nil end end
    ctx.skills = ReadSkills()
    if next(ctx.skills) then ns.SaveMe(ctx.skills) end
    -- right after login the game may not know your faction yet: then read the prices again next time
    local faction = UnitFactionGroup("player")
    local book = faction and ns.PriceBook and ns.PriceBook()
    ctx.book, ctx.prices = book and book.items or nil, book or nil
    if not faction or not ns.HasPrices() then contextAt = nil end
    ctx.alts = ReadAlts()
    ctx.class = select(2, UnitClass("player"))
    local _
    ctx.equipped, ctx.equippedSub, ctx.dual, _, ctx.strength = ReadWorn(ctx.class, ctx.level)
end

-- true once Bags QoL has scanned the auction house on this server and faction
function ns.HasPrices()
    return ctx.book ~= nil and next(ctx.book) ~= nil
end

-- Green and blue gear comes in versions ("of the Eagle", "of the Champion"...) that share one item ID but not
-- one price. On this client a version is a bonus ID in the item's link (the old suffix field stays empty):
-- item : ID : enchant : 4 gems : suffix : unique : level : spec : modifiers : context : how many bonuses : bonuses...
-- Returns "itemID:version", or nil for an item without versions.
local NO_VERSION = { ["3524"] = true } -- a bonus that plain items have too
function ns.Version(link)
    local data = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not data then return nil end
    local f, n = {}, 0
    for v in (data .. ":"):gmatch("([^:]*):") do n = n + 1 f[n] = v end
    local parts = {}
    if f[7] and f[7] ~= "" and f[7] ~= "0" then parts[1] = "s" .. f[7] end
    for i = 14, 13 + (tonumber(f[13]) or 0) do
        local b = f[i]
        if b and b ~= "" and not NO_VERSION[b] then parts[#parts + 1] = b end
    end
    if #parts == 0 then return nil end
    table.sort(parts)
    return f[1] .. ":" .. table.concat(parts, ",")
end

-- The auction price to use for an item: its entry { p = copper each, n = listed, t = time }, and for gear that
-- comes in versions (link needed):
--   "own": the price of this very version (at least MIN_LIKE listed)
--   "few": the price of all its versions, because too few like it were listed
--   "old": the price of all its versions, from a scan that couldn't tell how many of each there are
-- third result, for "few" and "old": the entry of the few like it, if any; fourth: true when that entry is
-- older than the last scan
-- (book: another price book than the one of the last refresh)
ns.MIN_LIKE = 3
function ns.PriceOf(itemID, link, book)
    book = book or ctx.prices
    local versions = book and book.versions
    local all = book and book.items and book.items[itemID]
    if type(all) ~= "table" then return nil end
    local key = ns.Version(link)
    if not key then return all end
    if type(versions) ~= "table" then return all, "old" end
    local mine = versions[key]
    if type(mine) == "table" and (mine.n or 0) >= ns.MIN_LIKE then return mine, "own" end
    if type(mine) ~= "table" then mine = nil end
    local last = math.max(all.t or 0, book.at or 0)
    -- (u counts for the last scan only: if a later one found none of the item, there is none of this version either)
    -- (u: how many of the item's auctions came without a link at that scan; true: unknown. With them, could
    -- there be enough like this one for a price of its own? Then nothing is said about how many are listed.)
    local u = (all.t or 0) >= last and all.u
    local maybe = u and (u == true or (mine and mine.n or 0) + u >= ns.MIN_LIKE)
    return all, maybe and "old" or "few", mine, mine and (mine.t or 0) < last or nil
end

-- how many days old an item's price is (nil: no price)
function ns.PriceAge(itemID, link)
    local e = ns.PriceOf(itemID, link)
    if e and e.t then return (time() - e.t) / 86400 end
end

-- (link: for gear, whose versions have their own prices)
function ns.AuctionPrice(itemID, link)
    local e = link and ns.PriceOf(itemID, link) or ctx.book and ctx.book[itemID]
    local p = type(e) == "table" and tonumber(e.p)
    if p and p > 0 then return p end
end

-- Does the game's own tooltip of an item have this line? (text: one of the game's texts, in any language)
local function TooltipSays(itemID, text)
    if not (text and C_TooltipInfo and C_TooltipInfo.GetItemByID) then return false end
    local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
    for _, line in ipairs(ok and type(data) == "table" and data.lines or {}) do
        if line.leftText == text then return true end
    end
    return false
end

-- Cosmetic gear (its tooltip says "Cosmetic"; the item data may call it cloth): only for looks
local cosmetic = {}
function ns.IsCosmetic(itemID)
    if not itemID then return false end
    if cosmetic[itemID] == nil then
        local ok, yes = false, nil
        if C_Item and C_Item.IsCosmeticItem then ok, yes = pcall(C_Item.IsCosmeticItem, itemID) end
        local Instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
        local classID, subclassID
        if Instant then classID, subclassID = select(6, Instant(itemID)) end
        cosmetic[itemID] = (ok and yes and true) or (classID == 4 and subclassID == 5)
            or TooltipSays(itemID, ITEM_COSMETIC) or false
    end
    return cosmetic[itemID]
end

-- Gear the game doesn't let you disenchant: its tooltip says so, or it refused when you tried.
-- BagsQoLDB.noDE: itemID -> true (never), or the Enchanting skill that was too low for it
function ns.NoDisenchant(itemID)
    if not itemID then return false end
    local refused = BagsQoLDB and BagsQoLDB.noDE and BagsQoLDB.noDE[itemID]
    if refused == true then return true end
    if type(refused) == "number" and (ctx.skills and ctx.skills["Enchanting"] or 0) <= refused then return true end
    if noDisenchant[itemID] == nil then
        -- cosmetic items (like the Red Winter Hat) never give materials
        noDisenchant[itemID] = ns.IsCosmetic(itemID) or TooltipSays(itemID, ITEM_DISENCHANT_NOT_DISENCHANTABLE)
    end
    return noDisenchant[itemID]
end

-- the game refused to disenchant it (lowSkill: only because your skill is too low)
function ns.LearnNoDisenchant(itemID, lowSkill)
    BagsQoLDB.noDE = BagsQoLDB.noDE or {}
    BagsQoLDB.noDE[itemID] = not lowSkill or (ctx.skills and ctx.skills["Enchanting"]) or 0
end

-- What disenchanting an item gives: { { id, chance, count }, ... }, or nil when it can't be told
-- (shields and off-hand items give what weapons give)
local function DisenchantRows(quality, itemLevel, classID, equipLoc)
    local kind = (quality == 3 and 3) or (quality == 4 and 4) or (quality == 2 and ((classID == 2
        or equipLoc == "INVTYPE_SHIELD" or equipLoc == "INVTYPE_HOLDABLE") and 2 or 1)) or nil
    if not (kind and itemLevel and ns.Disenchant) then return nil end
    for _, row in ipairs(ns.Disenchant) do
        if row[1] == kind and itemLevel <= row[2] then
            local out = {}
            for i = 3, #row - 2, 3 do
                local id = row[i]
                if kind == 2 and ASTRAL[id] then
                    local a, b = ns.AuctionPrice(id), ns.AuctionPrice(GREATER_MAGIC)
                    if b and (not a or b < a) then id = GREATER_MAGIC end
                end
                out[#out + 1] = { id = id, chance = row[i + 1], count = row[i + 2] }
            end
            return out
        end
    end
end

local function DisenchantValue(quality, itemLevel, classID, itemID, equipLoc)
    if not ctx.skills["Enchanting"] or ns.NoDisenchant(itemID) then return nil end
    local value = 0
    for _, r in ipairs(DisenchantRows(quality, itemLevel, classID, equipLoc) or {}) do
        value = value + (ns.AuctionPrice(r.id) or 0) * r.chance * r.count
    end
    if value > 0 then return value end
end

-- Who can use these materials or this recipe: "you", an alt's name, or nil (notMe: only your alts)
local function ProfessionUser(profs, notMe)
    for _, prof in ipairs(profs) do
        local skill = not notMe and ctx.skills[prof]
        if skill then
            if prof ~= "Cooking" or skill >= COOKING_MIN then return "you", prof end
        end
    end
    for _, alt in ipairs(ctx.alts) do
        for _, prof in ipairs(profs) do
            local skill = alt.profs[prof]
            if skill then
                if prof ~= "Cooking" or skill >= COOKING_MIN then return alt.name, prof end
            end
        end
    end
end

-- Which professions use a material, from the game's recipes (Data_Professions.lua): { { profession, first
-- skill-up, last skill-up }, ... }, or nil when no recipe names it
local function Uses(itemID)
    local data = ns.REAGENT_USE and ns.REAGENT_USE[itemID]
    if not data then return nil end
    -- { profession, yellow, grey, yellow, grey, ... }: the skill spans where it gives skill-ups
    local out = {}
    for part in data:gmatch("[^;]+") do
        local u = {}
        for n in part:gmatch("%d+") do u[#u + 1] = tonumber(n) end
        u[1] = ns.PROF_NAME[u[1]]
        if u[1] then out[#out + 1] = u end
    end
    return out
end

-- Who can use this material: "you" or an alt's name, the profession, and the skill where it starts giving
-- skill-ups. A profession counts while the next span of skill-ups is within reach and not yet behind it.
local function MaterialUser(uses)
    local function Fits(skill, u) -- (returns where that span starts)
        if not skill or (u[1] == "Cooking" and skill < COOKING_MIN) then return nil end
        for k = 2, #u - 1, 2 do
            if skill <= u[k + 1] then return u[k] <= skill + REACH and u[k] or nil end
        end
    end
    for _, u in ipairs(uses) do
        local from = Fits(ctx.skills[u[1]], u)
        if from then return "you", u[1], from end
    end
    for _, alt in ipairs(ctx.alts) do
        for _, u in ipairs(uses) do
            local from = Fits(alt.profs[u[1]], u)
            if from then return alt.name, u[1], from end
        end
    end
end

-- What a vendor always sells an item for, each (Data_Money.lua): nil when none does, or only some
-- (limited stock, seasonal events), or only the other faction's vendors
function ns.VendorPrice(itemID)
    local v = ns.VendorBuy and ns.VendorBuy[itemID]
    if not v or v % 2 == 1 or math.floor(v / 4) % 2 == 1 then return nil end
    if math.floor(v / (UnitFactionGroup("player") == "Horde" and 128 or 64)) % 2 == 1 then return nil end
    return math.floor(v / 256) / ((ns.VendorStack and ns.VendorStack[itemID]) or 1)
end

-- Do you already know what this recipe teaches? (the game says so in the recipe's tooltip)
local function KnowsRecipe(itemID)
    if knownRecipe[itemID] == nil then
        knownRecipe[itemID] = TooltipSays(itemID, ITEM_SPELL_KNOWN)
    end
    return knownRecipe[itemID]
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

-- does the auction house pay clearly more than a vendor?
local function AuctionWins(ah, vendor, count)
    local net = ah * AUCTION_FACTOR
    return (net - vendor) * count >= AUCTION_MIN_GAIN and net >= vendor * AUCTION_MIN_RATIO
end

-- gear whose auction price is not the one of its own version: say so
local function VersionNote(itemID, link)
    local all, state, few, gone = ns.PriceOf(itemID, link)
    if state ~= "old" and state ~= "few" then return "" end
    local what
    if few and gone then
        what = ("one like this was last seen from %s."):format(Money(few.p))
    elseif state == "old" then
        what = "scan again for the price of this one."
    elseif few then
        what = ("only %d like this one listed, from %s."):format(few.n, Money(few.p))
    else
        what = "few or none like this one are listed."
    end
    return (" The auction price used (%s) is for all its versions: %s"):format(Money(all.p), what)
end

-- Gear with versions, whose label comes from the price of all of them (best: "S" or "D"), while the one or two like
-- this one cost clearly more than that label gives: their entry, and true when it's older than the last scan. Otherwise nil.
local function DearLikes(best, itemID, bound, link, vendor, de)
    if bound or best == "A" or best == "K" then return nil end
    local _, _, few, gone = ns.PriceOf(itemID, link)
    if few and AuctionWins(few.p, math.max(vendor, best == "D" and de and de * AUCTION_FACTOR or 0), 1) then
        return few, gone
    end
end

-- The best of vendor / auction / disenchant. Returns verdict, value of the whole stack, reason.
-- (link: only for gear, see ns.PriceOf)
local function BestPrice(itemID, vendor, count, de, bound, link)
    -- no scan yet on this server: don't guess, keep it
    if not ns.HasPrices() then
        return "K", 0, "No auction prices yet: open the auction house and press \"Bags QoL: Scan\"."
    end
    -- a soulbound item can't go to the auction house, whatever its unbound copies sell for
    local ah = (not bound) and ns.AuctionPrice(itemID, link) or nil
    -- nobody pays more at the auction house than what a vendor always sells it for
    local buy = ah and ns.VendorPrice(itemID)
    if buy and ah > buy then ah = buy else buy = nil end
    local best, bestValue, reason = "S", vendor * count, "Sells to a vendor for " .. Money(vendor * count) .. "."
    if ah and AuctionWins(ah, vendor, count) then
        best, bestValue = "A", ah * count
        reason = ("Auction house: about %s each, vendor only %s."):format(Money(ah), Money(vendor))
        if buy then reason = reason .. " (what a vendor sells it for)" end
        local age = ns.PriceAge(itemID, link)
        if age and age > ns.OLD_DAYS then
            reason = reason .. (" (price %d days old: scan again)"):format(math.floor(age))
        end
        -- grey and white items (not gear with versions) whose price comes from one or two listings, for little:
        -- often a hopeful price nobody pays. The vendor is sure.
        local e = not link and vendor > 0 and ns.PriceOf(itemID)
        local quality = e and select(3, GetInfo(itemID))
        if quality and quality <= 1 and (e.n or 0) < ns.MIN_LIKE and ah * count < 10000 then
            best, bestValue = "S", vendor * count
            reason = ("Only %d on sale at the auction house, at %s each: not a price to trust. Vendor for %s."):format(
                e.n or 0, Money(ah), Money(vendor * count))
        end
    end
    if de then
        -- (the materials are sold at the auction house: the same cut; and it must pay clearly more)
        local deNet = de * AUCTION_FACTOR
        local compare = best == "A" and ah * AUCTION_FACTOR or vendor
        if deNet - compare >= AUCTION_MIN_GAIN then
            best, bestValue = "D", de
            reason = ("Disenchanting gives about %s in materials, more than selling it."):format(Money(de))
        end
    end
    if buy and best == "S" then reason = reason .. (" A vendor sells it for %s: the auction house pays no more."):format(Money(buy)) end
    if best == "S" and vendor == 0 then
        if ah then
            return "A", ah * count, "No vendor price, but it sells on the auction house."
        end
        return "K", 0, "It can't be sold to a vendor."
    end
    return best, bestValue, reason
end

-- The special bags for gathered materials (Leatherworking, Inscription, Herbs, Enchanting, Engineering, Gems, Mining):
-- their titles say what is in them is worth. Not quivers, ammo pouches, soul bags and keyrings: that is for using.
function ns.IsGoodsBag(family)
    return family and bit and bit.band(family, 8 + 16 + 32 + 64 + 128 + 512 + 1024) ~= 0 or false
end

-- What the items in a list would sell for, also those kept for a profession (their own value is 0): the best of
-- auction and vendor, as in the Auction and Sell sections. Returns the total and one row per item, dearest first:
-- { id, n = how many, value }. Tools (a Mining Pick) don't count. Before the first scan: 0, nothing to go by.
function ns.GoodsWorth(list)
    local total, rows, byID = 0, {}, {}
    if not ns.HasPrices() then return total, rows end
    for _, e in ipairs(list or {}) do
        local info = e.info
        local id = info and info.itemID
        if id and e.classID ~= 2 then
            local n = info.stackCount or 1
            local vendor = select(11, GetInfo(info.hyperlink or id)) or 0
            local _, value = BestPrice(id, vendor, n, nil, info.isBound)
            local row = byID[id]
            if not row then
                row = { id = id, n = 0, value = 0 }
                byID[id] = row
                rows[#rows + 1] = row
            end
            row.n, row.value = row.n + n, row.value + value
            total = total + value
        end
    end
    table.sort(rows, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    return total, rows
end

---------------------------------------------------------------------------
-- For the tooltip: vendor, auction and disenchant side by side, for green and blue gear.
-- Returns nil for anything else. { vendor, ah, ahNet, de, deNet, best, rows = { {id, count, chance, price} },
-- bound, check = the entry of the few like it that cost more: look at the auction house first }
-- otherChar: "Name-Surname" of the character of yours whose item it is, or nil
---------------------------------------------------------------------------
function ns.SellOptions(link, bound, otherChar)
    if not link then return nil end
    if otherChar then return As(otherChar, ns.SellOptions, link, bound) end
    local name, _, quality, itemLevel, _, _, _, _, equipLoc, _, sellPrice, classID, _, bindType = GetInfo(link)
    if not name or not (classID == 2 or classID == 4) or not (quality == 2 or quality == 3) or not itemLevel then
        return nil
    end
    if not ctx.skills then ns.BeginScan() end
    local itemID = tonumber(link:match("item:(%d+)"))
    bound = bound or bindType == 1
    local out = { vendor = sellPrice or 0, bound = bound }
    out.ah = (not bound) and itemID and ns.AuctionPrice(itemID, link) or nil
    -- the price is the one of all its versions, not of this one
    local _, state = ns.PriceOf(itemID, link)
    out.allVersions = out.ah and (state == "few" or state == "old") or nil
    out.ahNet = out.ah and out.ah * AUCTION_FACTOR or nil

    local rows = DisenchantRows(quality, itemLevel, classID, equipLoc)
    if rows and ctx.skills and ctx.skills["Enchanting"] and not ns.NoDisenchant(itemID) then
        out.rows = rows
        for _, r in ipairs(rows) do r.price = ns.AuctionPrice(r.id) end
        out.de = DisenchantValue(quality, itemLevel, classID, itemID, equipLoc)
        out.deNet = out.de and out.de * AUCTION_FACTOR or nil
    end
    if ns.HasPrices() and itemID then
        out.best = BestPrice(itemID, out.vendor, 1, out.de, bound, link)
        out.check, out.checkGone = DearLikes(out.best, itemID, bound, link, out.vendor, out.de)
    end
    return out
end

---------------------------------------------------------------------------
-- The verdict of one bag slot
-- info: C_Container item info; quest: true when the game marks it as a quest item
-- otherChar: "Name-Surname" of the character of yours whose item it is, or nil: judged for that character
-- Returns label, reason, value, loading, unsure (unsure: no auction price known, so it is never sold by itself), and
-- { key, prof } when another character of yours can use it and you can't: mail it
---------------------------------------------------------------------------
-- Gear with versions, of which only one or two like this one are listed, for clearly more than its label would give:
-- Auction, to look at it there first (never sold or disenchanted on the price of the other versions)
local function CheckVersion(v, why, value, itemID, bound, link, vendor, de)
    if bound or not ns.AuctionPrice(itemID) then return v, why, value end
    local few, gone = DearLikes(v, itemID, bound, link, vendor, de)
    if few then
        local like = gone and "one like this was last seen from %s" or "few like this one listed, from %s"
        -- (its value: what is sure, not what the few ask for)
        return "A", ("Check its price at the auction house: " .. like .. ". A vendor pays %s."):format(
            Money(few.p), Money(vendor)), math.max(value or 0, ns.AuctionPrice(itemID))
    end
    return v, why .. VersionNote(itemID, link), value
end

-- nobody listed it at your scans: the vendor may pay far less than players do
local function Unsure(v, why, value, itemID, bound, bindType)
    if v == "S" and not bound and bindType ~= 1 and bindType ~= 4 and ns.HasPrices() and not ns.AuctionPrice(itemID) then
        return v, "No auction price known: check before selling, Sell all skips it. " .. why, value, nil, true
    end
    return v, why, value
end

-- the same for what isn't gear or a recipe: only green or better (a white one is a vendor's, as ever)
local function UnsureGreen(quality, v, why, value, itemID, bound, bindType)
    if quality < 2 then return v, why, value end
    return Unsure(v, why, value, itemID, bound, bindType)
end

local function MailTo(name, prof)
    for _, alt in ipairs(ctx.alts) do if alt.name == name then return { key = alt.key, prof = prof } end end
end

local function Evaluate(info, isQuest, startsQuest, otherChar)
    local itemID, link, count = info.itemID, info.hyperlink, info.stackCount or 1
    local name, _, quality, itemLevel, minLevel, _, _, _, equipLoc, _, sellPrice, classID, subclassID, bindType = GetInfo(link or itemID)
    if not name then return "K", "Loading item data...", 0, true end
    quality = quality or info.quality or 1
    local vendor = (info.hasNoValue and 0) or sellPrice or 0
    local bound = info.isBound and true or false

    -- startsQuest: the ID of the quest the item starts (the game tells it), or nil
    if startsQuest or isQuest or classID == 12 then
        local advice = ns.QuestAdvice and ns.QuestAdvice(itemID, startsQuest, name, otherChar)
        -- its quests are over, but someone pays for it: sell it rather than destroy it
        if advice and type(advice.reason) == "string" and advice.reason:find("^Can destroy") then
            local v, value, how = BestPrice(itemID, vendor, count, nil, bound)
            if not ns.HasPrices() and vendor > 0 then -- (no scan yet: a vendor pays all the same)
                v, value, how = "S", vendor * count, "Sells to a vendor for " .. Money(vendor * count) .. "."
            end
            if v ~= "K" and value >= AUCTION_MIN_GAIN then
                return "Q", advice.reason:gsub("^Can destroy", "Can sell", 1) .. " " .. how, value
            end
        end
        -- no quest known for it and players buy it, like a Darkmoon card (not WoW Forever's own items: their quests
        -- may not be in the data)
        if advice and not advice.reason and not otherChar and not startsQuest and not bound and #advice.rows == 0
            and not (advice.forever or advice.hidden) and ns.AuctionPrice(itemID) then
            local v, value, how = BestPrice(itemID, vendor, count, nil, bound)
            if v == "A" and value >= AUCTION_MIN_GAIN then
                return "Q", "Can sell, unless you collect it: no known quest asks for it. " .. how, value
            end
        end
        local why = advice and advice.reason
            or (startsQuest and "Starts a quest.")
            or "Quest item: RestedXP and your quests decide when it goes."
        return "Q", why, 0
    end
    -- a material a quest in your log asks for: kept, so Sell all leaves it alone
    if not otherChar and ns.QuestNeeded and ns.QuestNeeded(itemID, name) then
        return "K", "Keep: a quest in your log needs it.", 0
    end
    if KEEP_IDS[itemID] then return "K", type(KEEP_IDS[itemID]) == "string" and KEEP_IDS[itemID] or "Always kept.", 0 end
    for _, n in ipairs(KEEP_NAMES) do
        if name:find(n, 1, true) then return "K", "Always kept.", 0 end
    end

    -- what your spells use up, and the tools of your professions
    local reagent = REAGENT[itemID]
    if reagent and (reagent[ctx.class] or not ctx.class) then
        return "K", ctx.class and "Reagent for your class: kept." or "Reagent for spells: kept.", 0
    end
    if TOOLS[itemID] then
        local who, prof = ProfessionUser(TOOLS[itemID])
        if who == "you" then return "K", "Tool for your " .. prof .. ": kept.", 0 end
        -- (another character's bags: a tool one of yours uses stays there)
        if who and otherChar then return "K", ("Tool for %s's %s: kept."):format(who, prof), 0 end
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
        if classID == 4 and ns.IsCosmetic(itemID) then
            return "K", "Cosmetic: kept for looks.", 0
        end
        -- every class can use a fishing pole (only Fishing skill is needed)
        if classID == 2 and subclassID == 20 then
            return "K", "Fishing pole: kept.", 0
        end
        local slots = SLOTS[equipLoc]
        local allowed = (classID == 2 and WEAPON or ARMOR)[ctx.class]
        local usable = slots and allowed and allowed[subclassID]
        local later40
        -- mail and plate only from level 40; an off-hand weapon only for who fights with two
        local gate40 = classID == 4 and ctx.level and ctx.level < 40 and ((subclassID == 3 and (ctx.class == "HUNTER" or ctx.class == "SHAMAN"))
            or (subclassID == 4 and (ctx.class == "WARRIOR" or ctx.class == "PALADIN")))
        if usable and (gate40
            or (equipLoc == "INVTYPE_WEAPONOFFHAND" and ctx.level and not ctx.dual)) then
            later40 = gate40
            usable = nil
        end
        -- (another character whose level and gear aren't saved yet: don't guess what is an upgrade)
        if usable and not ctx.level then
            return "K", "Kept: log in once with " .. ctx.name .. ", its level and gear aren't saved yet.", 0
        end
        -- armor: not lighter than what you wear there (a plate wearer doesn't upgrade to cloth)
        local wornSub = classID == 4 and ctx.equippedSub and ctx.equippedSub[equipLoc]
        local lighter = classID == 4 and subclassID >= 1 and subclassID <= 4
            and wornSub and wornSub >= 1 and wornSub <= 4 and subclassID < wornSub
        local weaker -- of a higher item level, but what you wear is of a better quality
        if usable and not lighter then
            local worn = ctx.equipped[equipLoc] or 0
            -- an upgrade only if it's for your level: old gear (more than 10 levels below you) is judged by price
            local ml = minLevel or 0
            if (itemLevel or 0) > worn and ml <= ctx.level + 3 and ml >= ctx.level - 10 then
                -- (a character saved by an older version: only the item level is known)
                local mine = ctx.strength and ctx.strength[equipLoc]
                -- (heavier armor than you wear there protects more, whatever its quality: only the item level counts)
                local heavier = classID == 4 and subclassID <= 4 and wornSub and wornSub >= 1 and subclassID > wornSub
                if not mine or heavier or Strength(quality, itemLevel, classID) > mine then
                    return "K", ("Higher item level than what you wear (%d vs %d)."):format(itemLevel, worn), 0
                end
                weaker = true
            end
        end
        if quality >= 4 then return "K", "Epic: decide yourself.", 0 end
        local de = (quality == 2 or quality == 3) and DisenchantValue(quality, itemLevel, classID, itemID, equipLoc) or nil
        local v, value, why = BestPrice(itemID, vendor, count, de, bound, link)
        v, why, value = CheckVersion(v, why, value, itemID, bound, link, vendor, de)
        if not usable and slots and not TOOLS[itemID] then
            why = (later40 and "You can wear it from level 40. " or "You can't use it. ") .. why
        end
        if weaker then why = "Weaker than what you wear: the worn one is of a better quality. " .. why end
        if quality < 2 then return v, why, value end -- (white gear: a vendor's, as ever)
        return Unsure(v, why, value, itemID, bound, bindType)
    end

    -- Weapon stones and oils: kept for the classes that use them, while they are not too low
    local buff = WEAPON_BUFF[itemID]
    if buff then
        local low = not LAST_BUFF[itemID] and (minLevel or 0) > 0 and ctx.level and minLevel < ctx.level - 20
        if buff[ctx.class] and not low then
            return "K", "For your weapon: you can still use it.", 0
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return UnsureGreen(quality, v, (buff[ctx.class] and ("Too low for you (level %d). "):format(minLevel)
            or (buff == MANA_CLASSES and "An oil for spellcasters. " or "For melee weapons. ")) .. why, value, itemID, bound, bindType)
    end

    -- Consumables you use: potions, elixirs, flasks, scrolls, food, bandages.
    -- Anything else (crates, odd items) is judged by its auction price.
    if classID == 0 then
        -- item enhancements (armor kits, spikes, weapon chains) go by price
        if subclassID == 6 then
            local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
            return UnsureGreen(quality, v, "Item enhancement. " .. why, value, itemID, bound, bindType)
        end
        if EXPLOSIVE[itemID] and ctx.skills and ctx.skills["Engineering"] then
            return "K", "For your Engineering: kept.", 0
        end
        if USEFUL_CONSUMABLE[subclassID] then
            -- food and drink go out of date faster (better food every 10 levels); potions and the rest after 20
            local gap = subclassID == 5 and 10 or 20
            local good = STILL_GOOD[itemID] and STILL_GOOD[itemID][ctx.class]
                or (subclassID == 5 and (minLevel or 0) >= LAST_FOOD)
            if not good and (minLevel or 0) > 0 and ctx.level and minLevel < ctx.level - gap then
                -- too low to be useful to you: it goes, but to whoever pays more (auction house or vendor)
                local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
                return UnsureGreen(quality, v, ("Too low for you (level %d). "):format(minLevel) .. why, value, itemID, bound, bindType)
            end
            return "K", "Consumable you can still use.", 0
        end
        -- something to open (crates, pouches) stays, whatever the closed one sells for
        if info.hasLoot then return "K", "Open it first.", 0 end
        if bound or not ns.AuctionPrice(itemID) then
            -- nobody sells it at the auction house: vendor
            if ns.HasPrices() and vendor > 0 then
                return UnsureGreen(quality, "S", (bound and "Soulbound, it can't go on the auction house: vendor for "
                    or "Nobody sells it on the auction house: vendor for ") .. Money(vendor * count) .. ".", vendor * count,
                    itemID, bound, bindType)
            end
            if bound then return "K", "Soulbound: it can't go on the auction house.", 0 end
            return "K", "No auction price: kept.", 0
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return v, why, value
    end

    -- Trade goods
    -- (and other materials the game's recipes use)
    -- (reagents and misc items count only when a profession of yours uses them: else the rules below judge them)
    local uses = Uses(itemID)
    local who, prof, from
    if uses then who, prof, from = MaterialUser(uses) end
    if classID == 7 or who then
        if not uses then
            local profs = GOODS_PROFESSION[subclassID]
            if not profs and DYES[itemID] then profs = { "Tailoring", "Leatherworking" } end
            if profs then who, prof = ProfessionUser(profs) end
        end
        local later = from and who == "you" and from > (ctx.skills[prof] or 0) and (" (from skill %d)"):format(from) or ""
        if who == "you" then return "K", "Used by your " .. prof .. later .. ".", 0 end
        if who and bound then return "K", ("Used by %s's %s, but it's soulbound: it can't be mailed."):format(who, prof), 0 end
        if who then return "K", ("Used by %s's %s: mail it."):format(who, prof), 0, nil, nil, MailTo(who, prof) end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return UnsureGreen(quality, v, "No profession of yours uses it. " .. why, value, itemID, bound, bindType)
    end

    -- Recipes
    if classID == 9 then
        -- books (subclass 0): class books and grimoires (your demons' spells) are kept
        if subclassID == 0 then return "K", "Book or grimoire: kept.", 0 end
        local taught = ns.RECIPE_ITEM and ns.RECIPE_ITEM[itemID]
        local prof = taught and ns.PROF_NAME[tonumber(taught:match("^(%d+)"))] or RECIPE_PROFESSION[subclassID]
        if prof then
            local who = ProfessionUser({ prof })
            local known = who == "you" and not otherChar and KnowsRecipe(itemID) -- (the game tells only for you)
            if known then who = not bound and ProfessionUser({ prof }, true) or nil end
            -- the skill it needs, against the skill of who can learn it: too far off, it goes by its price
            local rank = taught and tonumber(taught:match(",(%d+)"))
            local skill
            if who == "you" then skill = ctx.skills[prof]
            elseif who then
                for _, alt in ipairs(ctx.alts) do if alt.name == who then skill = alt.profs[prof] end end
            end
            local need = rank and skill and rank > skill
                and (" (needs %d, %s %d)"):format(rank, who == "you" and "you have" or "has", skill) or ""
            -- too far for you, or for the first of your characters with it: maybe not for another one
            if who and rank and skill and rank > skill + REACH and not bound then
                for _, alt in ipairs(ctx.alts) do
                    local s = alt.profs[prof]
                    if s and rank <= s + REACH then
                        return "K", ("Recipe for %s's %s%s: mail it."):format(alt.name, prof,
                            rank > s and (" (needs %d, has %d)"):format(rank, s) or ""), 0, nil, nil, MailTo(alt.name, prof)
                    end
                end
            end
            -- (a soulbound one can't be sold or mailed: kept for when your skill gets there)
            if rank and skill and rank > skill + REACH and not bound then
                local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
                return Unsure(v, (who == "you" and "Recipe for your %s at %d (you have %d): far off. "
                    or ("Recipe for " .. who .. "'s %s at %d (has %d): far off. ")):format(prof, rank, skill) .. why,
                    value, itemID, bound, bindType)
            end
            if who == "you" then return "K", "Recipe for your " .. prof .. need .. ".", 0 end
            if who and bound then
                return "K", ("Recipe for %s's %s%s, but it's soulbound: it can't be mailed."):format(who, prof, need), 0
            end
            if who then return "K", ("Recipe for %s's %s%s: mail it."):format(who, prof, need), 0, nil, nil, MailTo(who, prof) end
            if known then
                local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
                return Unsure(v, "You already know it. " .. why, value, itemID, bound, bindType)
            end
        end
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return Unsure(v, "None of your characters can learn it. " .. why, value, itemID, bound, bindType)
    end

    -- Miscellaneous: pets and mounts are kept; the rest is judged by its price when it has one
    if classID == 15 then
        if subclassID == 2 then return "K", "A pet you can learn.", 0 end
        if subclassID == 5 then return "K", "A mount.", 0 end
        if ns.AuctionPrice(itemID) and not info.isBound then
            local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
            return v, why, value
        end
        -- soulbound junk with no use and a vendor price (a Gold Nugget): vendor
        local Spell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
        if info.isBound and subclassID == 0 and vendor > 0 and not info.hasLoot and Spell and not Spell(itemID) then
            return "S", "Soulbound, and it has no use: vendor for " .. Money(vendor * count) .. ".", vendor * count
        end
        if info.isBound then return "K", "Soulbound: it can't go on the auction house.", 0 end
        return "K", "No auction price: kept.", 0
    end

    -- Spell reagents of other classes (a Light Feather in a hunter's bags): by price
    if reagent then
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return UnsureGreen(quality, v, "A reagent for other classes. " .. why, value, itemID, bound, bindType)
    end

    -- Ammo and quivers: by price when your class doesn't shoot
    if (classID == 6 or classID == 11) and ctx.class and not AMMO_CLASSES[ctx.class] then
        local v, value, why = BestPrice(itemID, vendor, count, nil, bound)
        return UnsureGreen(quality, v, "Your class doesn't use it. " .. why, value, itemID, bound, bindType)
    end

    -- Bags, ammo, reagents, keys: keep
    return "K", "Kept by default.", 0
end

function ns.Evaluate(info, isQuest, startsQuest, otherChar)
    if not otherChar then return Evaluate(info, isQuest, startsQuest) end
    local v, why, value, loading, unsure = As(otherChar, Evaluate, info, isQuest, startsQuest, otherChar)
    return v, About(why, OtherContext(otherChar).name), value, loading, unsure
end

---------------------------------------------------------------------------
-- Quest items: which quest each one is for, and whether you still need it.
-- The game tells the quest an item starts and the quests in your log. Which quests an item is for comes
-- from Data_Quests.lua, bundled with Bags QoL (classic quests; WoW Forever's own new quests are known only
-- from your log, and are remembered once seen there).
---------------------------------------------------------------------------
do
    local FOREVER_ITEM = 200000 -- items from this ID on are WoW Forever's own: their quests may not be in the data

    -- one quest's facts: { level, raceMask, classMask, nextInChain, exclusiveGroup, flags, zone }, or nil
    local facts = {}
    local function Facts(qid)
        local f = facts[qid]
        if f == nil then
            local raw = ns.QUESTS and ns.QUESTS[qid]
            f = false
            if raw then
                f = { 0, 0, 0, 0, 0, 0, 0 }
                local k = 1
                for v in (tostring(raw) .. ","):gmatch("([^,]*),") do
                    f[k] = tonumber(v) or 0
                    k = k + 1
                end
            end
            facts[qid] = f
        end
        return f or nil
    end

    -- exclusive group -> its quests (built once, the first time one is needed)
    local groups
    local function Group(g)
        if not groups then
            groups = {}
            for qid in pairs(ns.QUESTS or {}) do
                local f = Facts(qid)
                if f and f[5] > 0 then
                    groups[f[5]] = groups[f[5]] or {}
                    table.insert(groups[f[5]], qid)
                end
            end
        end
        return groups[g] or {}
    end

    -- quests seen in your log asking for an item the data doesn't link to it (WoW Forever's own quests)
    local function Learned(itemID)
        local l = BagsQoLDB and BagsQoLDB.questLearn and BagsQoLDB.questLearn[itemID]
        return type(l) == "string" and l or nil
    end
    local function Learn(itemID, qid)
        if not (itemID and qid) then return end
        local l = Learned(itemID)
        if l and (" " .. l .. " "):find(" " .. qid .. " ", 1, true) then return end
        BagsQoLDB = BagsQoLDB or {}
        BagsQoLDB.questLearn = BagsQoLDB.questLearn or {}
        BagsQoLDB.questLearn[itemID] = l and (l .. " " .. qid) or tostring(qid)
    end

    -- the item's quests: { { questID, "Starts", "For" or "Then" }, ... }, and whether the bundled data knows it
    -- ("Then": a later quest of the chain of one it is for, that may need it again: a disguise, a key)
    local function ItemQuests(itemID)
        local out, seen = {}, {}
        local raw = ns.ITEM_QUESTS and ns.ITEM_QUESTS[itemID]
        if raw then
            for q, k in raw:gmatch("(%d+) (%a)") do
                q = tonumber(q)
                if not seen[q] then
                    seen[q] = true
                    out[#out + 1] = { q, k == "S" and "Starts" or k == "L" and "Then" or "For" }
                end
            end
        end
        local known = #out > 0
        for q in (Learned(itemID) or ""):gmatch("%d+") do
            q = tonumber(q)
            if not seen[q] then
                seen[q] = true
                out[#out + 1] = { q, "For" }
            end
        end
        return out, known
    end

    -- is bit n (1 = first) set in a mask?
    local function HasBit(mask, n)
        return math.floor(mask / 2 ^ (n - 1)) % 2 == 1
    end
    local FACTION_RACES = { Alliance = 1 + 4 + 8 + 64, Horde = 2 + 16 + 32 + 128 } -- (the masks of classic's races)

    -- may your race take it? false and why: "faction" (the other faction's) or "other races only"
    local function RaceAllowed(races)
        local own = FACTION_RACES[UnitFactionGroup("player") or ""]
        if own and races % 256 > 0 then
            local mine = false
            for b = 1, 8 do
                if HasBit(races, b) and HasBit(own, b) then mine = true end
            end
            if not mine then return false, "faction" end
        end
        local _, _, race = UnitRace("player")
        if not race or race > 8 then return true end -- (a race classic didn't have: don't guess)
        if HasBit(races, race) then return true end
        return false, "other races only"
    end

    local CLASS_NAME = {}
    local function ClassName(id)
        if CLASS_NAME[id] == nil then
            local info = C_CreatureInfo and C_CreatureInfo.GetClassInfo and C_CreatureInfo.GetClassInfo(id)
            CLASS_NAME[id] = info and info.className or false
        end
        return CLASS_NAME[id] or nil
    end

    local function Done(qid)
        return C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(qid) or false
    end
    local function InLog(qid)
        if C_QuestLog and C_QuestLog.IsOnQuest then return C_QuestLog.IsOnQuest(qid) end
        return C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(qid) ~= nil
    end

    -- the game's own title (in your language) when it has it, else the bundled English one
    local function Title(qid)
        local t = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid)
        if not t and C_QuestLog and C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(qid) end
        return t or (ns.QUEST_TITLE and ns.QUEST_TITLE[qid]) or ("quest " .. qid)
    end

    -- your progress on the item objective of a quest in your log ("1/5"), from the game
    local function Progress(qid, itemName)
        if not (itemName and C_QuestLog and C_QuestLog.GetQuestObjectives) then return nil end
        local objs = C_QuestLog.GetQuestObjectives(qid)
        for _, o in ipairs(objs or {}) do
            if o.type == "item" and o.text and o.text:find(itemName, 1, true) then
                return ("%d/%d"):format(o.numFulfilled or 0, o.numRequired or 0)
            end
        end
    end

    -- the item's name in an objective's text: "Name: 1/5" or "1/5 Name"
    local function Bare(text)
        return (text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("%s*:%s*%d+%s*/%s*%d+%s*$", "")
            :gsub("%s*\239\188\154%s*%d+%s*/%s*%d+%s*$", "")) -- (Chinese clients' full-width colon)
    end

    -- the quest in your log that asks for an item by this name, if any (the game's own objectives: a
    -- check that needs no data, done before anything is called safe to destroy), and whether the objective
    -- names exactly this item ("Name: 1/5"), not just something with its name in it
    local function LogAsksFor(itemName)
        if not (itemName and C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return nil end
        local first -- (the first quest with the name in an objective; one naming exactly this item wins)
        for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
            local q = C_QuestLog.GetInfo(i)
            if q and not q.isHeader and q.questID and C_QuestLog.GetQuestObjectives then
                for _, o in ipairs(C_QuestLog.GetQuestObjectives(q.questID) or {}) do
                    if o.type == "item" and o.text and o.text:find(itemName, 1, true) then
                        if Bare(o.text) == itemName then return q.questID, true end
                        first = first or q.questID
                    end
                end
            end
        end
        return first, false
    end

    -- every item the quests in your log name exactly: name -> quest. Read once per frame, not for every bag slot.
    local logNames, logAt
    local function LogNames()
        local now = GetTime()
        if logNames and logAt == now then return logNames end
        logNames, logAt = {}, now
        if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo and C_QuestLog.GetQuestObjectives) then return logNames end
        for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
            local q = C_QuestLog.GetInfo(i)
            if q and not q.isHeader and q.questID then
                for _, o in ipairs(C_QuestLog.GetQuestObjectives(q.questID) or {}) do
                    local bare = o.type == "item" and o.text and Bare(o.text)
                    if bare and bare ~= "" and not logNames[bare] then logNames[bare] = q.questID end
                end
            end
        end
        return logNames
    end

    -- one quest, for you: state = "log", "done", "closed", "other", "faction", "repeat" or "open"
    local function QuestState(qid)
        if InLog(qid) then return "log" end
        local f = Facts(qid)
        local repeatable = f and f[6] % 2 == 1
        if Done(qid) and not repeatable then return "done" end
        if f then
            if f[2] > 0 then
                local ok, why = RaceAllowed(f[2])
                if why == "faction" then return "faction" end
                if not ok then return "other", why end
            end
            local _, _, class = UnitClass("player")
            if f[3] > 0 and class and not HasBit(f[3], class) then
                local only
                for c = 1, 12 do
                    if HasBit(f[3], c) then
                        only = only and "other classes only" or ((ClassName(c) or "another class") .. " only")
                    end
                end
                return "other", only or "not your class"
            end
            -- gone for good: the quest after it, or another of its exclusive group, is done or under way
            if f[4] > 0 and (Done(f[4]) or InLog(f[4])) then return "closed" end
            if f[5] > 0 then
                for _, q in ipairs(Group(f[5])) do
                    if q ~= qid and (Done(q) or InLog(q)) then return "closed" end
                end
            end
        end
        if repeatable then return "repeat" end
        return "open"
    end

    local STATE_TEXT = { log = "in your log", done = "done", closed = "no longer available", ["repeat"] = "repeatable" }

    -- where a quest is (a zone, or a kind of quest like "Reputation"), from the bundled data
    local function Zone(qid)
        local f = Facts(qid)
        return f and f[7] ~= 0 and ns.QUEST_ZONE and ns.QUEST_ZONE[f[7]] or nil
    end
    -- a quest too low to give you much (grey in your quest log)
    local function Grey(level)
        if not level or level <= 0 then return false end
        -- (WoW Forever has C_QuestLog.GetTrivialRange; older clients GetQuestGreenRange)
        local ok, range = pcall((C_QuestLog and C_QuestLog.GetTrivialRange) or GetQuestGreenRange or function() end)
        range = ok and tonumber(range) or 8
        return (UnitLevel("player") or 0) - level > range
    end

    -- is it an item one of the quests in your log needs? (by the bundled data, or by the log itself: WoW Forever's
    -- own quests ask for cloth, hides and other materials too. Remembered, so the tooltip names the quest)
    function ns.QuestNeeded(itemID, itemName)
        if (ns.ITEM_QUESTS and ns.ITEM_QUESTS[itemID]) or Learned(itemID) then
            for _, q in ipairs((ItemQuests(itemID))) do
                if (q[2] == "For" or q[2] == "Then") and InLog(q[1]) then return true end
            end
        end
        local qid = itemName and LogNames()[itemName]
        if not qid then return false end
        Learn(itemID, qid)
        return true
    end

    -- for items that aren't quest items: the quests that still ask for it (in your log, not taken, repeatable)
    function ns.QuestUses(itemID, itemName)
        if not (ns.ITEM_QUESTS and ns.ITEM_QUESTS[itemID]) and not Learned(itemID) then return nil end
        local out = {}
        for _, r in ipairs(ns.QuestAdvice(itemID, nil, itemName).rows) do
            if r.state == "log" or r.state == "open" or r.state == "repeat" then out[#out + 1] = r end
        end
        -- yours first
        table.sort(out, function(a, b) return (a.state == "log") and b.state ~= "log" end)
        return out
    end

    -- What Bags QoL knows about a quest item: rows for the tooltip, and the reason shown under the label.
    -- startQuest: the quest the item starts, as the game tells it (or nil).
    -- otherChar: the item is another character's (their quests aren't known here): quests listed, no states
    -- Returns { rows, reason, hidden (some quests were the other faction's), unknown (its quests may be
    -- missing: WoW Forever's own item, or nothing in the data), forever (WoW Forever's own item) }
    function ns.QuestAdvice(itemID, startQuest, itemName, otherChar)
        local rows, seen = {}, {}
        local log, finished, other, open, faction = 0, 0, 0, 0, 0
        local thenLog, thenOpen = 0, 0 -- of those, later quests of its chain
        local function Row(qid, kind)
            if seen[qid] then return end
            seen[qid] = true
            if otherChar then
                rows[#rows + 1] = { kind = kind, title = Title(qid), text = "", state = "open" }
                return
            end
            local state, why = QuestState(qid)
            if state == "faction" then faction = faction + 1 return end -- the other faction's: not shown
            local text = STATE_TEXT[state] or why
            if state == "log" then
                local p = Progress(qid, itemName)
                if p then text = text .. " (" .. p .. ")" end
                log = log + 1
                if kind == "Then" then thenLog = thenLog + 1 end
            elseif state == "done" or state == "closed" then
                finished = finished + 1
            elseif state == "other" then
                other = other + 1
            else
                open = open + 1
                if kind == "Then" then thenOpen = thenOpen + 1 end
                if state == "open" then
                    local f = Facts(qid)
                    text = (f and f[1] > 0) and ("not taken (level %d%s)"):format(f[1], Grey(f[1]) and ", grey for you" or "")
                        or "not taken"
                end
            end
            rows[#rows + 1] = { kind = kind, title = Title(qid), text = text, state = state, zone = Zone(qid) }
        end
        if startQuest then Row(startQuest, "Starts") end
        local list, known = ItemQuests(itemID)
        for _, q in ipairs(list) do Row(q[1], q[2]) end
        -- an item no quest asks for that a quest gave you (a key, a tool): which one (only told, it changes no advice)
        local rewards
        if not known and not otherChar then
            for q in ((ns.ITEM_REWARD and ns.ITEM_REWARD[itemID]) or ""):gmatch("%d+") do
                q = tonumber(q)
                local state = QuestState(q)
                if state ~= "faction" then
                    local f = Facts(q)
                    rewards = rewards or {}
                    rewards[#rewards + 1] = { title = Title(q), state = state, zone = Zone(q), level = f and f[1] or 0 }
                end
            end
        end
        -- its quests may be missing from the data: never called safe to destroy, or free of quests
        local forever = itemID >= FOREVER_ITEM or nil
        local unknown = (not known or forever) or nil
        local reason
        if otherChar then
            reason = nil
        elseif log > 0 then
            reason = log == thenLog and "Keep: the next quest of its chain is in your log, it may need it again."
                or "Keep: quest in your log."
        else
            local asks, exact = LogAsksFor(itemName)
            if asks then
                -- remembered only for an item the data doesn't know, named exactly (WoW Forever's own quests)
                if exact and unknown and asks ~= startQuest then Learn(itemID, asks) end
                reason = "Keep: quest in your log."
            elseif unknown then
                reason = startQuest and "Starts a quest." or nil
            elseif thenOpen > 0 and open == thenOpen and finished > 0 then
                reason = "Its chain of quests isn't over: keep it, the next ones may need it again."
            elseif (#rows == 0 and faction > 0) or (#rows > 0 and open == 0 and finished > 0) then
                reason = #rows == 0 and "Can destroy: no quest for your faction uses it." or "Can destroy: its quests are done."
            elseif #rows > 0 and open == 0 and finished == 0 and other > 0 then
                reason = "Not for you."
            elseif startQuest then
                reason = "Starts a quest."
            end
        end
        return { rows = rows, reason = reason, hidden = faction > 0 or nil, unknown = unknown, forever = forever,
            rewards = rewards }
    end
end
