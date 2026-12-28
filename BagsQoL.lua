-- Bags QoL: one bag window and one bank window, items in sections (Keep, Quest, Auction, Disenchant, Sell).
local ADDON, ns = ...

local C = C_Container
-- Backpack (0) plus every equipped bag. This client has a fifth bag slot (your Soul Pouch is there).
local NUM_BAGS = NUM_TOTAL_EQUIPPED_BAG_SLOTS or ((NUM_BAG_SLOTS or 4) + (NUM_REAGENTBAG_SLOTS or 0))
local SIZE = 37
local GAP = 4
local PAD = 12
local HEADER = 64
local FOOTER = 34
local SECTION = 22
local SELL_BATCH = 12 -- a merchant can buy back only the last 12

local db -- BagsQoLCharDB
local atBank = false -- talking to a banker: the bank can be read and changed

---------------------------------------------------------------------------
-- Game API wrappers (C_Container on new clients, old globals otherwise)
---------------------------------------------------------------------------
local function NumSlots(bag)
    return (C and C.GetContainerNumSlots or GetContainerNumSlots)(bag) or 0
end

local function BagFamily(bag)
    local _, family = (C and C.GetContainerNumFreeSlots or GetContainerNumFreeSlots)(bag)
    return family or 0
end

local function BagName(bag)
    local fn = (C and C.GetBagName) or GetBagName
    local name = fn and fn(bag)
    return (name and name ~= "") and name or "Special bag"
end

local function SlotInfo(bag, slot)
    if C and C.GetContainerItemInfo then return C.GetContainerItemInfo(bag, slot) end
    local tex, count, locked, quality, readable, lootable, link, _, noValue, id = GetContainerItemInfo(bag, slot)
    if not tex then return nil end
    return { iconFileID = tex, stackCount = count, isLocked = locked, quality = quality, isReadable = readable,
        hasLoot = lootable, hyperlink = link, hasNoValue = noValue, itemID = id }
end

local function QuestInfo(bag, slot)
    local fn = (C and C.GetContainerItemQuestInfo) or GetContainerItemQuestInfo
    if not fn then return false end
    local a, b, c = fn(bag, slot)
    if type(a) == "table" then return a.isQuestItem, a.questID, a.isActive end
    return a, b, c
end

local function SlotCooldown(bag, slot)
    return (C and C.GetContainerItemCooldown or GetContainerItemCooldown)(bag, slot)
end

local function UseSlot(bag, slot)
    (C and C.UseContainerItem or UseContainerItem)(bag, slot)
end

local SortBagsFn = (C and C.SortBags) or _G.SortBags

-- The bank's containers. This client uses bank tabs (containers 6-11); older ones use the bank (-1)
-- plus bank bags (and a reagent bank). Their numbers are read from the game.
local BI = (Enum and Enum.BagIndex) or {}
local BANK_ID = BI.Bank or BANK_CONTAINER or -1
local BANK_TYPE = Enum and Enum.BankType and Enum.BankType.Character
local USES_TABS = BI.CharacterBankTab_1 ~= nil

local function BankBags()
    local list = {}
    if USES_TABS then
        for i = 1, 6 do
            local id = BI["CharacterBankTab_" .. i]
            if id then list[#list + 1] = id end
        end
        return list
    end
    list[1] = BANK_ID
    for i = 1, (NUM_BANKBAGSLOTS or 7) do
        list[#list + 1] = BI["BankBag_" .. i] or (NUM_BAGS + i)
    end
    local reagent = BI.Reagentbank or REAGENTBANK_CONTAINER
    if reagent and (not IsReagentBankUnlocked or IsReagentBankUnlocked()) then
        list[#list + 1] = reagent
    end
    return list
end
ns.BankBags = BankBags

local isBankBag = {}
for _, bag in ipairs(BankBags()) do isBankBag[bag] = true end
if BI.Reagentbank then isBankBag[BI.Reagentbank] = true end

-- the keyring's container, nil where the game has none (its number is read from the game: it was
-- the bank's on older clients)
if C_ActionBar and C_ActionBar.ShouldShowKeyring and C_ActionBar.ShouldShowKeyring() then
    local id = BI.Keyring or KEYRING_CONTAINER
    if id and not isBankBag[id] then ns.KEYRING = id end
end

-- the equipment slot that holds the bag of a bank container (nil for the bank itself)
local ToInv = (C and C.ContainerIDToInventoryID) or _G.ContainerIDToInventoryID
local function BagInvSlot(bag)
    if not ToInv or bag == BANK_ID or bag == BankBags()[1] then return nil end
    local ok, inv = pcall(ToInv, bag)
    if ok and type(inv) == "number" and inv > 0 then return inv end
    return nil
end

local CloseBank = (C_Bank and C_Bank.CloseBankFrame) or _G.CloseBankFrame

local function SortBank()
    if C and C.SortBank and BANK_TYPE then
        C.SortBank(BANK_TYPE)
    else
        local fn = (C and C.SortBankBags) or _G.SortBankBags
        if fn then fn() end
    end
end

---------------------------------------------------------------------------
-- The look: themes, your own colours, how see-through the background is. One for all your characters:
-- BagsQoLDB.look = { theme = key, bg = { r, g, b }, ac = { r, g, b } (your own colours, if any), op = opacity }.
-- Everything that has a theme colour registers a function with ns.OnLook(fn): it runs now and at every change.
---------------------------------------------------------------------------
do
    -- bg: background, hd: header and buttons, ac: borders and titles
    ns.THEMES = {
        { key = "gold", name = "Classic gold", bg = { 0.05, 0.05, 0.07 }, hd = { 0.12, 0.10, 0.08 }, ac = { 0.83, 0.66, 0.34 }, title = { 1, 0.82, 0 } },
        { key = "shadow", name = "Shadow (purple)", bg = { 0.07, 0.04, 0.10 }, hd = { 0.13, 0.08, 0.18 }, ac = { 0.65, 0.47, 0.91 } },
        { key = "horde", name = "Horde red", bg = { 0.09, 0.04, 0.04 }, hd = { 0.17, 0.07, 0.06 }, ac = { 0.82, 0.29, 0.24 } },
        { key = "alliance", name = "Alliance blue", bg = { 0.04, 0.06, 0.13 }, hd = { 0.07, 0.13, 0.24 }, ac = { 0.36, 0.61, 0.90 } },
        { key = "forest", name = "Forest green", bg = { 0.04, 0.08, 0.05 }, hd = { 0.08, 0.15, 0.10 }, ac = { 0.44, 0.72, 0.42 } },
        { key = "minimal", name = "Minimal dark", bg = { 0.06, 0.06, 0.06 }, hd = { 0.10, 0.10, 0.10 }, ac = { 0.45, 0.45, 0.45 } },
    }
    ns.look = {}

    -- Thin lines are one real pixel of this screen, whatever the UI scale: a line one unit thick can be less than
    -- a pixel, and then it's missing on some sides. ns.Edge gives a frame its background and border, ns.Rule makes
    -- a texture one pixel thick; both are done again when the scale changes.
    local WHITE = "Interface\\Buttons\\WHITE8X8"
    local thin = {} -- { frame = , px = , fit = function(px) }
    local function Pixel(region)
        if PixelUtil and PixelUtil.GetNearestPixelSize then
            local ok, px = pcall(PixelUtil.GetNearestPixelSize, 1, region:GetEffectiveScale(), 1)
            if ok and type(px) == "number" and px > 0 then return px end
        end
        return 1
    end
    local function Fit(o)
        local px = Pixel(o.frame)
        if o.px == px then return end
        o.px = px
        o.fit(px)
    end
    -- paint: gives the frame its colours again (a new border comes without them)
    function ns.Edge(frame, paint)
        local o = { frame = frame }
        function o.fit(px)
            frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = px })
            if o.ready then paint() end
        end
        thin[#thin + 1] = o
        Fit(o)
        o.ready = true
    end
    function ns.Rule(tex, vertical)
        local o = { frame = tex:GetParent() }
        function o.fit(px) if vertical then tex:SetWidth(px) else tex:SetHeight(px) end end
        thin[#thin + 1] = o
        Fit(o)
    end
    local watch = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do watch:RegisterEvent(e) end
    watch:SetScript("OnEvent", function(self, event)
        -- (some buttons are the game's secure ones: not during a fight)
        if InCombatLockdown() then self:RegisterEvent("PLAYER_REGEN_ENABLED") return end
        if event == "PLAYER_REGEN_ENABLED" then self:UnregisterEvent(event) end
        for _, o in ipairs(thin) do Fit(o) end
    end)

    local painters = {}
    function ns.OnLook(fn)
        painters[#painters + 1] = fn
        fn(ns.look)
    end

    local function Times(c, k)
        return { math.min(0.65, c[1] * k), math.min(0.65, c[2] * k), math.min(0.65, c[3] * k) }
    end
    -- text must stay readable: the background is kept dark, the titles bright
    local function Dark(c)
        local top = math.max(c[1], c[2], c[3])
        local light = 0.21 * c[1] + 0.72 * c[2] + 0.07 * c[3] -- (how bright it looks: green much more than blue)
        local k = math.min(1, top > 0 and 0.35 / top or 1, light > 0 and 0.15 / light or 1)
        return { c[1] * k, c[2] * k, c[3] * k }
    end
    local function Bright(c, least)
        local top = math.max(c[1], c[2], c[3])
        if top >= least then return c end
        local k = (least - top) / (1 - top)
        return { c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k, c[3] + (1 - c[3]) * k }
    end
    -- how light a colour is for the eye (0 black, 1 white), and a colour made lighter until text in it reads well on
    -- the header (7 to 1, what is asked of small text)
    local function Light(c)
        local l = 0
        for i, k in ipairs({ 0.2126, 0.7152, 0.0722 }) do
            local v = c[i]
            l = l + k * (v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
        end
        return l
    end
    local function Readable(c, back)
        local least = 7 * (Light(back) + 0.05) - 0.05
        for i = 0, 100 do
            local k = i / 100
            local m = { c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k, c[3] + (1 - c[3]) * k }
            if Light(m) >= least then return m end
        end
        return { 1, 1, 1 }
    end
    local function Plus(c, n) return { c[1] + n, c[2] + n, c[3] + n } end
    local function Color(c) -- a saved colour, if it's a good one
        if type(c) ~= "table" then return nil end
        for i = 1, 3 do if type(c[i]) ~= "number" then return nil end end
        return c
    end

    function ns.ApplyLook()
        local saved = BagsQoLDB and type(BagsQoLDB.look) == "table" and BagsQoLDB.look or {}
        local t = ns.THEMES[1]
        for _, theme in ipairs(ns.THEMES) do if theme.key == saved.theme then t = theme end end
        local L, bg, ac = ns.look, Color(saved.bg), Color(saved.ac)
        L.theme, L.ownBg, L.ownAc = t.key, bg and true or false, ac and true or false
        L.bg = bg and Dark(bg) or t.bg
        L.hd = bg and Plus(L.bg, 0.04) or t.hd
        L.ac = ac or t.ac
        L.title = (not ac and t.title) or Readable(L.ac, L.hd)
        L.border = Times(L.ac, 0.73)
        -- what must be seen also with black borders: check marks, the opacity slider, the scroll bar
        L.mark = Bright(L.ac, 0.45)
        L.scroll = ac and L.mark or L.border
        if bg then
            L.btn, L.hover, L.active = Plus(L.bg, 0.07), Plus(L.bg, 0.12), Plus(L.bg, 0.17)
        else
            L.btn, L.hover, L.active = Times(L.hd, 1.25), Times(L.hd, 2.05), Times(L.hd, 2.65)
        end
        L.op = math.max(0.2, math.min(1, type(saved.op) == "number" and saved.op or 0.95))
        for _, fn in ipairs(painters) do fn(L) end
    end

    -- changes some of it: ns.SetLook({ theme = "horde" }); a theme puts your own colours away
    function ns.SetLook(change)
        BagsQoLDB = BagsQoLDB or {}
        if type(BagsQoLDB.look) ~= "table" then BagsQoLDB.look = {} end
        local saved = BagsQoLDB.look
        if change.theme then saved.bg, saved.ac = nil, nil end
        for k, v in pairs(change) do saved[k] = v end
        ns.ApplyLook()
    end

    -- a window's background and border; menus lie over other things, so they never get very see-through
    function ns.PaintPanel(frame, menu)
        local function Paint()
            local L = ns.look
            local lift = menu and 0.02 or 0
            frame:SetBackdropColor(L.bg[1] + lift, L.bg[2] + lift, L.bg[3] + lift, menu and math.min(1, math.max(0.9, L.op) + 0.03) or L.op)
            frame:SetBackdropBorderColor(L.border[1], L.border[2], L.border[3], 0.9)
        end
        ns.Edge(frame, Paint)
        ns.OnLook(Paint)
    end
    -- a texture or a text in one of the look's colours
    function ns.PaintTexture(tex, which, alpha)
        ns.OnLook(function(L) tex:SetVertexColor(L[which][1], L[which][2], L[which][3], alpha or 1) end)
    end
    function ns.PaintText(text, which)
        ns.OnLook(function(L) text:SetTextColor(L[which][1], L[which][2], L[which][3]) end)
    end
    ns.ApplyLook()
end

---------------------------------------------------------------------------
-- Small flat buttons
---------------------------------------------------------------------------
-- a flat button's colours: lit while what it opens is shown, none for menu rows, brighter under the mouse
function ns.PaintButton(b, hover)
    local L = ns.look
    -- a header icon: quiet, in one tint; its own colours under the mouse and while what it opens is shown
    local lit = (hover or b.active) and true or false
    if b.icon then
        b.icon:SetDesaturated(not lit)
        b.icon:SetVertexColor(lit and 1 or 0.85, lit and 1 or 0.80, lit and 1 or 0.70)
    end
    for _, t in ipairs(b.glyph or {}) do t:SetVertexColor(lit and 1 or 0.72, lit and 1 or 0.68, lit and 1 or 0.60) end
    if not b.plain then b:SetBackdropBorderColor(L.border[1], L.border[2], L.border[3], 0.7) end
    if not hover and b.plain and not b.active then b:SetBackdropColor(0, 0, 0, 0) return end
    local c = hover and L.hover or b.active and L.active or L.btn
    b:SetBackdropColor(c[1], c[2], c[3], 0.95)
end

local function FlatButton(parent, text, width, template)
    local tmpl = BackdropTemplateMixin and "BackdropTemplate"
    if template then tmpl = tmpl and (template .. ", " .. tmpl) or template end
    local b = CreateFrame("Button", nil, parent, tmpl)
    b:SetSize(width, 20)
    ns.Edge(b, function()
        if b.plain then b:SetBackdropBorderColor(0, 0, 0, 0) end
        ns.PaintButton(b)
    end)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    ns.OnLook(function(L)
        ns.PaintButton(b)
        if b.active and not b.plain then b.text:SetTextColor(L.title[1], L.title[2], L.title[3]) end
    end)
    b:SetScript("OnEnter", function(self)
        ns.PaintButton(self, true)
        if self.tipTitle then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.tipTitle, 1, 1, 1)
            if self.tip then GameTooltip:AddLine(self.tip, 0.8, 0.8, 0.8, true) end
            GameTooltip:Show()
        elseif self.tip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        ns.PaintButton(self)
        GameTooltip:Hide()
    end)
    return b
end

-- a toggle button: brighter, with the title's colour, while what it opens is shown
local function SetActive(b, on)
    b.active = on
    ns.PaintButton(b)
    if on then
        local c = ns.look.title
        b.text:SetTextColor(c[1], c[2], c[3])
    else
        b.text:SetTextColor(0.85, 0.85, 0.85)
    end
end

-- Header buttons are small squares with an icon (the name shows on hover).
-- tex: a texture path, or { atlas = "name", size = its size (none: it fills the button), fallback = "path" }
local ICON = 22
local function SetIcon(b, tex)
    if type(tex) == "table" then
        if tex.atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(tex.atlas) then
            b.icon:SetTexCoord(0, 1, 0, 1)
            b.icon:SetAtlas(tex.atlas)
            if tex.size then
                b.icon:ClearAllPoints()
                b.icon:SetPoint("CENTER")
                b.icon:SetSize(tex.size, tex.size)
            end
            return
        end
        tex = tex.fallback
    end
    b.icon:SetTexture(tex)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
end

local function MakeIconButton(b, title, tex)
    b:SetSize(ICON, ICON)
    b.text:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2)
    b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    SetIcon(b, tex)
    b.tipTitle = title
    ns.PaintButton(b)
    return b
end

-- The top of the panels beside the bags: a band with the title, and the X (none without onClose).
-- x: where the title starts. It takes the first 34 units of the panel.
function ns.PanelHeader(p, text, onClose, x)
    local band = p:CreateTexture(nil, "BACKGROUND", nil, 1)
    band:SetPoint("TOPLEFT", 1, -1)
    band:SetPoint("TOPRIGHT", -1, -1)
    band:SetHeight(32)
    band:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.OnLook(function(L) band:SetVertexColor(L.hd[1], L.hd[2], L.hd[3], L.op * 0.95) end)
    local line = p:CreateTexture(nil, "BORDER")
    line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
    line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
    line:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.Rule(line)
    ns.PaintTexture(line, "border", 0.6)
    local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", x or 12, -8)
    title:SetText(text)
    ns.PaintText(title, "title")
    if onClose then
        local close = CreateFrame("Button", nil, p, "UIPanelCloseButton")
        close:SetSize(24, 24)
        close:SetPoint("TOPRIGHT", -4, -4)
        close:SetScript("OnClick", onClose)
    end
    return title
end

local function CursorUI()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    return x / s, y / s
end

---------------------------------------------------------------------------
-- A window: the bags one and the bank one are built the same way.
-- Each remembers its own place (db.pos / db.bankPos) and size (db.width... / db.bankWidth...).
---------------------------------------------------------------------------
local MIN_W, MIN_H = 400, 220
local SCROLLBAR = 8 -- room on the right for the scroll bar

local function NewWindow(kind)
    local w = { kind = kind, isBank = kind == "bank", headers = {}, ghosts = {} }
    w.posKey = w.isBank and "bankPos" or "pos"
    w.wKey = w.isBank and "bankWidth" or "width"
    w.hKey = w.isBank and "bankHeight" or "height"
    local name = w.isBank and "BagsQoLBankFrame" or "BagsQoLFrame"

    local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate")
    w.f = f
    f.w = w
    f:Hide()
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    ns.PaintPanel(f)
    tinsert(UISpecialFrames, name)

    -- header band
    local band = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    band:SetPoint("TOPLEFT", 1, -1)
    band:SetPoint("TOPRIGHT", -1, -1)
    band:SetHeight(HEADER - 8)
    band:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.OnLook(function(L) band:SetVertexColor(L.hd[1], L.hd[2], L.hd[3], L.op * 0.95) end)
    local line = f:CreateTexture(nil, "BORDER")
    line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
    line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
    line:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.Rule(line)
    ns.PaintTexture(line, "border", 0.6)

    -- under the band, a thin bar: how full the bags are
    local barBack = f:CreateTexture(nil, "BORDER")
    barBack:SetPoint("TOPLEFT", line, "BOTTOMLEFT")
    barBack:SetPoint("TOPRIGHT", line, "BOTTOMRIGHT")
    barBack:SetHeight(2)
    barBack:SetTexture("Interface\\Buttons\\WHITE8X8")
    barBack:SetVertexColor(1, 1, 1, 0.08)
    local bar = f:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT", barBack)
    bar:SetHeight(2)
    bar:SetTexture("Interface\\Buttons\\WHITE8X8")
    bar:Hide()
    local barPart, barState -- how much of it is full (nil: not known), "low" or "full" when room is running out
    local function PaintBar(L)
        if barState == "full" then bar:SetVertexColor(1, 0.25, 0.25)
        elseif barState == "low" then bar:SetVertexColor(1, 0.6, 0.2)
        else bar:SetVertexColor(L.scroll[1], L.scroll[2], L.scroll[3]) end
    end
    ns.OnLook(PaintBar)

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(34, 34)
    icon:SetPoint("TOPLEFT", 10, -10)
    icon:SetTexture(w.isBank and "Interface\\Icons\\INV_Box_02" or "Interface\\Icons\\INV_Misc_Bag_08")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -1)
    title:SetText(w.isBank and "Bank" or "Bags QoL")
    ns.PaintText(title, "title")

    w.subtitle = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    w.subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
    w.subtitle:SetTextColor(0.75, 0.75, 0.75)
    -- next to the name: "29 free / 68"
    w.free = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    w.free:SetPoint("LEFT", w.subtitle, "RIGHT", 10, 0)
    w.total = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    w.total:SetPoint("LEFT", w.free, "RIGHT", 4, 0)
    w.total:SetTextColor(0.6, 0.6, 0.6)
    -- free: nil when it isn't known; state: "low" (orange), "full" (red) or nil
    function w.SetFree(free, total, state)
        w.free:SetShown(free ~= nil)
        w.total:SetShown(free ~= nil)
        if free then
            w.free:SetText(free .. " free")
            if state == "full" then w.free:SetTextColor(1, 0.25, 0.25)
            elseif state == "low" then w.free:SetTextColor(1, 0.6, 0.2)
            else w.free:SetTextColor(1, 1, 1) end
            w.total:SetText("/ " .. total)
        end
        barPart, barState = free and total > 0 and (total - free) / total or nil, state
        PaintBar(ns.look)
        w.PlaceHeader()
    end

    -- the X sits inside the header band, on the row of the buttons
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -8, -7)
    w.close = close

    local function SavePosition()
        local point, _, rel, x, y = f:GetPoint()
        db[w.posKey] = { point, rel, x, y }
        if ns.PlacePanels then ns.PlacePanels() end -- (moved or resized: the panel beside it may change side)
    end
    w.SavePosition = SavePosition

    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
    end)

    w.viewButton = FlatButton(f, "Sections", 70)
    w.viewButton:SetPoint("RIGHT", close, "LEFT", -6, 0) -- (the bags window puts Options in between)
    w.viewButton.tip = "Switch between sections and the plain bag order."
    w.viewButton:SetSize(ICON, ICON)
    w.viewButton.text:Hide()
    do -- its picture is drawn: three lines (sections) or a small grid (the bags in their order)
        local glyph = {}
        local function Part(plain, x, y, wide, high)
            local t = w.viewButton:CreateTexture(nil, "ARTWORK")
            t:SetTexture("Interface\\Buttons\\WHITE8X8")
            t:SetSize(wide, high)
            t:SetPoint("CENTER", x, y)
            t.plain = plain
            glyph[#glyph + 1] = t
        end
        for i = -1, 1 do
            Part(false, 0, i * 5, 14, 2)
            for j = -1, 1 do Part(true, j * 5, i * 5, 4, 4) end
        end
        w.viewButton.glyph = glyph
        ns.PaintButton(w.viewButton)
    end
    -- shows what you see now; click to switch
    function w.UpdateViewButton()
        local plain = db and db.view == "plain"
        for _, t in ipairs(w.viewButton.glyph) do t:SetShown(t.plain == (plain and true or false)) end
        w.viewButton.tipTitle = plain and "Bag order" or "Sections"
    end

    local sortable = w.isBank and true or SortBagsFn
    if sortable then
        w.sortButton = FlatButton(f, "Sort", 50)
        w.sortButton:SetPoint("RIGHT", w.viewButton, "LEFT", -4, 0)
        MakeIconButton(w.sortButton, "Sort",
            { atlas = "bags-button-autosort-up", size = 26, fallback = "Interface\\Icons\\INV_Pet_Broom" })
        w.sortButton.tip = w.isBank and "Let the game tidy your bank." or "Let the game tidy your bags."
        w.sortButton:SetScript("OnClick", function(self)
            if self.disabled then return end -- the bank away from the banker: it can't be sorted
            PlaySound(SOUNDKIT and SOUNDKIT.UI_BAG_SORTING_01 or 852)
            if w.isBank then SortBank() else SortBagsFn() end
        end)
    end

    -- search box
    local search = CreateFrame("EditBox", name .. "Search", f, "InputBoxTemplate")
    w.search = search
    search:SetSize(190, 18)
    search:SetPoint("TOPRIGHT", -10, -37)
    search:SetAutoFocus(false)
    w.searchHint = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    w.searchHint:SetPoint("LEFT", 16, 0)
    local glass = search:CreateTexture(nil, "OVERLAY")
    glass:SetSize(12, 12)
    glass:SetPoint("LEFT", 1, 0)
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("common-search-magnifyingglass") then
        glass:SetAtlas("common-search-magnifyingglass")
    else
        glass:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
    end
    glass:SetVertexColor(0.6, 0.6, 0.6)
    w.searchHint:SetText("Search...")
    search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    search:SetTextInsets(16, 16, 0, 0)
    -- the X that clears the search (shown only while there is text)
    local clear = CreateFrame("Button", nil, search)
    clear:SetSize(14, 14)
    clear:SetPoint("RIGHT", -2, 0)
    clear.tex = clear:CreateTexture(nil, "ARTWORK")
    clear.tex:SetAllPoints()
    clear.tex:SetTexture("Interface\\FriendsFrame\\ClearBroadcastIcon")
    clear.tex:SetAlpha(0.6)
    clear:SetScript("OnEnter", function(self) self.tex:SetAlpha(1) end)
    clear:SetScript("OnLeave", function(self) self.tex:SetAlpha(0.6) end)
    clear:SetScript("OnClick", function()
        search:SetText("")
        search:ClearFocus()
        PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF or 857)
    end)
    clear:Hide()
    w.searchClear = clear

    -- footer
    w.money = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    w.money:SetPoint("BOTTOMLEFT", PAD + 16, 11)

    -- the bank's resize corner is bottom right: the footer text and button move left to make room
    local rightPad = w.isBank and PAD + 16 or PAD

    w.hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    w.hint:SetPoint("BOTTOMRIGHT", -rightPad, 12)
    w.hint:SetText("Drag items between sections")
    local footLine = f:CreateTexture(nil, "BORDER")
    footLine:SetPoint("BOTTOMLEFT", 1, FOOTER - 2)
    footLine:SetPoint("BOTTOMRIGHT", -1, FOOTER - 2)
    footLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.Rule(footLine)
    ns.PaintTexture(footLine, "border", 0.4)

    w.actionButton = FlatButton(f, "", 140) -- Sell all (bags) or Buy bank tab (bank)
    w.actionButton:SetPoint("BOTTOMRIGHT", -rightPad, 8)
    w.actionButton:Hide()

    -- Corner grip: drag it to make the window wider/narrower and taller/shorter.
    -- The items rearrange to the width; when they don't fit in the height, the mouse wheel scrolls them.
    -- Bags: grip bottom left, the top-right corner stays. Bank: grip bottom right, the top-left corner stays.
    local fromLeft = not w.isBank
    local grip = CreateFrame("Button", nil, f)
    w.grip = grip
    grip:SetSize(16, 16)
    if fromLeft then grip:SetPoint("BOTTOMLEFT", 3, 3) else grip:SetPoint("BOTTOMRIGHT", -3, 3) end
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    -- the game's grip points to the bottom right: mirror it on the left
    if fromLeft then
        for _, tex in ipairs({ grip:GetNormalTexture(), grip:GetHighlightTexture(), grip:GetPushedTexture() }) do
            tex:SetTexCoord(1, 0, 0, 1)
        end
    end
    grip:SetScript("OnMouseDown", function(self)
        -- pin the window by its top corner on the other side
        self.left, self.right, self.top = f:GetLeft(), f:GetRight(), f:GetTop()
        f:ClearAllPoints()
        if fromLeft then
            f:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", self.right, self.top)
        else
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", self.left, self.top)
        end
        self:SetScript("OnUpdate", function(g)
            -- the button was released outside the grip, or the window closed: stop
            if not IsMouseButtonDown("LeftButton") then
                g:SetScript("OnUpdate", nil)
                SavePosition()
                return
            end
            local x, y = CursorUI()
            local wanted = fromLeft and (g.right - x) or (x - g.left)
            local width = math.floor(math.max(MIN_W, math.min(UIParent:GetWidth(), wanted)))
            local height = math.floor(math.max(MIN_H, math.min(UIParent:GetHeight(), g.top - y)))
            if width ~= db[w.wKey] or height ~= db[w.hKey] then
                db[w.wKey], db[w.hKey] = width, height
                ns.LayoutWindow(w)
            end
        end)
    end)
    grip:SetScript("OnMouseUp", function(self)
        self:SetScript("OnUpdate", nil)
        SavePosition()
    end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Drag to resize the window.", 1, 1, 1)
        GameTooltip:AddLine("The items rearrange to fit. Use the mouse wheel to scroll.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- the area that holds sections and items: it scrolls with the mouse wheel when the window is too short
    local scroll = CreateFrame("ScrollFrame", nil, f)
    w.scroll = scroll
    scroll:SetPoint("TOPLEFT", PAD, -HEADER)
    scroll:SetPoint("BOTTOMRIGHT", -PAD - SCROLLBAR, FOOTER)
    local content = CreateFrame("Frame", nil, scroll)
    w.content = content
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)

    -- a thin scroll bar on the right
    local track = f:CreateTexture(nil, "ARTWORK")
    track:SetPoint("TOPRIGHT", -PAD + 2, -HEADER)
    track:SetPoint("BOTTOMRIGHT", -PAD + 2, FOOTER)
    track:SetWidth(4)
    track:SetTexture("Interface\\Buttons\\WHITE8X8")
    track:SetVertexColor(1, 1, 1, 0.06)
    local thumb = f:CreateTexture(nil, "OVERLAY")
    thumb:SetWidth(4)
    thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.PaintTexture(thumb, "scroll", 0.8)

    -- the last items fade out when there is more below
    local fade = CreateFrame("Frame", nil, f)
    fade:SetPoint("BOTTOMLEFT", scroll)
    fade:SetPoint("BOTTOMRIGHT", scroll)
    fade:SetHeight(16)
    fade:SetFrameLevel(f:GetFrameLevel() + 20) -- (over the item buttons, under what you drop on)
    fade:Hide()
    fade.tex = fade:CreateTexture(nil, "OVERLAY")
    fade.tex:SetAllPoints()
    fade.tex:SetTexture("Interface\\Buttons\\WHITE8X8")
    fade.works = fade.tex.SetGradient and CreateColor and true or false
    ns.OnLook(function(L)
        if not fade.works then return end
        fade.works = pcall(fade.tex.SetGradient, fade.tex, "VERTICAL",
            CreateColor(L.bg[1], L.bg[2], L.bg[3], 0.9), CreateColor(L.bg[1], L.bg[2], L.bg[3], 0))
    end)

    function w.UpdateScroll()
        local viewH = scroll:GetHeight()
        local contentH = content:GetHeight()
        local maxScroll = math.max(0, contentH - viewH)
        local cur = math.min(scroll:GetVerticalScroll(), maxScroll)
        scroll:SetVerticalScroll(cur)
        fade:SetShown(fade.works and maxScroll - cur > 1)
        if maxScroll <= 0 or viewH <= 0 then
            track:Hide() thumb:Hide()
            return
        end
        local trackH = track:GetHeight()
        local thumbH = math.max(20, trackH * viewH / contentH)
        thumb:SetHeight(thumbH)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", track, "TOP", 0, -(trackH - thumbH) * cur / maxScroll)
        track:Show() thumb:Show()
    end

    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local maxScroll = math.max(0, content:GetHeight() - self:GetHeight())
        local new = self:GetVerticalScroll() - delta * (SIZE + GAP) * 2
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, new)))
        w.UpdateScroll()
    end)

    -- room for a row under the header (the bank's bag slots): the item area moves down
    function w.SetTopRow(height)
        local top = -HEADER - (height or 0)
        scroll:SetPoint("TOPLEFT", PAD, top)
        track:SetPoint("TOPRIGHT", -PAD + 2, top)
        w.UpdateScroll()
    end

    -- The header follows the window width: the search box takes the room right of your name and the free slots
    -- (up to 190), and the bar under the band gets its length.
    function w.PlaceHeader()
        local frameW = f:GetWidth() or 0
        if frameW <= 0 then return end
        -- (52 is where the title, and the line under it, start)
        local text = 52 + (w.subtitle:GetStringWidth() or 0)
        if w.free:IsShown() then text = text + 14 + (w.free:GetStringWidth() or 0) + (w.total:GetStringWidth() or 0) end
        -- (the box's own frame is drawn about 5 pixels outside its left edge)
        search:SetWidth(math.max(60, math.min(190, frameW - 10 - text - 12 - 5)))
        bar:SetShown((barPart or 0) > 0)
        if (barPart or 0) > 0 then bar:SetWidth(math.max(1, (frameW - 2) * barPart)) end
    end
    hooksecurefunc(w.subtitle, "SetText", function() w.PlaceHeader() end)

    -- shown when there is nothing to show yet
    w.emptyNote = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    w.emptyNote:SetPoint("TOP", 0, -HEADER - 30)
    w.emptyNote:SetWidth(300)
    w.emptyNote:Hide()
    return w
end

local bagWin = NewWindow("bags")
local bankWin = NewWindow("bank")
local f = bagWin.f -- the bags window (most of the code below is about it)

---------------------------------------------------------------------------
-- Bags window only: Options menu and the Bank button
---------------------------------------------------------------------------
local optionsButton = FlatButton(f, "Options", 60)
MakeIconButton(optionsButton, "Options",
    { atlas = "questlog-icon-setting", size = 16, fallback = "Interface\\Icons\\INV_Misc_Gear_01" })
-- from right to left: the X, Options, then what changes this window (view, Sort), then what opens others (Bank, Overview)
optionsButton:SetPoint("RIGHT", bagWin.close, "LEFT", -2, 0)
bagWin.viewButton:ClearAllPoints()
bagWin.viewButton:SetPoint("RIGHT", optionsButton, "LEFT", -10, 0)
optionsButton.tip = "Bags QoL options."

local bankButton = FlatButton(f, "Bank", 46)
bankButton:SetPoint("RIGHT", bagWin.sortButton or bagWin.viewButton, "LEFT", -10, 0)
MakeIconButton(bankButton, "Bank", "Interface\\Icons\\INV_Box_02")
bankButton.tip = "Open your bank. Away from the banker it shows what was there at your last visit."

do -- (the Overview window itself is further down)
    local b = FlatButton(f, "Overview", 60)
    b:SetPoint("RIGHT", bankButton, "LEFT", -4, 0)
    MakeIconButton(b, "Overview", "Interface\\Icons\\INV_Misc_Coin_01")
    b.tip = "What your things are worth, what to do with your quest items, and what sells well right now."
    b:SetScript("OnClick", function() if ns.ToggleOverview then ns.ToggleOverview() end end)
    ns.overviewButton = b
end

---------------------------------------------------------------------------
-- The panels beside the bags window: Overview, Options and Appearance, one at a time.
-- On the side with more room; on the other side when the bank window is in the way there and
-- that side is free. Their place counts also while the bags are closed.
---------------------------------------------------------------------------
do
    local DOCK = 6
    local panels = {}

    local function Place(p)
        p:ClearAllPoints()
        local left, right, top = f:GetLeft(), f:GetRight(), f:GetTop()
        if not (left and right and top) then
            p:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
            return
        end
        local W = p:GetWidth()
        local roomL, roomR = left, UIParent:GetWidth() - right
        local bank = bankWin.f
        local function Free(onLeft)
            if (onLeft and roomL or roomR) < W + DOCK then return false end
            if not (bank:IsShown() and bank:GetLeft()) then return true end
            local x1 = onLeft and left - DOCK - W or right + DOCK
            return bank:GetRight() <= x1 or bank:GetLeft() >= x1 + W
                or bank:GetBottom() >= top or bank:GetTop() <= top - p:GetHeight()
        end
        local onLeft = roomL >= roomR
        if not Free(onLeft) and Free(not onLeft) then onLeft = not onLeft end
        if onLeft then
            p:SetPoint("TOPRIGHT", f, "TOPLEFT", -DOCK, 0)
        else
            p:SetPoint("TOPLEFT", f, "TOPRIGHT", DOCK, 0)
        end
    end

    function ns.PlacePanels()
        for _, p in ipairs(panels) do
            if p:IsShown() then Place(p) end
        end
    end

    -- call it from the panel's OnShow: closes the other ones and puts it in its place
    function ns.PanelShown(p)
        for _, other in ipairs(panels) do
            if other ~= p and other:IsShown() then other:Hide() end
        end
        Place(p)
    end

    function ns.AddPanel(p) panels[#panels + 1] = p end

    -- (when a window opens, its own OnShow further down calls PlacePanels)
    bankWin.f:HookScript("OnHide", ns.PlacePanels)
end

local options = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate")
options:Hide()
options:SetFrameLevel(f:GetFrameLevel() + 30)
ns.PaintPanel(options)
options:EnableMouse(true)
options:SetClampedToScreen(true)
ns.AddPanel(options)

local OPTION_LIST = {
    { head = "Selling and looting" },
    { key = "autoSellGrey", label = "Auto-sell grey items",
      tip = "When you open a merchant, grey (poor quality) items are sold for you." },
    { key = "autoSellAll", label = "Auto-sell everything in Sell",
      tip = "When you open a merchant, every item in the Sell section is sold for you. Blue and better items, and green items or recipes without a known auction price, are never sold unless you marked them Sell yourself." },
    { key = "fastLoot", label = "Loot everything at once",
      tip = "When a loot window opens, everything is picked up right away, whether you hold Shift or not. Items that ask for confirmation (bind on pickup) still ask. Locked items (group loot rolls) are left alone." },
    { head = "Bags and bank" },
    { key = "keepOneGroup", invert = true, label = "Split Keep into groups",
      tip = "Keep is shown as Gear, Consumables, Materials and Other, each with its own +/-. Turn it off for one Keep section." },
    { key = "noBeside", invert = true, label = "Small sections side by side",
      tip = "Sections with one row of items share a line when they fit, so there is less to scroll." },
    { key = "roomAt", count = true, label = "Make Room at",
      tip = "When your bags have this many free slots or fewer, quest items whose quests are over for you and that nobody pays for, then the cheapest items in Sell get numbers 1, 2, 3 and a Make room button destroys number 1 (it always asks first). Change the number with - and +; click the name to turn it off or on." },
    { key = "hideBarCount", invert = true, label = "Free slots on the bag bar",
      tip = "The backpack button of the game's bag bar shows your free slots out of all of them, for example 5/89 (special bags and the keyring don't count). Orange at the Make Room limit, red when your bags are full. It replaces the game's own number there." },
    { key = "blizzBank", invert = true, label = "Use Bags QoL for the bank",
      tip = "At the banker, your bank opens in the Bags QoL bank window. Turn it off to use the game's bank window (for example to change the settings of your bank tabs)." },
    { key = "hideMail", invert = true, label = "Mail panel for your characters",
      tip = "On the Send Mail page, a panel lists what you carry that your other characters can use. Prepare writes the name and attaches the items; you press Send." },
    { head = "Icons and tooltips" },
    { key = "hideOverlays", invert = true, label = "Item level, upgrade arrow and BoE",
      tip = "On weapons and armor: the item level (bottom left), BoE when it binds on equip and isn't bound yet, and a green arrow when its item level is higher than what you wear there." },
    { key = "longTips", invert = true, label = "Short tooltips",
      tip = "Item tooltips show only the main lines. Hold Alt for the details: how many are sold, averages and trends, disenchant materials, and each character's count." },
    { key = "hideSellLines", invert = true, label = "Vendor, auction and disenchant",
      tip = "On green and blue gear: what disenchanting gives, the vendor, auction and disenchant value, and which pays most." },
    { key = "hideCounts", invert = true, label = "Item counts of all your characters",
      tip = "Item tooltips show how many you have in your bags and bank, and on your other characters. A character is counted after it opens its bags (and its bank) once with Bags QoL." },
    { head = "Updates" },
    { key = "newsOff", account = true, invert = true, label = "Show what's new after an update",
      tip = "The first time you log in after an update with something new, a small window shows it. One setting for all your characters. /qb new opens it at any time." },
}

-- Make Room: free slots at which it starts (0 = off); 3 until you change it
local function RoomAt()
    return (db and tonumber(db.roomAt)) or 3
end
ns.RoomAt = RoomAt

local switches = {}
local function UpdateSwitches()
    for _, sw in ipairs(switches) do
        local store = sw.account and BagsQoLDB or not sw.account and db -- (account: one for all your characters)
        local on = store and store[sw.key] and true or false
        if sw.invert then on = not on end
        if sw.count then
            local n = RoomAt()
            on = n > 0
            sw.value:SetText(n == 0 and "off" or n == 1 and "1 free slot" or n .. " free slots")
        end
        sw.fill:SetShown(on)
        sw.label:SetTextColor(on and 1 or 0.75, on and 1 or 0.75, on and 1 or 0.75)
    end
end

do -- (the panel itself)
local W, PADO = 280, 12
ns.PanelHeader(options, "Options", function() options:Hide() end)

local y = 36
local function Head(text)
    y = y + 4
    local h = options:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", PADO, -y)
    h:SetText(text)
    ns.PaintText(h, "title")
    local rule = options:CreateTexture(nil, "ARTWORK")
    rule:SetPoint("TOPLEFT", PADO, -y - 16)
    rule:SetWidth(W - PADO * 2)
    rule:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.Rule(rule)
    ns.PaintTexture(rule, "border", 0.5)
    y = y + 21
end

local function Switch(opt)
    local row = CreateFrame("Button", nil, options)
    row:SetSize(W - PADO * 2, 20)
    row:SetPoint("TOPLEFT", PADO, -y)
    y = y + 22
    local light = row:CreateTexture(nil, "HIGHLIGHT")
    light:SetPoint("TOPLEFT", -4, 0)
    light:SetPoint("BOTTOMRIGHT", 4, 0)
    light:SetColorTexture(1, 1, 1, 0.06)
    -- a minimal switch: a thin square, filled when on
    local box = row:CreateTexture(nil, "ARTWORK")
    box:SetSize(12, 12)
    box:SetPoint("LEFT")
    box:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.OnLook(function(L)
        local c = L.ownAc and L.mark or L.border
        box:SetVertexColor(c[1], c[2], c[3], 0.9)
    end)
    local inner = row:CreateTexture(nil, "ARTWORK", nil, 1)
    inner:SetPoint("TOPLEFT", box, 1, -1)
    inner:SetPoint("BOTTOMRIGHT", box, -1, 1)
    inner:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.PaintTexture(inner, "bg")
    local fill = row:CreateTexture(nil, "ARTWORK", nil, 2)
    fill:SetPoint("TOPLEFT", box, 3, -3)
    fill:SetPoint("BOTTOMRIGHT", box, -3, 3)
    fill:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.PaintTexture(fill, "mark")
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", box, "RIGHT", 8, 0)
    label:SetText(opt.label)
    local value -- Make Room: its number of free slots, between a - and a + button
    local function Changed()
        PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
        UpdateSwitches()
        if opt.key == "blizzBank" and ns.ApplyBankChoice then ns.ApplyBankChoice() end
        if (opt.key == "keepOneGroup" or opt.key == "noBeside") and ns.Layout then ns.Layout() end
        if opt.key == "hideOverlays" and ns.Layout then ns.Layout() end
        if opt.key == "roomAt" and ns.Refresh then ns.Refresh() end
        if opt.key == "roomAt" or opt.key == "hideBarCount" then ns.UpdateBarCount() end
        if opt.key == "newsOff" then ns.UpdateNewsBox() end
        if opt.key == "hideMail" and ns.UpdateMail then ns.UpdateMail() end
    end
    if opt.count then
        local function Step(text, by, tip)
            local b = FlatButton(row, text, 20)
            b:SetHeight(18)
            b.tip = tip
            b:SetScript("OnClick", function()
                local n = RoomAt()
                -- (while it's off, + turns it on again at the number it had)
                if n == 0 then n = by > 0 and (db.roomLast or 3) or 0 else n = math.max(1, n + by) end
                if n == RoomAt() then return end
                db.roomAt = n
                Changed()
            end)
            return b
        end
        local more = Step("+", 1, "One free slot more: Make Room starts earlier.")
        more:SetPoint("RIGHT")
        local less = Step("-", -1, "One free slot less: Make Room starts later.")
        less:SetPoint("RIGHT", more, "LEFT", -76, 0)
        value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        value:SetPoint("LEFT", less, "RIGHT", 0, 0)
        value:SetPoint("RIGHT", more, "LEFT", 0, 0)
        value:SetJustifyH("CENTER")
        ns.PaintText(value, "title")
    end
    row:SetScript("OnClick", function()
        if opt.count then
            -- off, or on again at the number it had
            local n = RoomAt()
            if n > 0 then db.roomLast = n end
            db.roomAt = n > 0 and 0 or db.roomLast or 3
        elseif opt.account then
            BagsQoLDB = BagsQoLDB or {}
            BagsQoLDB[opt.key] = not BagsQoLDB[opt.key] or nil
        else
            db[opt.key] = not db[opt.key] or nil
        end
        Changed()
    end)
    row:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(opt.label .. (value and " " .. (value:GetText() or "") or ""), 1, 1, 1)
        GameTooltip:AddLine(opt.tip, 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    switches[#switches + 1] = { key = opt.key, invert = opt.invert, account = opt.account, count = opt.count, fill = fill, label = label, value = value }
end

for _, opt in ipairs(OPTION_LIST) do
    if opt.head then Head(opt.head) else Switch(opt) end
end

y = y + 8
local looks = FlatButton(options, "Appearance: themes, colors, opacity", W - PADO * 2)
looks:SetPoint("TOPLEFT", PADO, -y)
looks:SetScript("OnClick", function() ns.ToggleAppearance() end)
y = y + 28
local how = options:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
how:SetPoint("TOPLEFT", PADO, -y)
how:SetWidth(W - PADO * 2)
how:SetJustifyH("LEFT")
how:SetText("To change an item's label, drag it onto another section, or onto the names that appear at the bottom of the window. Alt+click makes it a favorite.")
options:SetSize(W, y + math.max(36, math.ceil(how:GetStringHeight() or 0)) + PADO)

options:SetScript("OnShow", function()
    UpdateSwitches()
    SetActive(optionsButton, true)
    ns.PanelShown(options)
end)
options:SetScript("OnHide", function() SetActive(optionsButton, false) end)
function ns.ToggleOptions() options:SetShown(not options:IsShown()) end
optionsButton:SetScript("OnClick", ns.ToggleOptions)
f:HookScript("OnHide", function() options:Hide() end)
end

---------------------------------------------------------------------------
-- Section headers (each window has its own)
---------------------------------------------------------------------------
local function GetHeader(w, i)
    local h = w.headers[i]
    if h then return h end
    h = CreateFrame("Frame", nil, w.content)
    h:SetHeight(SECTION - 4)
    -- + / - : click the title to close or open the section
    -- drawn with two thin lines in the section's colour: "-" open, "+" closed
    h.toggle = CreateFrame("Frame", nil, h)
    h.toggle:SetPoint("LEFT", 1, 0)
    h.toggle:SetSize(10, 10)
    h.toggleH = h.toggle:CreateTexture(nil, "ARTWORK")
    h.toggleH:SetTexture("Interface\\Buttons\\WHITE8X8")
    h.toggleH:SetSize(9, 1.5)
    h.toggleH:SetPoint("CENTER")
    h.toggleV = h.toggle:CreateTexture(nil, "ARTWORK")
    h.toggleV:SetTexture("Interface\\Buttons\\WHITE8X8")
    h.toggleV:SetSize(1.5, 9)
    h.toggleV:SetPoint("CENTER")
    h:EnableMouse(true)
    h:SetScript("OnMouseUp", function(self)
        if not self.key then return end
        -- (opened, the empty slots go to a line of their own and another title comes under the mouse:
        -- the second half of a double click must not close that one)
        local now = GetTime()
        if ns.headKey and ns.headKey ~= self.key and now - ns.headAt < 0.4 then return end
        ns.headKey, ns.headAt = self.key, now
        if self.key == "empty" then
            db.emptyOpen = not db.emptyOpen or nil -- (closed, it's one slot with their number)
        else
            db.collapsed[self.key] = (not db.collapsed[self.key]) or nil
        end
        PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
        ns.LayoutWindow(w)
        -- its tooltip may say something else now
        if GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
            if self:IsMouseOver() then self:GetScript("OnEnter")(self) end
        end
    end)
    h:SetScript("OnEnter", function(self)
        if self.tipFn then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local ok = pcall(self.tipFn, GameTooltip)
            if ok then GameTooltip:Show() else GameTooltip:Hide() end
        end
    end)
    h:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    h.bar = h:CreateTexture(nil, "ARTWORK")
    h.bar:SetPoint("LEFT", h.toggle, "RIGHT", 6, 0)
    h.bar:SetSize(3, 14)
    h.bar:SetTexture("Interface\\Buttons\\WHITE8X8")
    h.label = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h.label:SetPoint("LEFT", h.bar, "RIGHT", 6, 0)
    h.count = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- how many, right after the title
    h.count:SetPoint("LEFT", h.label, "RIGHT", 8, 0)
    h.count:SetTextColor(0.7, 0.7, 0.7)
    h.light = h:CreateTexture(nil, "HIGHLIGHT")
    h.light:SetAllPoints()
    h.light:SetColorTexture(1, 1, 1, 0.06)
    h.value = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- the money, on the right
    h.value:SetPoint("RIGHT")
    h.value:SetTextColor(0.85, 0.85, 0.85)
    h.rule = h:CreateTexture(nil, "BACKGROUND")
    h.rule:SetPoint("BOTTOMLEFT", 0, -1)
    h.rule:SetPoint("BOTTOMRIGHT", 0, -1)
    h.rule:SetTexture("Interface\\Buttons\\WHITE8X8")
    ns.Rule(h.rule)
    w.headers[i] = h
    return h
end

-- the number after a section's title, and how many of its items are new
function ns.CountNew(h)
    local n = 0
    for _, e in ipairs(h.items or {}) do
        if e.info and e.stackKey and not e.ghost and db.newItems and db.newItems[e.stackKey] then n = n + 1 end
    end
    h.count:SetText((h.countText or "") .. ((n > 0 and not h.tight) and ("  |cffcce6ff%d new|r"):format(n) or ""))
end

---------------------------------------------------------------------------
-- Item buttons: one hidden frame per bag (its ID is the bag), one button per slot (its ID is the slot).
-- Bank containers live in the bank window, the others in the bags window.
---------------------------------------------------------------------------
local bagFrames, buttons = {}, {}

local function BagFrame(bag)
    local p = bagFrames[bag]
    if not p then
        p = CreateFrame("Frame", nil, isBankBag[bag] and bankWin.content or bagWin.content)
        p:SetID(bag)
        p.GetBagID = p.GetID
        p:SetAllPoints()
        bagFrames[bag] = p
    end
    return p
end

-- label badge in the top-left corner
local function AddBadge(b)
    b.badge = b:CreateTexture(nil, "OVERLAY", nil, 6)
    b.badge:SetSize(13, 13)
    b.badge:SetPoint("TOPLEFT", 1, -1)
    b.badge:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.badgeEdge = b:CreateTexture(nil, "OVERLAY", nil, 5)
    b.badgeEdge:SetPoint("TOPLEFT", b.badge, -1, 1)
    b.badgeEdge:SetPoint("BOTTOMRIGHT", b.badge, 1, -1)
    b.badgeEdge:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.badgeText = b:CreateFontString(nil, "OVERLAY")
    b.badgeText:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    b.badgeText:SetPoint("CENTER", b.badge, "CENTER", 0, 0)
    b.badgeText:SetDrawLayer("OVERLAY", 7)

    -- every corner has one job: top left what it is (star, letter, BoE), top right one signal (Make Room, the
    -- upgrade arrow or how fast it sells), bottom left the item level, bottom right how many
    b.ilvlText = b:CreateFontString(nil, "OVERLAY")
    if Number12Font_o1 then b.ilvlText:SetFontObject(Number12Font_o1) else b.ilvlText:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE") end
    b.ilvlText:SetPoint("BOTTOMLEFT", 2, 2)
    b.ilvlText:SetDrawLayer("OVERLAY", 7)
    b.boeText = b:CreateFontString(nil, "OVERLAY")
    b.boeText:SetFont(STANDARD_TEXT_FONT, 9, "OUTLINE")
    b.boeText:SetPoint("TOPLEFT", 2, -2) -- (ShowOverlays moves it under a star or a letter)
    b.boeText:SetDrawLayer("OVERLAY", 7)
    b.boeText:SetText("BoE")
    b.boeText:SetTextColor(0.4, 0.9, 1)
    b.upArrow = b:CreateTexture(nil, "OVERLAY", nil, 7)
    b.upArrow:SetSize(14, 14)
    b.upArrow:SetPoint("TOPRIGHT", -1, -1)
    -- the game's green bag arrow when this client has it, otherwise a tinted arrow
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("bags-greenarrow") then
        b.upArrow:SetAtlas("bags-greenarrow")
    else
        b.upArrow:SetTexture("Interface\\Buttons\\Arrow-Up-Up")
    end
    b.upArrow:SetDesaturated(true) -- (ShowOverlays gives it its color)
    -- Make Room: 1, 2, 3 on the cheapest items to throw away, on a dark disc with an orange ring
    -- (so it never reads as a stack count)
    local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
    b.roomRing = b:CreateTexture(nil, "OVERLAY", nil, 5)
    b.roomRing:SetTexture(CIRCLE)
    b.roomRing:SetSize(18, 18)
    b.roomRing:SetPoint("TOPRIGHT", 1, 1)
    b.roomRing:SetVertexColor(1, 0.55, 0.2, 1)
    b.roomRing:Hide()
    b.roomDisc = b:CreateTexture(nil, "OVERLAY", nil, 6)
    b.roomDisc:SetTexture(CIRCLE)
    b.roomDisc:SetSize(15, 15)
    b.roomDisc:SetPoint("CENTER", b.roomRing, "CENTER")
    b.roomDisc:SetVertexColor(0.05, 0.05, 0.05, 0.95)
    b.roomDisc:Hide()
    b.roomNum = b:CreateFontString(nil, "OVERLAY")
    b.roomNum:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    b.roomNum:SetPoint("CENTER", b.roomRing, "CENTER", 0, 0)
    b.roomNum:SetDrawLayer("OVERLAY", 7)
    b.roomNum:SetTextColor(1, 0.65, 0.25)
    -- Auction: three bars, all green when it sells fast, two yellow when slowly, one red when hardly ever (from your scans)
    b.sellBack = b:CreateTexture(nil, "OVERLAY", nil, 6)
    b.sellBack:SetColorTexture(0, 0, 0, 0.75)
    b.sellBack:SetSize(13, 12)
    b.sellBack:SetPoint("TOPRIGHT", -2, -2)
    b.sellBack:Hide()
    b.sellBars = {}
    for i = 1, 3 do
        local t = b:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetTexture("Interface\\Buttons\\WHITE8X8")
        t:SetSize(3, 1 + i * 3)
        t:SetPoint("BOTTOMLEFT", b.sellBack, "BOTTOMLEFT", 1 + (i - 1) * 4, 1)
        t:Hide()
        b.sellBars[i] = t
    end
    -- the empty slots closed to one: how many they are
    b.freeNum = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.freeNum:SetPoint("CENTER")
    b.freeNum:SetTextColor(0.8, 0.8, 0.8)
    -- a favorite: a small gold star (top left, next to the label letter when there is one)
    b.favStar = b:CreateTexture(nil, "OVERLAY", nil, 7)
    b.favStar:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    b.favStar:SetSize(16, 16)
    b.favStar:Hide()
    -- the same star in black, a little bigger, behind it: it reads on any icon
    b.favEdge = b:CreateTexture(nil, "OVERLAY", nil, 6)
    b.favEdge:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    b.favEdge:SetSize(21, 21)
    b.favEdge:SetPoint("CENTER", b.favStar, "CENTER", 0, 0)
    b.favEdge:SetVertexColor(0, 0, 0, 0.9)
    b.favEdge:Hide()
end

local LIQ_COLOR = { fast = { 0.25, 0.95, 0.3 }, slow = { 1, 0.85, 0.2 }, rare = { 1, 0.3, 0.25 } }
-- the arrow: green, for gear of a higher item level than what you wear
ns.ARROW_COLOR = { now = { 0.2, 1, 0.6 } }
local LIQ_TEXT = { fast = "fast", slow = "slowly", rare = "hardly ever" }
ns.LIQ_COLOR, ns.LIQ_TEXT = LIQ_COLOR, LIQ_TEXT

-- item level, upgrade arrow, BoE and the Make Room number on one icon
local function ShowOverlays(b, e)
    local gear = e and e.info and not db.hideOverlays
    if gear and e.ilvl and e.ilvl > 1 then
        local c = (e.quality or 1) == 0 and 0.7 or 1 -- (white: the border already has the quality's colour)
        b.ilvlText:SetText(e.ilvl)
        b.ilvlText:SetTextColor(c, c, c)
        b.ilvlText:Show()
    else
        b.ilvlText:Hide()
    end
    b.freeNum:SetText(e and not e.info and e.freeCount or "")
    local room = e and e.info and e.roomRank
    b.roomNum:SetText(room or "")
    b.roomNum:SetShown(room ~= nil)
    b.roomRing:SetShown(room ~= nil)
    b.roomDisc:SetShown(room ~= nil)
    local arrow = gear and e.upgrade and not room and true or false
    local ac = arrow and ns.ARROW_COLOR[e.upgrade]
    if ac then b.upArrow:SetVertexColor(ac[1], ac[2], ac[3]) end
    b.upArrow:SetShown(arrow)
    local liq = not arrow and not room and e and e.info and e.verdict == "A" and e.liq
    local lc = liq and LIQ_COLOR[liq.level]
    local lit = lc and (liq.level == "fast" and 3 or liq.level == "slow" and 2 or 1) or 0
    b.sellBack:SetShown(lit > 0)
    for i, t in ipairs(b.sellBars) do
        if i <= lit then t:SetVertexColor(lc[1], lc[2], lc[3]) else t:SetVertexColor(0.35, 0.35, 0.35) end
        t:SetShown(lit > 0)
    end
    local fav = e and e.info and e.fav and true or false
    if fav then
        b.favStar:ClearAllPoints()
        if b.badge:IsShown() then b.favStar:SetPoint("LEFT", b.badge, "RIGHT", 2, 0) else b.favStar:SetPoint("TOPLEFT", 1, -1) end
    end
    b.favStar:SetShown(fav)
    b.favEdge:SetShown(fav)
    local boe = gear and e.boe and true or false
    if boe then
        b.boeText:ClearAllPoints()
        b.boeText:SetPoint("TOPLEFT", 2, (fav or b.badge:IsShown()) and -15 or -2)
    end
    b.boeText:SetShown(boe)
end

---------------------------------------------------------------------------
-- New items: a soft pulsing glow on items that arrived in your bags, until the mouse passes over them.
-- Saved per character, so it survives a reload. Each stack is new or not by itself: one more Soul Shard
-- must not light up all the others.
---------------------------------------------------------------------------
-- the stack in a bag slot: the game's own ID for it, which stays the same when it's moved or sorted
-- (its place in the bags if the game doesn't give one)
function ns.StackKey(bag, slot)
    if C_Item and C_Item.GetItemGUID and ItemLocation and ItemLocation.CreateFromBagAndSlot then
        local ok, guid = pcall(C_Item.GetItemGUID, ItemLocation:CreateFromBagAndSlot(bag, slot))
        if ok and type(guid) == "string" then return guid end
    end
    return bag .. ":" .. slot
end

-- the mouse passed over one: the new ones of the same item are seen too
local function ClearNew(hovered)
    if not (hovered.newKey and db.newItems and db.newItems[hovered.newKey]) then return end
    for _, list in pairs(buttons) do
        for _, b in pairs(list) do
            if b.newKey and b.itemID == hovered.itemID then
                db.newItems[b.newKey] = nil
                if b.newGlow then b.newGlow:Hide() b.newAnim:Stop() end
            end
        end
    end
    for _, h in ipairs(bagWin.headers) do if h:IsShown() then ns.CountNew(h) end end
end

local function NewButton(bag, slot)
    local name = ("BagsQoLItem%d_%d"):format(bag, slot)
    local ok, b = pcall(CreateFrame, "ItemButton", name, BagFrame(bag), "ContainerFrameItemButtonTemplate")
    if not ok or not b then
        b = CreateFrame("Button", name, BagFrame(bag), "ContainerFrameItemButtonTemplate")
    end
    b:SetID(slot)
    b:SetSize(SIZE, SIZE)
    b:SetScript("OnEvent", nil)
    b:SetScript("OnShow", nil)
    b.bag, b.slot = bag, slot
    b.cd = b.Cooldown or _G[name .. "Cooldown"]
    b.questBang = b.IconQuestTexture or _G[name .. "IconQuestTexture"]
    if b.NewItemTexture then b.NewItemTexture:Hide() end
    if b.BattlepayItemTexture then b.BattlepayItemTexture:Hide() end

    -- the glow: the game's own one for new items, in the colour of the item's quality. It pulses three times,
    -- then stays, softer, until the mouse passes over it.
    b.newGlow = b:CreateTexture(nil, "OVERLAY", nil, 4)
    b.newGlow:SetPoint("CENTER")
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("bags-glow-white") then
        b.newGlow:SetAtlas("bags-glow-white")
        b.newGlow:SetSize(SIZE, SIZE)
    else
        b.newGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        b.newGlow:SetSize(SIZE * 1.85, SIZE * 1.85)
    end
    b.newGlow:SetBlendMode("ADD")
    b.newGlow:Hide()
    b.newAnim = b.newGlow:CreateAnimationGroup()
    for i = 1, 6 do
        local pulse = b.newAnim:CreateAnimation("Alpha")
        pulse:SetFromAlpha(i % 2 == 1 and 1 or 0.4)
        pulse:SetToAlpha(i == 6 and 0.55 or i % 2 == 1 and 0.4 or 1)
        pulse:SetDuration(0.4)
        pulse:SetOrder(i)
    end

    -- the old bank's own slots (-1): the bag template may not know how to show their tooltip
    if bag == BANK_ID and not USES_TABS then
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            local shown = pcall(GameTooltip.SetBagItem, GameTooltip, self.bag, self.slot)
            if (not shown or not GameTooltip:IsShown()) and BankButtonIDToInvSlotID then
                GameTooltip:SetOwner(self, "ANCHOR_LEFT")
                GameTooltip:SetInventoryItem("player", BankButtonIDToInvSlotID(self.slot))
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnUpdate", nil)
    end

    -- The game's template refreshes the tooltip every frame, on every button, which runs every
    -- tooltip addon. Here it runs only on the button under the mouse, twice a second.
    local onUpdate = b:GetScript("OnUpdate")
    if not onUpdate then
        local enter = b:GetScript("OnEnter")
        b:SetScript("OnEnter", function(self, ...)
            ClearNew(self)
            if enter then return enter(self, ...) end
        end)
    end
    if onUpdate then
        local function Throttled(self, elapsed)
            self.zWait = (self.zWait or 0) + elapsed
            if self.zWait >= 0.5 then
                self.zWait = 0
                onUpdate(self, elapsed)
            end
        end
        b.zThrottled = Throttled -- (/qb perf swaps this to time it)
        b:SetScript("OnUpdate", nil)
        local enter, leave = b:GetScript("OnEnter"), b:GetScript("OnLeave")
        b:SetScript("OnEnter", function(self, ...)
            ClearNew(self)
            self.zWait = 0
            self:SetScript("OnUpdate", self.zThrottled)
            if enter then return enter(self, ...) end
        end)
        b:SetScript("OnLeave", function(self, ...)
            self:SetScript("OnUpdate", nil)
            if leave then return leave(self, ...) end
        end)
    end

    AddBadge(b)

    -- Alt+click: a favorite (always Keep, with a star), or back to the automatic label
    b:HookScript("OnClick", function(self, button)
        if button == "LeftButton" and IsAltKeyDown() and self.itemID and self.bag ~= ns.KEYRING then
            ns.CycleManual(self.itemID)
        end
    end)

    buttons[bag] = buttons[bag] or {}
    buttons[bag][slot] = b
    return b
end

local function GetButton(bag, slot)
    return (buttons[bag] and buttons[bag][slot]) or NewButton(bag, slot)
end

local function ShowBadge(b, verdict, manual)
    local v = verdict and ns.VERDICT[verdict]
    if not v then
        b.badge:Hide() b.badgeEdge:Hide() b.badgeText:Hide()
        return
    end
    local c = v.color
    b.badge:SetVertexColor(c[1] * 0.55, c[2] * 0.55, c[3] * 0.55, 0.95)
    if manual then b.badgeEdge:SetVertexColor(1, 1, 1, 1) else b.badgeEdge:SetVertexColor(c[1], c[2], c[3], 1) end
    b.badgeText:SetText(v.letter)
    b.badgeText:SetTextColor(1, 1, 1)
    b.badge:Show() b.badgeEdge:Show() b.badgeText:Show()
end

local function UpdateButton(b, e)
    local info = e and e.info
    b.itemID = info and info.itemID
    b.hasItem = info and info.itemID and true or nil -- used by the Blizzard template
    b.readable = info and info.isReadable
    b.zEntry = e
    SetItemButtonTexture(b, info and info.iconFileID or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    SetItemButtonCount(b, info and info.stackCount or 0)
    SetItemButtonDesaturated(b, info and info.isLocked)
    if SetItemButtonQuality then
        SetItemButtonQuality(b, info and info.quality, info and info.hyperlink)
    elseif b.IconBorder then
        b.IconBorder:Hide()
    end
    if b.questBang then
        local isQuest, questID, isActive = false, nil, nil
        if info then isQuest, questID, isActive = QuestInfo(b.bag, b.slot) end
        if questID and not isActive then
            b.questBang:SetTexture(TEXTURE_ITEM_QUEST_BANG)
            b.questBang:Show()
        else
            b.questBang:Hide()
        end
    end
    -- the game's gold coin on what goes to the vendor from a special bag (elsewhere the section or the letter says it)
    if b.JunkIcon then b.JunkIcon:SetShown(e and e.info and e.special and e.verdict == "S" and db.view ~= "plain" or false) end
    if b.cd then
        if info then
            local start, duration, enable = SlotCooldown(b.bag, b.slot)
            CooldownFrame_Set(b.cd, start or 0, duration or 0, enable or 0)
        else
            CooldownFrame_Set(b.cd, 0, 0, 0)
            b.cd:Hide()
        end
    end
    -- new item glow
    b.newKey = info and e and e.stackKey or nil
    local isNew = b.newKey and db.newItems and db.newItems[b.newKey]
    if isNew then
        local q = info.quality or 1
        local c = q >= 2 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
        if c then b.newGlow:SetVertexColor(c.r, c.g, c.b) else b.newGlow:SetVertexColor(0.8, 0.9, 1) end
        b.newGlow:SetAlpha(0.55) -- (how it stays after the pulses; a new colour puts it back to full)
        if not b.newGlow:IsShown() then b.newGlow:Show() b.newAnim:Play() end
    elseif b.newGlow:IsShown() then
        b.newGlow:Hide() b.newAnim:Stop()
    end
    -- In Sections the section already says it: letters only in the plain bag order
    local showLetter = db.view == "plain" and e and e.verdict
    ShowBadge(b, showLetter, e and e.manual)
    ShowOverlays(b, e)
end

---------------------------------------------------------------------------
-- Bank away from the banker: simple picture buttons made from what was saved at the last visit.
-- They show the item and its tooltip; Shift+click links it, Alt+click changes its label.
---------------------------------------------------------------------------
local function GetGhost(w, i)
    local g = w.ghosts[i]
    if g then return g end
    g = CreateFrame("Button", nil, w.content)
    g:SetSize(SIZE, SIZE)
    g.icon = g:CreateTexture(nil, "BORDER")
    g.icon:SetAllPoints()
    g.border = g:CreateTexture(nil, "OVERLAY")
    g.border:SetTexture("Interface\\Common\\WhiteIconFrame")
    g.border:SetAllPoints()
    g.count = g:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    g.count:SetPoint("BOTTOMRIGHT", -2, 2)
    g:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    AddBadge(g)
    g:SetScript("OnEnter", function(self)
        local e = self.zEntry
        if not (e and e.info) then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetHyperlink(e.info.hyperlink or ("item:" .. e.info.itemID))
        GameTooltip:Show()
    end)
    g:SetScript("OnLeave", function() GameTooltip:Hide() end)
    g:SetScript("OnClick", function(self)
        local e = self.zEntry
        if not (e and e.info) then return end
        if IsAltKeyDown() and not e.keyring then
            -- labels belong to the character you play: not from another character's bags
            if ns.ViewingAlt and ns.ViewingAlt() then
                print("|cffd4a84bBags QoL|r: labels can be changed only on your own items.")
            else
                ns.CycleManual(e.info.itemID)
            end
        elseif e.info.hyperlink then
            HandleModifiedItemClick(e.info.hyperlink)
        end
    end)
    w.ghosts[i] = g
    return g
end

local function UpdateGhost(g, e)
    g.zEntry = e
    local info = e.info
    g.icon:SetTexture(info and info.iconFileID or "Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    local n = info and info.stackCount or 0
    g.count:SetText(n > 1 and n or "")
    local q = info and info.quality
    local color = q and q >= 2 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if color then
        g.border:SetVertexColor(color.r, color.g, color.b)
        g.border:Show()
    else
        g.border:Hide()
    end
    ShowBadge(g, db.view == "plain" and e.verdict, e.manual)
    ShowOverlays(g, e)
end

---------------------------------------------------------------------------
-- Scanning
---------------------------------------------------------------------------
local entries = {}  -- the bags
local pending = {}  -- itemID -> true: its data is still loading
local tries = {}    -- itemID -> how many times we waited for it (some items never load)
local MAX_TRIES = 3
ns.late = {}        -- itemID -> how many times its data came and it still couldn't be read

-- gives an entry its label, reason and value
-- isQuest: the game marks it as a quest item; questID: the quest it starts (a letter, a head...)
-- otherChar: "Name-Surname" of the character of yours whose item it is, or nil
local function Judge(e, info, isQuest, questID, otherChar)
    e.info = info
    e.quest = (isQuest or questID) and true or nil
    e.questStart = questID
    e.otherChar = otherChar or nil
    local verdict, reason, value, loading, unsure, mailTo = ns.Evaluate(info, e.quest, questID, e.otherChar)
    -- the arrow: "now" or nil (your own gear of a higher item level than what you wear)
    e.upgrade = not otherChar and verdict == "K" and type(reason) == "string"
        and reason:find("^Higher item level than what you wear") and "now" or nil
    -- (already waiting for it: the same refresh can meet an item more than once)
    -- (its data can come after we stopped waiting: noted, so the bags are still refreshed then)
    ns.late[info.itemID] = loading and (ns.late[info.itemID] or 0) or nil
    if loading and not pending[info.itemID] and (tries[info.itemID] or 0) < MAX_TRIES then
        pending[info.itemID] = true
        tries[info.itemID] = (tries[info.itemID] or 0) + 1
    end
    -- (another character's items: the labels chosen on that character, not yours)
    local theirs = otherChar and BagsQoLDB.inv and BagsQoLDB.inv[otherChar]
    local labels = not otherChar and db.manual or theirs and theirs.manual or {}
    local manual = labels[info.itemID]
    -- a favorite: always Keep, on every character
    e.fav = ns.IsFavorite(info.itemID) or nil
    -- (a label set by hand on this character before it was starred must not come back when the star goes)
    if e.fav then
        if not otherChar then db.manual[info.itemID] = nil end
        manual = "K"
    end
    if manual and ns.VERDICT[manual] then
        e.verdict, e.manual = manual, true
        e.reason = e.fav and "Favorite: always kept. Bags QoL never sells it, destroys it or puts it in the bank."
            or otherChar and "You chose this label on that character." or "You chose this label yourself."
        local vendor = select(11, ns.GetInfo(info.hyperlink or info.itemID)) or 0
        local ah = not info.isBound and ns.AuctionPrice(info.itemID, info.hyperlink) -- (a soulbound one can't be auctioned)
        if ah and ns.VendorPrice and (ns.VendorPrice(info.itemID) or ah) < ah then ah = ns.VendorPrice(info.itemID) end -- (no more than vendors ask)
        e.value = (manual == "A" and ah and ah * (info.stackCount or 1)) or vendor * (info.stackCount or 1)
        if manual == "D" then
            -- worth in materials, like the automatic Disenchant label (0 when it can't be disenchanted)
            local o = ns.SellOptions and ns.SellOptions(info.hyperlink, info.isBound, otherChar)
            e.value = o and o.de or 0
        end
    else
        e.verdict, e.reason, e.value = verdict, reason, value or 0
    end
    -- for another character of yours (the mail panel): not what you labelled or starred yourself, not soulbound
    e.mailTo = not e.manual and not otherChar and not info.isBound and mailTo or nil
    -- in Sell, but its auction price isn't known: only you sell it, one by one
    e.unsure = (not e.manual and unsure) or nil
    -- a quest item whose quests are all over for you (Make Room offers it first)
    e.canDestroy = (not e.manual and not e.otherChar and e.verdict == "Q" and type(e.reason) == "string"
        and e.reason:find("^Can destroy")) and true or nil
    -- the same, but worth selling: never offered for destroying
    e.canSell = (not e.manual and not e.otherChar and e.verdict == "Q" and type(e.reason) == "string"
        and e.reason:find("^Can sell")) and true or nil
    e.name = ns.GetInfo(info.hyperlink or info.itemID) or ""
    e.quality = info.quality or 1
    local GetInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    e.classID = GetInstant and select(6, GetInstant(info.itemID))
    -- weapons and armor: item level and "bind on equip, not bound yet", for the icon
    e.ilvl, e.boe, e.notWorn = nil, nil, nil
    if e.classID == 2 or e.classID == 4 then
        local link = info.hyperlink or info.itemID
        local _, _, _, baseLevel, _, _, _, _, equipLoc, _, _, _, _, bindType = ns.GetInfo(link)
        -- (the game also files some things you use, not wear, under weapons and armor: a Spellstone)
        e.notWorn = equipLoc == "" or equipLoc == "INVTYPE_NON_EQUIP_IGNORE" or equipLoc == "INVTYPE_NON_EQUIP" or nil
        if equipLoc and not e.notWorn and equipLoc ~= "INVTYPE_BODY" and equipLoc ~= "INVTYPE_TABARD" then
            local lvl
            if C_Item and C_Item.GetDetailedItemLevelInfo then
                local ok, v = pcall(C_Item.GetDetailedItemLevelInfo, link)
                if ok then lvl = v end
            end
            e.ilvl = tonumber(lvl) or tonumber(baseLevel)
            e.boe = (bindType == 2 and not info.isBound) or nil
        end
    end
    -- Auction: does it really sell? (the bars on the icon)
    e.liq = (e.verdict == "A" and ns.Liquidity) and ns.Liquidity(info.itemID) or nil
end

-- Keep is shown in groups, all in Keep's green; the Favorites have a star before the name
local KEEP_GROUPS = {
    { key = "fav", label = "Favorites", pic = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12|t " },
    { key = "gear", label = "Gear" },
    { key = "cons", label = "Consumables" },
    { key = "mats", label = "Materials" },
    { key = "other", label = "Other" },
}
local function KeepGroup(e)
    if e.fav then return "fav" end               -- the ones you starred, first
    local c = e.classID
    if e.notWorn then return "cons" end          -- a Spellstone: you use it
    if c == 2 or c == 4 then return "gear" end   -- weapons, armor
    if c == 0 then return "cons" end              -- consumables
    if c == 7 or c == 5 then return "mats" end    -- trade goods, reagents
    return "other"
end

-- reads some containers into a list of entries (bagIsSpecial: does this bag get its own section)
local function ReadBags(list, bagIDs, bagIsSpecial)
    for _, bag in ipairs(bagIDs) do
        local n = NumSlots(bag)
        local special = bagIsSpecial(bag) and BagFamily(bag) ~= 0
        local bagName = special and BagName(bag)
        local family = special and BagFamily(bag)
        for slot = 1, n do
            local e = { bag = bag, slot = slot, special = special, bagName = bagName, family = family }
            local info = SlotInfo(bag, slot)
            if info and info.itemID then
                local isQuest, questID = QuestInfo(bag, slot) -- (only these two: a third would mean "another character")
                Judge(e, info, isQuest, questID)
            end
            list[#list + 1] = e
        end
        for slot = n + 1, #(buttons[bag] or {}) do
            buttons[bag][slot]:Hide()
        end
    end
end

local BAG_IDS = {}
for bag = 0, NUM_BAGS do BAG_IDS[#BAG_IDS + 1] = bag end

-- a key: always Keep, whatever its price or its quests say (being "special", it also stays out of
-- selling, Make Room and the free slots)
function ns.JudgeKey(e, info, otherChar)
    Judge(e, info, false, nil, otherChar)
    e.verdict, e.reason, e.value = "K", "On your keyring: always kept.", 0
    e.manual, e.canDestroy, e.canSell, e.liq, e.upgrade, e.unsure, e.fav = nil, nil, nil, nil, nil, nil, nil
end

function ns.HasKeys()
    for _, e in ipairs(entries) do if e.keyring then return true end end
    return false
end

-- the keyring: your keys and one empty slot to drop another one on (nothing while you have no keys)
function ns.ReadKeyring(list)
    local bag = ns.KEYRING
    if not bag then return end
    local keys, empty = 0, nil
    for slot = 1, NumSlots(bag) do
        local info = SlotInfo(bag, slot)
        if info and info.itemID then
            local e = { bag = bag, slot = slot, special = true, keyring = true, bagName = KEYRING or "Keyring" }
            ns.JudgeKey(e, info)
            list[#list + 1] = e
            keys = keys + 1
        else
            empty = empty or slot
        end
    end
    if keys > 0 and empty then
        list[#list + 1] = { bag = bag, slot = empty, special = true, keyring = true, bagName = KEYRING or "Keyring" }
    end
end

---------------------------------------------------------------------------
-- The bank: read live at the banker (and saved for later), or rebuilt from what was saved.
-- Saved for every character in BagsQoLDB.banks["Name-Realm"], so other characters can be shown later.
---------------------------------------------------------------------------
local bankEntries = {}
local bankLive = false -- bankEntries were read at the banker (real slots), not from the saved copy

local function BankKey()
    local realm = ns.Realm and ns.Realm() or ""
    return UnitName("player") .. "-" .. realm
end

-- Looking at another character ("Name-Realm"), or nil for yourself. Both windows then show what
-- was saved for that character, read-only.
local viewKey = nil
function ns.ViewingAlt() return viewKey ~= nil end

local function ViewName(key)
    key = key or viewKey
    if not key then return UnitName("player") end
    local c = BagsQoLDB and BagsQoLDB.inv and BagsQoLDB.inv[key]
    return (c and c.name) or key:match("^([^-]+)") or key
end

local function SavedBank()
    return BagsQoLDB and BagsQoLDB.banks and BagsQoLDB.banks[(not atBank and viewKey) or BankKey()]
end

-- How many of each item every character has, for the tooltips: BagsQoLDB.inv["Name-Realm"] = { bags = {}, bank = {} }
local function SaveCounts(where, counts)
    local realm = ns.Realm and ns.Realm() or ""
    if realm == "" then return end
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.inv = BagsQoLDB.inv or {}
    local key = BankKey()
    local me = BagsQoLDB.inv[key] or {}
    BagsQoLDB.inv[key] = me
    me.name, me.realm, me.class = UnitName("player"), realm, select(2, UnitClass("player"))
    me[where] = counts
    me.t = time()
end

local function SaveBank()
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.banks = BagsQoLDB.banks or {}
    local bags, slots = {}, {}
    local bagItems = {} -- the bags in the bank's bag slots, for the row of bag slots
    for i, bag in ipairs(BankBags()) do
        local size = NumSlots(bag)
        if size > 0 then
            local special = bag ~= BANK_ID and BagFamily(bag) ~= 0
            bags[#bags + 1] = { id = bag, size = size, name = special and BagName(bag) or nil,
                family = special and BagFamily(bag) or nil }
        end
        local inv = BagInvSlot(bag)
        if inv then
            bagItems[#bagItems + 1] = { slot = i - 1, link = GetInventoryItemLink("player", inv),
                icon = GetInventoryItemTexture("player", inv), size = size }
        end
    end
    for _, e in ipairs(bankEntries) do
        local info = e.info
        if info then
            slots[#slots + 1] = { bag = e.bag, slot = e.slot, id = info.itemID, link = info.hyperlink,
                count = info.stackCount, icon = info.iconFileID, q = info.quality,
                bound = info.isBound or nil, loot = info.hasLoot or nil, novalue = info.hasNoValue or nil,
                quest = e.quest }
        end
    end
    BagsQoLDB.banks[BankKey()] = { t = time(), bags = bags, slots = slots, bagItems = bagItems }
    local counts = {}
    for _, s in ipairs(slots) do counts[s.id] = (counts[s.id] or 0) + (s.count or 1) end
    SaveCounts("bank", counts)
end

-- picture entries (ghosts) from a saved copy { bags = { {id, size, name, family} }, slots = { ... } }
local function FromSaved(list, saved, otherChar) -- otherChar: "Name-Surname", for another character's bags
    local byBag = {}
    for _, s in ipairs(saved.slots or {}) do
        byBag[s.bag] = byBag[s.bag] or {}
        byBag[s.bag][s.slot] = s
    end
    for _, b in ipairs(saved.bags or {}) do
        local special = (b.keyring or (b.family and b.family ~= 0)) and true or false
        for slot = 1, b.size or 0 do
            local e = { bag = b.id, slot = slot, ghost = true, special = special, bagName = b.name, family = b.family,
                keyring = b.keyring }
            local s = byBag[b.id] and byBag[b.id][slot]
            if s and s.id and b.keyring then
                ns.JudgeKey(e, { itemID = s.id, hyperlink = s.link, stackCount = s.count, iconFileID = s.icon,
                    quality = s.q, isBound = s.bound }, otherChar)
            elseif s and s.id then
                Judge(e, { itemID = s.id, hyperlink = s.link, stackCount = s.count, iconFileID = s.icon,
                    quality = s.q, isBound = s.bound, hasLoot = s.loot, hasNoValue = s.novalue }, s.quest, nil,
                    otherChar)
            end
            if e.info or not b.keyring then list[#list + 1] = e end -- (a saved keyring: only its keys)
        end
    end
end

local function ScanBank()
    wipe(bankEntries)
    if atBank then -- (your own bank, live: also while the bags window shows another character)
        bankLive = true
        ReadBags(bankEntries, BankBags(), function(bag) return bag ~= BANK_ID end)
        SaveBank()
        return
    end
    bankLive = false
    local saved = SavedBank()
    if not saved then return end
    FromSaved(bankEntries, saved, not atBank and viewKey or nil)
end

---------------------------------------------------------------------------
-- Your bags are saved too (BagsQoLDB.inv["Name-Realm"].bagsCopy, and your gold), so your other
-- characters can look at them. Saved when you log in and out, and while the bags window is open.
---------------------------------------------------------------------------
local function SaveBagsCopy(force)
    local realm = ns.Realm and ns.Realm() or ""
    local name = UnitName("player")
    if realm == "" or not name then return end
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.inv = BagsQoLDB.inv or {}
    local key = BankKey()
    local me = BagsQoLDB.inv[key] or {}
    BagsQoLDB.inv[key] = me
    if not force and me.bagsCopy and time() - (me.bagsCopy.t or 0) < 30 then return end
    me.name, me.realm, me.class = name, realm, select(2, UnitClass("player"))
    local bags, slots = {}, {}
    for _, bag in ipairs(BAG_IDS) do
        local size = NumSlots(bag)
        if size > 0 then
            local special = bag > 0 and BagFamily(bag) ~= 0
            bags[#bags + 1] = { id = bag, size = size, name = special and BagName(bag) or nil,
                family = special and BagFamily(bag) or nil }
            for slot = 1, size do
                local info = SlotInfo(bag, slot)
                if info and info.itemID then
                    local isQuest, questID = QuestInfo(bag, slot)
                    slots[#slots + 1] = { bag = bag, slot = slot, id = info.itemID, link = info.hyperlink,
                        count = info.stackCount, icon = info.iconFileID, q = info.quality,
                        bound = info.isBound or nil, loot = info.hasLoot or nil, novalue = info.hasNoValue or nil,
                        quest = (isQuest or questID) and true or nil }
                end
            end
        end
    end
    if #bags == 0 then return end -- (bags not loaded yet)
    local keys = {}
    ns.ReadKeyring(keys)
    if #keys > 0 then
        bags[#bags + 1] = { id = ns.KEYRING, size = NumSlots(ns.KEYRING), name = keys[1].bagName, keyring = true }
        for _, e in ipairs(keys) do
            local info = e.info
            if info then
                slots[#slots + 1] = { bag = e.bag, slot = e.slot, id = info.itemID, link = info.hyperlink,
                    count = info.stackCount, icon = info.iconFileID, q = info.quality, bound = info.isBound or nil }
            end
        end
    end
    me.bagsCopy = { t = time(), bags = bags, slots = slots }
    -- the counts for the tooltips of your other characters go with it
    me.bags, me.t = {}, time()
    for _, s in ipairs(slots) do me.bags[s.id] = (me.bags[s.id] or 0) + (s.count or 1) end
    -- how your other characters judge these items: your level and gear, and the labels you chose
    ns.SaveWorn(me)
    me.manual = db.manual
    me.money = GetMoney()
    me.reals = ns.Reals() or me.reals
end
ns.SaveBagsCopy = SaveBagsCopy

-- the other character's bags, rebuilt from its saved copy
local altEntries = {}
local function BuildAltEntries()
    wipe(altEntries)
    local c = viewKey and BagsQoLDB and BagsQoLDB.inv and BagsQoLDB.inv[viewKey]
    if c and c.bagsCopy then FromSaved(altEntries, c.bagsCopy, viewKey) end
end

---------------------------------------------------------------------------
-- Make Room: when the bags are almost full, the cheapest items in Sell are numbered 1, 2, 3
-- (the same items Sell all would sell: never Keep, Quest, Auction or Disenchant, never blue
-- or better unless you marked it Sell yourself), after the quest items whose quests are all over
-- and that nobody pays for
---------------------------------------------------------------------------
local function RoomList()
    local list = {}
    for _, e in ipairs(entries) do
        local info = e.info
        if info and not e.special and not info.isLocked then
            if e.canDestroy then
                list[#list + 1] = e -- (worth nothing: first)
            elseif e.verdict == "S" and not e.unsure and not info.hasNoValue then
                local q = info.quality or 1
                if q <= 2 or e.manual then list[#list + 1] = e end
            end
        end
    end
    table.sort(list, function(a, b)
        local va, vb = a.value or 0, b.value or 0
        if va ~= vb then return va < vb end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
    end)
    return list
end

-- free slots in the normal bags (special bags like the Soul Pouch don't count)
local function BagFree()
    local free = 0
    for _, e in ipairs(entries) do
        if not e.special and not e.info then free = free + 1 end
    end
    return free
end

-- true when Make Room is on and the bags are at or under the limit
local function RoomActive()
    local at = RoomAt()
    return at > 0 and BagFree() <= at
end

local function MarkRoom()
    for _, e in ipairs(entries) do e.roomRank = nil end
    if not RoomActive() then return end
    local list = RoomList()
    for i = 1, math.min(3, #list) do list[i].roomRank = i end
end

local function Scan(force)
    ns.BeginScan(force)
    wipe(entries)
    wipe(pending)
    ReadBags(entries, BAG_IDS, function(bag) return bag > 0 end)
    ns.ReadKeyring(entries)
    -- new items: when you have more of an item than at the last look, its stacks that weren't there
    -- or that grew are new (having more is asked first: splitting a stack makes nothing new)
    local counts, stacks = {}, {}
    for _, e in ipairs(entries) do
        if e.info and e.info.itemID then
            local n = e.info.stackCount or 1
            counts[e.info.itemID] = (counts[e.info.itemID] or 0) + n
            e.stackKey = ns.StackKey(e.bag, e.slot)
            stacks[e.stackKey] = n
        end
    end
    if db.known and db.stacks then -- (the very first look marks nothing)
        for _, e in ipairs(entries) do
            local id = e.stackKey and e.info.itemID
            if id and (db.keysSeen or not e.keyring) and counts[id] > (db.known[id] or 0) and stacks[e.stackKey] > (db.stacks[e.stackKey] or 0) then
                db.newItems[e.stackKey] = true
            end
        end
    end
    for key in pairs(db.newItems) do
        if not stacks[key] then db.newItems[key] = nil end -- gone from the bags
    end
    db.known, db.stacks = counts, stacks
    db.keysSeen = true -- (the first look at the keyring marks nothing as new)
    SaveCounts("bags", counts)
    SaveBagsCopy()
    MarkRoom()
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
local function Matches(e, text)
    if text == "" then return true end
    return e.name and e.name:lower():find(text, 1, true) ~= nil
end

local function SortItems(list)
    table.sort(list, function(a, b)
        if a.quality ~= b.quality then return a.quality > b.quality end
        if a.name ~= b.name then return a.name < b.name end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
    end)
end

-- where a header's title and number end
function ns.TitleEnd(h)
    local n = h.count:GetStringWidth() or 0
    return 26 + (h.label:GetStringWidth() or 0) + (n > 0 and 8 + n or 0)
end

-- the footer's short hint: until you have done it three times, and only where there is room for it
function ns.HintOn(w)
    if BagsQoLDB and (tonumber(BagsQoLDB.dropsDone) or 0) >= 3 then return false end
    local rest = PAD * 2 + 32 + (w.isBank and 16 or 0)
    return (w.f:GetWidth() or 0) >= (w.money:GetStringWidth() or 0) + (w.hint:GetStringWidth() or 0) + rest
end

local function LayoutWindow(w)
    local search, content = w.search, w.content
    local text = (search:GetText() or ""):lower()
    w.searchHint:SetShown(text == "" and not search:HasFocus())
    w.searchClear:SetShown(text ~= "")
    local y = 0
    local usedHeaders = 0
    local zones = {} -- where each label's sections are, to drop an item on them
    w.dropZones = zones
    -- columns from the window width (saved by the corner grip), 10 by default
    local frameW = db[w.wKey] or (10 * SIZE + 9 * GAP + PAD * 2 + SCROLLBAR)
    local viewW = frameW - PAD * 2 - SCROLLBAR
    local cols = math.max(5, math.floor((viewW + GAP) / (SIZE + GAP)))
    local width = cols * SIZE + (cols - 1) * GAP
    local xoff = math.floor((viewW - width) / 2) -- center the grid

    -- buttons placed below are marked; the others are hidden at the end (closed sections).
    -- A button is never hidden and shown again: that would rebuild the tooltip under the mouse.
    local placed = {}

    local STEP = SIZE + GAP
    local ghostCount = 0
    -- the items in a grid: from column "first", "across" in a row, starting at "top". Returns how tall it is.
    local function Grid(list, top, first, across)
        for i, e in ipairs(list) do
            local b
            if e.ghost then
                ghostCount = ghostCount + 1
                b = GetGhost(w, ghostCount)
            else
                b = GetButton(e.bag, e.slot)
            end
            local col = first + (i - 1) % across
            local line = math.floor((i - 1) / across)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", content, "TOPLEFT", xoff + col * STEP, -(top + line * STEP))
            if e.ghost then UpdateGhost(b, e) else UpdateButton(b, e) end
            b:SetAlpha(Matches(e, text) and 1 or 0.25)
            if not b:IsShown() then b:Show() end
            placed[b] = true
        end
        return #list > 0 and math.ceil(#list / across) * STEP + 6 or 0
    end

    -- Sections go down the window in their order. Those with one row of items wait here and share a line while
    -- they fit, with an empty column between them (Options can turn it off); the others take the whole width.
    local waiting = {}
    local function Flush()
        if #waiting == 0 then return end
        local at, tall = 0, 0
        for i, s in ipairs(waiting) do
            local left = xoff + at * STEP
            -- (the last one reaches the right edge, so the lines under the titles end together)
            local wide = i == #waiting and xoff + width - left or s.cols * STEP - GAP
            local h = s.header
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", left, -y)
            h:SetWidth(wide)
            -- how many are new only where there is room: it goes away as you look at them, so it takes no columns
            ns.CountNew(h)
            if ns.TitleEnd(h) + s.money > wide then
                h.tight = true
                ns.CountNew(h)
            end
            local down = SECTION + Grid(s.items, y + SECTION, at, #waiting > 1 and s.cols or cols)
            if s.zone then
                zones[#zones + 1] = { label = s.zone, top = y, bottom = y + down, left = left, width = wide, header = h }
            end
            tall = math.max(tall, down)
            at = at + s.cols + 1
        end
        y = y + tall
        waiting = {}
    end

    -- s: label, color, count (after the title), value (money, on the right), key (to close and open it), list,
    -- tile (what is shown while it's closed), full (always the whole width), tip = function(tooltip),
    -- zone (the label an item gets when you drop it here). Returns its header.
    local function Section(s)
        usedHeaders = usedHeaders + 1
        local h, color = GetHeader(w, usedHeaders), s.color
        local closed = false
        if s.key == "empty" then closed = not db.emptyOpen elseif s.key then closed = db.collapsed[s.key] or false end
        s.header, s.items = h, closed and (s.tile or {}) or s.list or {}
        h.key, h.tipFn, h.items, h.tight = s.key, s.tip, s.list, nil
        h.countText = s.count
        h.toggleH:SetVertexColor(color[1], color[2], color[3], 0.9)
        h.toggleV:SetVertexColor(color[1], color[2], color[3], 0.9)
        h.toggleV:SetShown(closed)
        h.light:SetAlpha(s.key and 1 or 0)
        h.bar:SetVertexColor(color[1], color[2], color[3])
        h.label:SetText(s.label)
        h.label:SetTextColor(color[1], color[2], color[3])
        h.count:SetText(s.count or "")
        h.value:SetText(s.value or "")
        h.value:SetAlpha(1) -- (hidden under "Drop here")
        h.rule:SetVertexColor(color[1], color[2], color[3], 0.25)
        h:Show()
        -- the columns it needs: for its items, and for its title (which starts at 26). The same closed or open,
        -- so a title you click stays under the mouse.
        local value = h.value:GetStringWidth() or 0
        s.money = value > 0 and value + 10 or 0
        local across = closed and s.tile and #s.tile or s.list and #s.list or 0
        s.cols = math.max(across, math.ceil((ns.TitleEnd(h) + s.money + GAP) / STEP))
        local small = not (db.noBeside or s.full) and across > 0 and s.cols <= cols
        local used = 0
        for _, o in ipairs(waiting) do used = used + o.cols + 1 end
        if not small or used + s.cols > cols then Flush() end
        waiting[#waiting + 1] = s
        if not small then Flush() end
        return h
    end

    local dHeader -- the Disenchant section's header (bags window): the Disenchant next button sits on it
    local shown = w.isBank and bankEntries or (viewKey and altEntries or entries)
    if w.emptyNote then
        local note
        if #shown == 0 and w.isBank then
            if bankLive then
                note = "Your bank has no space yet: buy a bag slot with the button below."
            elseif SavedBank() then
                note = "At the last visit this bank had no space yet."
            elseif viewKey and not atBank then
                note = ("%s hasn't visited a banker since Bags QoL was installed."):format(ViewName())
            else
                note = "Visit a banker once with this character:\nfrom then on you can see your bank here, anywhere."
            end
        elseif #shown == 0 and viewKey then
            note = ("%s's bags aren't saved yet:\nlog in with %s once and they will be."):format(ViewName(), ViewName())
        end
        w.emptyNote:SetText(note or "")
        w.emptyNote:SetShown(note ~= nil)
    end

    for _, e in ipairs(shown) do e.freeCount = nil end
    if db.view == "plain" then
        y = Grid(shown, 0, 0, cols)
    else
        local groups, empty, special = {}, {}, {}
        for _, k in ipairs(ns.ORDER) do groups[k] = {} end
        for _, e in ipairs(shown) do
            if e.special then
                special[#special + 1] = e
            elseif not e.info then
                empty[#empty + 1] = e
            else
                local g = groups[e.verdict] or groups.K
                g[#g + 1] = e
            end
        end
        -- before the first scan nearly everything is Keep: say why, at the top (it goes with the first scan)
        if ns.HasPrices and not ns.HasPrices() then
            Section({ label = "Scan the auction house to sort by price", color = { 0.6, 0.6, 0.6 },
                value = cols >= 10 and "Bags QoL: Scan" or "", full = true })
        end
        for _, k in ipairs(ns.ORDER) do
            local list = groups[k]
            if #list > 0 then
                SortItems(list)
                local v = ns.VERDICT[k]
                if k == "K" and not db.keepOneGroup then
                    -- Keep in groups: Gear, Consumables, Materials, Other (Options can turn it off)
                    local byGroup = {}
                    for _, e in ipairs(list) do
                        local g = KeepGroup(e)
                        byGroup[g] = byGroup[g] or {}
                        table.insert(byGroup[g], e)
                    end
                    for _, g in ipairs(KEEP_GROUPS) do
                        local sub = byGroup[g.key]
                        if sub then
                            -- materials: what they are worth, and hovering the title lists them
                            local worth = g.key == "mats" and ns.GoodsWorth(sub) or 0
                            Section({ label = (g.pic or "") .. g.label, color = v.color, count = tostring(#sub),
                                value = worth > 0 and ns.Money(worth) or "", key = "K_" .. g.key, list = sub,
                                -- (dropping an item on Favorites stars it)
                                zone = g.key == "fav" and "F" or k,
                                tip = worth > 0 and function(tt) ns.GoodsSummary(tt, sub, v.color) end
                                    or function(tt) tt:SetText("Keep: " .. g.label:lower(), v.color[1], v.color[2], v.color[3]) end })
                        end
                    end
                else
                    local total = 0
                    for _, e in ipairs(list) do total = total + (e.value or 0) end
                    -- (Disenchant: in materials, hover the title)
                    local money = total > 0 and k ~= "K" and k ~= "Q" and (k == "D" and "~" or "") .. ns.Money(total) or ""
                    local own = k == "D" and not w.isBank -- (room for the Disenchant next button)
                    local h = Section({ label = v.label, color = v.color, count = tostring(#list), value = money, key = k,
                        list = list, zone = k, full = own,
                        -- hover the title: what all of them give together
                        tip = k == "D" and function(tt) ns.DisenchantSummary(tt, list) end or nil })
                    if own then dHeader = h end
                end
            end
        end
        -- every special bag (Soul Pouch, Herb Pouch, Enchanting Bag, Quiver, Ammo Pouch...) gets its own section
        local bySpecial, bagOrder = {}, {}
        for _, e in ipairs(special) do
            local list = bySpecial[e.bag]
            if not list then
                list = {}
                bySpecial[e.bag] = list
                bagOrder[#bagOrder + 1] = e.bag
            end
            list[#list + 1] = e
        end
        for _, bag in ipairs(bagOrder) do
            local list = bySpecial[bag]
            local free = 0
            for _, e in ipairs(list) do if not e.info then free = free + 1 end end
            local note = ("%d free"):format(free)
            if list[1].keyring then
                local n = #list - free
                note = ("%d key%s"):format(n, n == 1 and "" or "s")
            end
            -- a bag for gathered materials: what they are worth, and hovering the title lists them
            local worth = ns.IsGoodsBag(list[1].family or 0) and ns.GoodsWorth(list) or 0
            Section({ label = list[1].bagName or "Special bag", color = { 0.62, 0.66, 0.72 }, count = note,
                value = worth > 0 and ns.Money(worth) or "", key = "bag" .. bag, list = list,
                tip = worth > 0 and function(tt) ns.GoodsSummary(tt, list) end or nil })
        end
        -- the empty slots: one real slot with their number (drop things on it); a click on the title shows them all
        if #empty > 0 then
            empty[1].freeCount = not db.emptyOpen and #empty or nil
            Section({ label = "Empty", color = { 0.55, 0.55, 0.55 }, count = db.emptyOpen and tostring(#empty) or "",
                key = "empty", list = empty, tile = { empty[1] },
                tip = function(tt)
                    tt:SetText(("%d empty slot%s"):format(#empty, #empty == 1 and "" or "s"), 1, 1, 1)
                    tt:AddLine(db.emptyOpen and "Click to show them as one." or "Click to show them all.", 0.8, 0.8, 0.8)
                end })
        end
        Flush()
    end

    for i = usedHeaders + 1, #w.headers do w.headers[i]:Hide() end
    for bag, list in pairs(buttons) do
        if (isBankBag[bag] or false) == w.isBank then
            for _, b in pairs(list) do
                if not placed[b] and b:IsShown() then b:Hide() end
            end
        end
    end
    for i, g in ipairs(w.ghosts) do
        if i > ghostCount and g:IsShown() then g:Hide() end
    end

    -- height: the one you chose with the grip, or just enough for everything (at most 80% of the screen)
    local frameH = db[w.hKey] or math.min(math.max(y, SIZE) + HEADER + FOOTER, math.floor(UIParent:GetHeight() * 0.8))
    w.f:SetSize(frameW, frameH)
    w.PlaceHeader()
    content:SetSize(viewW, math.max(y, 1))
    w.hint:SetShown(ns.HintOn(w) and not w.actionButton:IsShown() and not (w.isBank and bankLive and atBank)
        and not (w.roomButton and w.roomButton:IsShown()) and not (w.buyButton and w.buyButton:IsShown())
        and not (w.backButton and w.backButton:IsShown()))
    if not w.isBank and ns.UpdateReals then ns.UpdateReals() end
    w.UpdateScroll()
    -- (never on another character's bags: the button disenchants your own items)
    if not w.isBank and ns.PlaceDisenchant then ns.PlaceDisenchant((not viewKey) and dHeader or nil) end
    ns.PlaceDrops(w)
end
ns.LayoutWindow = LayoutWindow

---------------------------------------------------------------------------
-- Drag an item onto a section to change its label. While you hold an item of this window, the
-- sections with another label light up, and the footer shows all five labels (so also the ones
-- with no section now, scrolled away, or in the plain bag order). The item stays in its slot.
-- Its own section, the empty slots and the special bags work as always (stacking, moving).
---------------------------------------------------------------------------
do
    local held -- { bag, slot, id } of the item on the cursor, when it comes from your bags or bank
    -- "F": the Favorites, a place to drop on like the five labels (a star in the footer: little room there)
    local FAV = { label = "Favorites", color = ns.VERDICT.K.color }
    local function V(label) return label == "F" and FAV or ns.VERDICT[label] end
    local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:14|t"

    -- the entry of the held item, when this window shows it
    local function HeldEntry(w)
        if not held or (isBankBag[held.bag] or false) ~= w.isBank or held.bag == ns.KEYRING then return nil end
        if w.isBank then
            if not bankLive then return nil end
        elseif viewKey then
            return nil
        end
        local b = buttons[held.bag] and buttons[held.bag][held.slot]
        local e = b and b.zEntry
        if e and e.info and e.info.itemID == held.id then return e end
    end

    -- why an item can't have a label (nil: it can)
    local function Refused(e, label)
        local info = e.info
        local _, _, quality, _, _, _, _, _, equipLoc, _, price, classID, _, bindType = ns.GetInfo(info.hyperlink or info.itemID)
        if label == "D" then
            quality, classID = quality or info.quality or 1, classID or e.classID
            if (classID ~= 2 and classID ~= 4) or e.notWorn or quality < 2 or quality > 4
                or equipLoc == "INVTYPE_BODY" or equipLoc == "INVTYPE_TABARD" then
                return "can't be disenchanted"
            end
            if ns.NoDisenchant(info.itemID) then return "can't be disenchanted" end
        elseif label == "A" then
            if info.isBound or bindType == 1 or bindType == 4 then return "soulbound" end
        elseif label == "S" then
            if info.hasNoValue or price == 0 then return "no vendor price" end
        end
    end

    local function Paint(z, over)
        local c = z.why and { 0.5, 0.5, 0.5 } or V(z.label).color
        local on = over and not z.why
        z.fill:SetColorTexture(c[1] * 0.5, c[2] * 0.5, c[3] * 0.5, on and 0.65 or z.base)
        for _, t in ipairs(z.edges) do t:SetColorTexture(c[1], c[2], c[3], on and 1 or 0.6) end
        z.text:SetTextColor(c[1], c[2], c[3])
    end

    local function Drop(z)
        local e = HeldEntry(z.w)
        if not e then return end
        local id, link, label, why = e.info.itemID, e.info.hyperlink or e.name, z.label, z.why
        ClearCursor() -- (the item goes back to its slot)
        if why then
            print(("|cffd4a84bBags QoL|r: %s can't go to %s: %s."):format(link, V(label).label, why))
            return
        end
        BagsQoLDB.dropsDone = math.min(3, (tonumber(BagsQoLDB.dropsDone) or 0) + 1) -- (you know how: the hint goes away)
        if label == "F" then
            if not ns.IsFavorite(id) then ns.SetFavorite(id, true) end
        elseif label == "K" and ns.IsFavorite(id) then
            print(("|cffd4a84bBags QoL|r: %s is a favorite: it's always Keep already (Alt+click removes the star)."):format(link))
        else
            ns.SetManual(id, label)
        end
    end

    local function NewZone(w, parent, level)
        local z = CreateFrame("Button", nil, parent)
        z.w = w
        z:SetFrameLevel(parent:GetFrameLevel() + level)
        z.fill = z:CreateTexture(nil, "BACKGROUND")
        z.fill:SetAllPoints()
        z.edges = {}
        for i, p in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
            { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
            local t = z:CreateTexture(nil, "BORDER")
            t:SetPoint(p[1])
            t:SetPoint(p[2])
            ns.Rule(t, i > 2)
            z.edges[i] = t
        end
        z.text = z:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        z:SetScript("OnEnter", function(self) Paint(self, true) end)
        z:SetScript("OnLeave", function(self) Paint(self) end)
        z:SetScript("OnReceiveDrag", Drop)
        z:SetScript("OnClick", Drop)
        return z
    end

    local function NewBar(w)
        local bar = CreateFrame("Frame", nil, w.f)
        bar:SetPoint("BOTTOMLEFT", 1, 1)
        bar:SetPoint("BOTTOMRIGHT", -1, 1)
        bar:SetHeight(FOOTER - 2)
        bar:SetFrameLevel(w.f:GetFrameLevel() + 60)
        bar:EnableMouse(true)
        local bg = bar:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.04, 0.04, 1)
        bar.zones = {}
        local labels = { "F" }
        for _, l in ipairs(ns.ORDER) do labels[#labels + 1] = l end
        for i, label in ipairs(labels) do
            local z = NewZone(w, bar, 2)
            z.label, z.base = label, 0.35
            z.text:SetPoint("CENTER")
            bar.zones[i] = z
        end
        return bar
    end

    function ns.PlaceDrops(w)
        local e = HeldEntry(w)
        w.drops = w.drops or {}
        local used = 0
        if e then
            local why = {}
            for _, label in ipairs(ns.ORDER) do why[label] = Refused(e, label) end
            for _, place in ipairs(w.dropZones or {}) do
                -- (one in a special bag is shown in no section; a favorite is already Keep: no Keep section for it)
                if (place.label ~= (e.fav and "F" or e.verdict) and not (e.fav and place.label == "K")) or e.special then
                    used = used + 1
                    local z = w.drops[used]
                    if not z then
                        z = NewZone(w, w.content, 50)
                        w.drops[used] = z
                    end
                    z.label, z.why = place.label, why[place.label]
                    z.text:SetText(z.why or "Drop here")
                    place.header.value:SetAlpha(0)
                    -- on the right of the title; in a narrow section there is no room there: over its items
                    z.text:SetWidth(0)
                    local narrow = ns.TitleEnd(place.header) + (z.text:GetStringWidth() or 0) + 12 > place.width
                    if narrow and place.bottom - place.top <= SECTION then z.text:SetText("") end -- (closed: only its colour)
                    z.base = narrow and 0.6 or 0.3
                    z.text:ClearAllPoints()
                    if narrow then
                        z.text:SetWidth(place.width)
                        z.text:SetPoint("CENTER", 0, -SECTION / 2)
                    else
                        z.text:SetPoint("TOPRIGHT", -4, -5)
                    end
                    z:ClearAllPoints()
                    z:SetPoint("TOPLEFT", w.content, "TOPLEFT", place.left - 2, -place.top + 1)
                    z:SetSize(place.width + 4, math.max(SECTION - 2, place.bottom - place.top - 4))
                    z:Show()
                    Paint(z, z:IsMouseOver())
                end
            end
            local bar = w.dropBar or NewBar(w)
            w.dropBar = bar
            -- (the star needs little room: the names share the rest)
            local STARS = 34
            local each = (w.f:GetWidth() - 2 - 8 - STARS - 4 * (#bar.zones - 1)) / (#bar.zones - 1)
            for i, z in ipairs(bar.zones) do
                z.why = why[z.label]
                z:ClearAllPoints()
                z:SetPoint("LEFT", i == 1 and 4 or 4 + STARS + 4 + (i - 2) * (each + 4), 0)
                z:SetSize(i == 1 and STARS or each, FOOTER - 10)
                z.text:SetText(z.label == "F" and STAR or ns.VERDICT[z.label].label)
                Paint(z, z:IsMouseOver())
            end
            bar:Show()
        else
            if w.dropBar then w.dropBar:Hide() end
            for _, h in ipairs(w.headers) do h.value:SetAlpha(1) end
        end
        for i = used + 1, #w.drops do w.drops[i]:Hide() end
    end

    local function Look()
        local old = held
        held = nil
        local kind, id = GetCursorInfo()
        -- (not while Make room asks before destroying the item it lifted)
        if kind == "item" and not (StaticPopup_Visible and StaticPopup_Visible("BAGSQOL_DESTROY"))
            and C_Cursor and C_Cursor.GetCursorItem then
            local loc = C_Cursor.GetCursorItem()
            if loc and loc.IsBagAndSlot and loc:IsBagAndSlot() then
                local bag, slot = loc:GetBagAndSlot()
                held = { bag = bag, slot = slot, id = id }
            end
        end
        if not (held or old) then return end
        for _, w in ipairs({ bagWin, bankWin }) do ns.PlaceDrops(w) end
    end

    local watch = CreateFrame("Frame")
    watch:RegisterEvent("CURSOR_CHANGED")
    -- (a moment later: the click or the question that goes with it is over)
    watch:SetScript("OnEvent", function() C_Timer.After(0, Look) end)
end

local function Layout()
    if bagWin.f:IsShown() then LayoutWindow(bagWin) end
    if bankWin.f:IsShown() then LayoutWindow(bankWin) end
end
ns.Layout = Layout

---------------------------------------------------------------------------
-- Footers: money, free slots, Sell all (bags), Buy bank tab (bank)
---------------------------------------------------------------------------
local atMerchant = false

local function SellList()
    local list, total = {}, 0
    for _, e in ipairs(entries) do
        if e.info and not e.special and e.verdict == "S" and not e.unsure and not e.info.isLocked and not e.info.hasNoValue then
            local q = e.info.quality or 1
            if q <= 2 or e.manual then
                list[#list + 1] = e
                total = total + (e.value or 0)
            end
        end
    end
    return list, total
end

local function Ago(t)
    local s = math.max(0, time() - (t or 0))
    if s < 3600 then return ("%d min ago"):format(math.max(1, math.floor(s / 60))) end
    if s < 86400 then return ("%dh ago"):format(math.floor(s / 3600)) end
    local days = math.floor(s / 86400)
    return days == 1 and "1 day ago" or ("%d days ago"):format(days)
end

-- what can be bought at the banker now: a bank tab (this client) or a bank bag slot (older ones)
local function BankPurchase()
    if not (atBank and bankLive) then return nil end
    if USES_TABS and C_Bank and C_Bank.CanPurchaseBankTab and BANK_TYPE then
        local ok, can = pcall(C_Bank.CanPurchaseBankTab, BANK_TYPE)
        if ok and can then
            local data = C_Bank.FetchNextPurchasableBankTabData and C_Bank.FetchNextPurchasableBankTabData(BANK_TYPE)
            return "tab", data and data.tabCost
        end
    end
    if GetNumBankSlots and GetBankSlotCost then
        local num, full = GetNumBankSlots()
        if num and not full then return "slot", GetBankSlotCost(num) end
    end
    return nil
end

local function FreeCount(list)
    local free, total = 0, 0
    for _, e in ipairs(list) do
        if not e.special then
            total = total + 1
            if not e.info then free = free + 1 end
        end
    end
    return free, total
end

---------------------------------------------------------------------------
-- Make room: destroys the item numbered 1, one per click, always after a question
---------------------------------------------------------------------------
local PickupSlot = (C and C.PickupContainerItem) or _G.PickupContainerItem

local roomButton = FlatButton(f, "Make room", 90)
roomButton:SetPoint("BOTTOMRIGHT", -PAD, 8)
roomButton.text:SetTextColor(1, 0.6, 0.25)
roomButton:Hide()
bagWin.roomButton = roomButton

StaticPopupDialogs["BAGSQOL_DESTROY"] = {
    text = "%s",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, data)
        -- only the very item we picked up: same link on the cursor, its slot still lifted (locked)
        -- with the same stack. Anything else (swapped, put down, another copy): nothing is destroyed.
        local kind, id, link = GetCursorInfo()
        local s = data and SlotInfo(data.bag, data.slot)
        if kind == "item" and id == data.id and link == data.link and s and s.itemID == data.id
            and s.isLocked and (s.stackCount or 1) == data.count then
            DeleteCursorItem()
        else
            ClearCursor()
        end
    end,
    OnCancel = function() ClearCursor() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

roomButton:SetScript("OnClick", function()
    -- one question at a time (a second click would drop the item the first one picked up)
    if StaticPopup_Visible and StaticPopup_Visible("BAGSQOL_DESTROY") then return end
    local e = RoomList()[1]
    if not (e and PickupSlot) then return end
    local cur = SlotInfo(e.bag, e.slot)
    if not (cur and cur.itemID == e.info.itemID and not cur.isLocked
        and (not e.stackKey or ns.StackKey(e.bag, e.slot) == e.stackKey)) then
        if ns.Refresh then ns.Refresh() end -- the bags changed: look again
        return
    end
    ClearCursor()
    PickupSlot(e.bag, e.slot)
    local kind, id = GetCursorInfo()
    if kind ~= "item" or id ~= e.info.itemID then ClearCursor() return end
    local n = cur.stackCount or 1
    local why = e.canDestroy and "its quests are over for you" or ("worth " .. ns.Money(e.value or 0))
    local text = ("Destroy %s%s (%s)?\nYou can't undo this."):format(cur.hyperlink or e.name or "?",
        n > 1 and (" x" .. n) or "", why)
    StaticPopup_Show("BAGSQOL_DESTROY", text, nil,
        { id = e.info.itemID, bag = e.bag, slot = e.slot, link = cur.hyperlink, count = n })
end)

---------------------------------------------------------------------------
-- Buy back: what Bags QoL sold can be bought back. Buying back one item from the merchant's
-- Buyback tab makes it Keep for good; the Buy back button undoes the whole last sale.
---------------------------------------------------------------------------
local soldByUs = {}  -- itemID -> true: sold by Bags QoL this session
local lastBatch = {} -- itemID -> how many: the last Sell all or auto-sell
local undoing = false

local function LinkID(link)
    return link and tonumber(link:match("item:(%d+)"))
end

-- the Buyback tab's slots that hold the last sale (newest first)
local function BuybackMatches()
    local out, want = {}, {}
    if not (GetNumBuybackItems and GetBuybackItemLink) then return out end
    for id, n in pairs(lastBatch) do want[id] = n end
    for i = GetNumBuybackItems(), 1, -1 do
        local id = LinkID(GetBuybackItemLink(i))
        if id and (want[id] or 0) > 0 then
            want[id] = want[id] - 1
            out[#out + 1] = i
        end
    end
    return out
end

local buyButton = FlatButton(f, "Buy back", 90)
buyButton:Hide()
bagWin.buyButton = buyButton

-- one item every step, and only after the game has taken the previous one off the Buyback tab
-- (otherwise the slot numbers would point at the wrong items)
local function BuybackBatch()
    if not atMerchant or undoing then return end
    undoing = true
    local bought, pendingId, waitFor, tries = 0, nil, nil, 0
    local function Stop(text)
        undoing = false
        print("|cffd4a84bBags QoL|r: " .. text)
        if ns.Refresh then ns.Refresh() end
    end
    local function Step()
        if not atMerchant then undoing = false return end
        if waitFor then
            if GetNumBuybackItems() > waitFor then
                if tries < 15 then
                    tries = tries + 1
                    C_Timer.After(0.2, Step)
                    return
                end
                -- the game didn't take it (bags full, not enough money, lag): stop, never guess
                return Stop(("buy back stopped after %d item%s (bags full or not enough money?)."):format(
                    bought, bought == 1 and "" or "s"))
            end
            -- the previous one really came back: count it now
            bought = bought + 1
            if pendingId and lastBatch[pendingId] then
                lastBatch[pendingId] = lastBatch[pendingId] - 1
                if lastBatch[pendingId] <= 0 then lastBatch[pendingId] = nil end
            end
            pendingId, waitFor, tries = nil, nil, 0
        end
        local i = BuybackMatches()[1]
        if not i then
            wipe(lastBatch)
            return Stop(("bought back %d item%s."):format(bought, bought == 1 and "" or "s"))
        end
        pendingId = LinkID(GetBuybackItemLink(i))
        waitFor = GetNumBuybackItems() - 1
        BuybackItem(i)
        C_Timer.After(0.3, Step)
    end
    Step()
end

StaticPopupDialogs["BAGSQOL_BUYBACK"] = {
    text = "Buy back %d items for %s?",
    button1 = YES,
    button2 = NO,
    OnAccept = BuybackBatch,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

buyButton:SetScript("OnClick", function()
    local list = BuybackMatches()
    if #list == 0 or not GetBuybackItemInfo then return end
    local cost = 0
    for _, i in ipairs(list) do cost = cost + (select(3, GetBuybackItemInfo(i)) or 0) end
    StaticPopup_Show("BAGSQOL_BUYBACK", #list, ns.Money(cost))
end)

-- what the Buyback tab held just before a click (the hook runs after it)
local buySnap = {}
local function SnapBuyback()
    wipe(buySnap)
    if not (GetNumBuybackItems and GetBuybackItemLink) then return end
    for i = 1, GetNumBuybackItems() do buySnap[i] = GetBuybackItemLink(i) end
end

if BuybackItem then
    hooksecurefunc("BuybackItem", function(i)
        if undoing then return end
        local link = buySnap[i] or (GetBuybackItemLink and GetBuybackItemLink(i))
        local id = LinkID(link)
        if not id then return end
        -- only once it is really back in your bags: the game may refuse (bags full, not enough money)
        local Count = (C_Item and C_Item.GetItemCount) or GetItemCount
        local before, tries = Count(id) or 0, 0
        local function Check()
            if (Count(id) or 0) <= before then
                tries = tries + 1
                if tries < 15 then C_Timer.After(0.2, Check) end
                return
            end
            -- bought back by hand: it no longer belongs to the last sale that Buy back would undo
            if lastBatch[id] then
                lastBatch[id] = lastBatch[id] - 1
                if lastBatch[id] <= 0 then lastBatch[id] = nil end
            end
            if soldByUs[id] and db then
                soldByUs[id] = nil
                db.manual[id] = "K"
                print(("|cffd4a84bBags QoL|r: you bought back %s: it's now always Keep (Alt+click: automatic again)."):format(link))
            end
            if ns.Refresh then ns.Refresh() end
        end
        C_Timer.After(0.2, Check)
    end)
end

-- called when Bags QoL sells a slot
local function NoteSold(itemID)
    if not itemID then return end
    soldByUs[itemID] = true
    lastBatch[itemID] = (lastBatch[itemID] or 0) + 1
end

---------------------------------------------------------------------------
-- Your other characters: click the name under the title to pick one. Both windows then show its
-- bags and bank as they were saved (read-only); Back returns to yours.
---------------------------------------------------------------------------
local ARROW = " |TInterface\\Buttons\\Arrow-Down-Up:12:12:0:-2|t"

-- every character Bags QoL has seen: you first, then the others by name
local function CharList()
    local out, mine = {}, BankKey()
    for key, c in pairs(BagsQoLDB and BagsQoLDB.inv or {}) do
        if type(c) == "table" and c.name then
            out[#out + 1] = { key = key, name = c.name, realm = c.realm, class = c.class, me = key == mine,
                saved = c.bagsCopy and c.bagsCopy.t }
        end
    end
    table.sort(out, function(a, b)
        if a.me ~= b.me then return a.me end
        return a.name < b.name
    end)
    return out
end

-- a character you deleted or renamed: its bags, bank, gold and professions no longer count
StaticPopupDialogs["BAGSQOL_FORGET"] = {
    text = "Forget %s?\nIts saved bags, bank, gold and professions are removed from Bags QoL. If you still play it, log in with it to save them again.",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, key)
        if not key or key == BankKey() or not BagsQoLDB then return end
        for _, where in ipairs({ "inv", "banks", "chars" }) do
            if BagsQoLDB[where] then BagsQoLDB[where][key] = nil end
        end
        ns.ForgetContext()
        if viewKey == key and ns.SetView then ns.SetView(nil) end
        if ns.Refresh then ns.Refresh(true) end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local charButton = CreateFrame("Button", nil, f)
charButton:SetPoint("TOPLEFT", bagWin.subtitle, "TOPLEFT", -2, 2)
charButton:SetSize(120, 16)

local charMenu = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate")
charMenu:SetFrameStrata("DIALOG")
ns.PaintPanel(charMenu, true)
charMenu:SetPoint("TOPLEFT", bagWin.subtitle, "BOTTOMLEFT", -4, -4)
charMenu:Hide()
charMenu:EnableMouse(true) -- clicks between the rows don't reach the items underneath
charMenu.rows = {}

local function OpenCharMenu()
    local list = CharList()
    local myRealm = ns.Realm and ns.Realm() or ""
    local ROW_H, PADM = 20, 5
    local widest = 0
    for i, c in ipairs(list) do
        local row = charMenu.rows[i]
        if not row then
            -- plain menu rows: no button border, text on the left, a soft highlight under the mouse
            row = FlatButton(charMenu, "", 100)
            row:SetHeight(ROW_H)
            row:SetBackdropBorderColor(0, 0, 0, 0)
            row.plain = true
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", 8, 0)
            row:SetPoint("TOPLEFT", PADM, -PADM - (i - 1) * ROW_H)
            row:SetPoint("RIGHT", charMenu, "RIGHT", -PADM, 0)
            row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            row:SetScript("OnClick", function(self, button)
                if button == "RightButton" then
                    if not self.zKey then return end -- (not the one you are playing)
                    charMenu:Hide()
                    StaticPopup_Show("BAGSQOL_FORGET", self.zName, nil, self.zKey)
                    return
                end
                charMenu:Hide()
                if ns.SetView then ns.SetView(self.zKey) end
            end)
            charMenu.rows[i] = row
        end
        local name = c.name
        if c.realm and c.realm ~= myRealm then name = name .. " " .. c.realm end -- (the surname)
        if c.me then name = name .. " (you)" end
        local cc = c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
        row.text:SetText(name)
        row.zKey = (not c.me) and c.key or nil
        row.zName = name
        row.tip = c.me and "Back to your own bags."
            or (c.saved and ("Bags saved " .. Ago(c.saved) .. ". Read-only.")
            or "Bags not saved yet: log in with this character once.") .. " Right-click: forget it (a character you deleted)."
        SetActive(row, (viewKey == c.key) or (c.me and not viewKey))
        -- (after SetActive, which sets its own text colour): the class colour
        if cc then row.text:SetTextColor(cc.r, cc.g, cc.b) else row.text:SetTextColor(0.9, 0.9, 0.9) end
        if not row.active then row:SetBackdropColor(0, 0, 0, 0) end -- (only the shown character is lit)
        widest = math.max(widest, row.text:GetStringWidth() or 0)
        row:Show()
    end
    for i = #list + 1, #charMenu.rows do charMenu.rows[i]:Hide() end
    -- as wide as the longest name, with the same margin on every side (bottom border included)
    charMenu:SetSize(math.max(120, math.ceil(widest) + 16 + PADM * 2), #list * ROW_H + PADM * 2)
    charMenu:SetFrameLevel(f:GetFrameLevel() + 50)
    charMenu:Show()
end

charButton:SetScript("OnClick", function()
    if charMenu:IsShown() then charMenu:Hide() else OpenCharMenu() end
    PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
end)
charButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:SetText("Your characters", 1, 1, 1)
    GameTooltip:AddLine("Click to see the bags and bank of your other characters.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end)
charButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

local backButton = FlatButton(f, "Back", 70)
backButton:SetPoint("BOTTOMRIGHT", -PAD, 8)
backButton:Hide()
backButton:SetScript("OnClick", function() if ns.SetView then ns.SetView(nil) end end)
bagWin.backButton = backButton

-- Tarnished Undermine Reals, bottom right: the currency of the level 55+ dungeons. Shown once you have some,
-- or from level 55. How many you can hold comes from the game.
ns.REAL = 3469
function ns.Reals() -- how many you have, the most you can hold (nil: no limit known), icon, name; nil if unknown
    local get = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo
    local ok, info = pcall(get or error, ns.REAL)
    if not ok or type(info) ~= "table" then return nil end
    local n, cap = info.quantity, info.maxQuantity
    if issecretvalue and (issecretvalue(n) or issecretvalue(cap)) then return nil end
    if type(n) ~= "number" then return nil end
    if info.useTotalEarnedForMaxQty then cap = nil end -- (a limit on what you earn, not on what you hold)
    return n, (type(cap) == "number" and cap > 0) and cap or nil, info.iconFileID, info.name
end

local reals = CreateFrame("Frame", nil, f)
bagWin.reals = reals
reals:SetSize(40, 16)
reals:SetPoint("BOTTOMRIGHT", -PAD, 9)
reals:EnableMouse(true)
reals.text = reals:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
reals.text:SetPoint("LEFT")
reals:Hide()
reals:SetScript("OnEnter", function(self)
    local _, _, _, name = ns.Reals()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(name or "Tarnished Undermine Real", 1, 1, 1)
    if self.count then
        GameTooltip:AddDoubleLine(viewKey and ViewName() or "You have",
            self.cap and ("%d / %d"):format(self.count, self.cap) or tostring(self.count), 1, 0.82, 0, 1, 1, 1)
        if self.cap and self.count >= self.cap then
            GameTooltip:AddLine("You can't hold more: spend some first.", 1, 0.6, 0.2, true)
        end
    end
    GameTooltip:AddLine("Most dungeon bosses of level 55 and up drop them, once a day each.", 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("Buys level 60 belts, cloaks, rings, trinkets and relics from Pix Xizzix in Booty Bay.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end)
reals:SetScript("OnLeave", function() GameTooltip:Hide() end)

function ns.UpdateReals()
    local w = bagWin
    local n, cap, icon = ns.Reals()
    local show
    if viewKey then
        local c = BagsQoLDB and BagsQoLDB.inv and BagsQoLDB.inv[viewKey]
        n = c and c.reals
        show = (n or 0) > 0
    else
        show = n and (n > 0 or (UnitLevel("player") or 0) >= 55)
    end
    w.hint:ClearAllPoints()
    w.hint:SetPoint("BOTTOMRIGHT", -PAD, 12)
    if not show then reals:Hide() return end
    reals.count, reals.cap = n, cap
    local full = cap and n >= cap
    reals.text:SetText(("|T%s:14:14:0:0:64:64:5:59:5:59|t %s%d%s"):format(tostring(icon or "Interface\\Icons\\INV_Misc_Coin_16"),
        full and "|cffff9933" or "", n, full and "|r" or ""))
    local width = reals.text:GetStringWidth() or 40
    reals:SetWidth(width)
    -- in the corner, or left of the buttons when there are some; the hint goes left of the Reals.
    -- When there isn't room up to the gold: buttons win over the Reals, the Reals over the hint
    local room = f:GetWidth() - (PAD + 16) - (w.money:GetStringWidth() or 0) - 10 - width - PAD - 6
    local used = 0
    for _, b in ipairs({ w.actionButton, buyButton, roomButton, backButton }) do
        if b:IsShown() then used = used + b:GetWidth() + 4 end
    end
    reals:SetShown(used <= room)
    if not reals:IsShown() then return end
    reals:ClearAllPoints()
    reals:SetPoint("BOTTOMRIGHT", -(PAD + used + (used > 0 and 4 or 0)), 9)
    w.hint:ClearAllPoints()
    w.hint:SetPoint("BOTTOMRIGHT", -(PAD + width + 12), 12)
    if w.hint:IsShown() and (w.hint:GetStringWidth() or 0) + 12 > room then w.hint:Hide() end
end

local function UpdateBagFooter()
    local w = bagWin
    w.UpdateViewButton()
    SetActive(bankButton, bankWin.f:IsShown())
    if viewKey then
        -- another character's bags: only looking, nothing to sell, destroy or sort
        local c = BagsQoLDB and BagsQoLDB.inv and BagsQoLDB.inv[viewKey]
        local copy = c and c.bagsCopy
        -- (when it was saved goes next to the gold: the subtitle stays short, clear of the search box)
        local money = c and c.money and ns.Money(c.money) or ""
        w.money:SetText(copy and (money .. "  |cff999999saved " .. Ago(copy.t) .. "|r") or money)
        -- the clickable part is the name and its arrow only
        w.subtitle:SetText(ViewName() .. ARROW)
        charButton:SetWidth(math.max(40, (w.subtitle:GetStringWidth() or 0) + 4))
        if copy then
            w.SetFree(FreeCount(altEntries))
        else
            w.subtitle:SetText(("%s%s  ·  not saved yet"):format(ViewName(), ARROW))
            w.SetFree(nil)
        end
        charButton:Show()
        if w.sortButton then
            w.sortButton.disabled = true
            w.sortButton:SetAlpha(0.4)
            w.sortButton.tip = "These are another character's bags: only that character can sort them."
        end
        w.actionButton:Hide()
        buyButton:Hide()
        roomButton:Hide()
        backButton.text:SetText("Back to " .. (UnitName("player") or "you"))
        backButton:SetWidth(math.max(70, backButton.text:GetStringWidth() + 20))
        backButton.tip = "Show your own bags again."
        backButton:Show()
        w.hint:Hide()
        ns.UpdateReals()
        return
    end
    backButton:Hide()
    if w.sortButton then
        w.sortButton.disabled = nil
        w.sortButton:SetAlpha(1)
        w.sortButton.tip = "Let the game tidy your bags."
    end
    w.money:SetText(ns.Money(GetMoney()))
    local free, total = FreeCount(entries)
    -- red when full, orange at the Make Room limit
    local at = RoomAt()
    -- the arrow after your name opens the list of your characters (when Bags QoL knows others)
    local others = #CharList() > 1
    -- the clickable part is the name and its arrow only
    w.subtitle:SetText((UnitName("player") or "") .. ARROW)
    charButton:SetWidth(math.max(40, (w.subtitle:GetStringWidth() or 0) + 4))
    charButton:SetShown(others)
    w.subtitle:SetText((UnitName("player") or "") .. (others and ARROW or ""))
    w.SetFree(free, total, (free == 0 and "full") or (at > 0 and free <= at and "low") or nil)
    local list, value = SellList()
    local sell = w.actionButton
    local busy = false
    if atMerchant and #list > 0 then
        sell.text:SetText(("Sell all (%d)"):format(#list))
        sell.tip = ("Sell %d items marked S for %s."):format(#list, ns.Money(value))
        sell:Show()
        busy = true
    else
        sell:Hide()
    end
    -- Buy back: next to Sell all, or in its place
    local back = (atMerchant and not undoing) and #BuybackMatches() or 0
    if back > 0 then
        buyButton:ClearAllPoints()
        if sell:IsShown() then
            buyButton:SetPoint("RIGHT", sell, "LEFT", -4, 0)
        else
            buyButton:SetPoint("BOTTOMRIGHT", -PAD, 8)
        end
        buyButton.text:SetText(("Buy back (%d)"):format(back))
        buyButton.tip = ("Undo the last sale by Bags QoL: buy back those %d item%s. It asks first, with the price."):format(back, back == 1 and "" or "s")
        buyButton:Show()
        busy = true
    else
        buyButton:Hide()
    end
    -- Make room: away from merchants, when the bags are at the limit
    local first = (not atMerchant and RoomActive()) and RoomList()[1]
    if first then
        roomButton.tip = ("Destroy item 1 to free a slot: %s (%s). It asks first."):format(
            first.info.hyperlink or first.name or "?",
            first.canDestroy and "its quests are over for you" or ("worth " .. ns.Money(first.value or 0)))
        roomButton:Show()
        busy = true
    else
        roomButton:Hide()
    end
    w.hint:SetShown(not busy and ns.HintOn(w))
    ns.UpdateReals()
end

---------------------------------------------------------------------------
-- The bank's bag slots: a row under the header (the "Bags" button shows or hides it).
-- At the banker: drag a bag onto a slot (or click with a bag on the cursor) to put it in,
-- click a bag to pick it up (empty it first). Away from the banker: what was there at your last visit.
---------------------------------------------------------------------------
local STRIP = 40
local PickupBag = (C and C.PickupBagFromSlot) or _G.PickupBagFromSlot
local PutInBag = (C and C.PutItemInBag) or _G.PutItemInBag

local stripButton = FlatButton(bankWin.f, "Bags", 46)
stripButton:SetPoint("RIGHT", bankWin.sortButton or bankWin.viewButton, "LEFT", -10, 0)
MakeIconButton(stripButton, "Bank bags", "Interface\\Icons\\INV_Misc_Bag_10")
stripButton.tip = "Show the bags in your bank's bag slots, to swap them for bigger ones."

local stripSlots = {}
local function GetStripSlot(i)
    local s = stripSlots[i]
    if s then return s end
    s = CreateFrame("Button", nil, bankWin.f)
    s:SetSize(32, 32)
    s:SetPoint("TOPLEFT", PAD + (i - 1) * 36, -HEADER + 2)
    s.bg = s:CreateTexture(nil, "BACKGROUND")
    s.bg:SetAllPoints()
    s.bg:SetTexture("Interface\\PaperDoll\\UI-PaperDoll-Slot-Bag")
    s.icon = s:CreateTexture(nil, "ARTWORK")
    s.icon:SetAllPoints()
    s.count = s:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    s.count:SetPoint("BOTTOMRIGHT", -2, 2)
    s:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    s:RegisterForClicks("LeftButtonUp")
    s:RegisterForDrag("LeftButton")
    local function Drop(self)
        if self.inv and bankLive and PutInBag then PutInBag(self.inv) end
    end
    s:SetScript("OnClick", function(self)
        if not (self.inv and bankLive) then
            if self.link then HandleModifiedItemClick(self.link) end
            return
        end
        -- an empty slot that can be bought: buy it
        if not self.link and not CursorHasItem() and self.buyable then
            if BankPurchase() and bankWin.secureBuy and not InCombatLockdown() then
                -- (only the Buy bag slot button can press the game's own Purchase button for you)
                print("|cffd4a84bBags QoL|r: use the Buy bag slot button at the bottom of this window.")
            else
                ns.BuyBankSlot()
            end
            return
        end
        if CursorHasItem() then
            Drop(self)
        elseif IsModifiedClick() and self.link then
            HandleModifiedItemClick(self.link)
        elseif PickupBag then
            PickupBag(self.inv)
        end
    end)
    s:SetScript("OnDragStart", function(self)
        if self.inv and bankLive and PickupBag then PickupBag(self.inv) end
    end)
    s:SetScript("OnReceiveDrag", Drop)
    s:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        if bankLive and self.inv and GetInventoryItemLink("player", self.inv) then
            GameTooltip:SetInventoryItem("player", self.inv)
        elseif self.link then
            GameTooltip:SetHyperlink(self.link)
        elseif self.buyable then
            local _, cost = BankPurchase()
            GameTooltip:SetText(self.locked and "Bag slot not bought yet" or "Empty bag slot", 1, 1, 1)
            GameTooltip:AddLine(("Costs %s. Buy it with the Buy bag slot button at the bottom."):format(cost and ns.Money(cost) or "?"), 0.5, 1, 0.5, true)
            if not self.locked then
                GameTooltip:AddLine("If you already own this slot, drag a bag here instead.", 0.8, 0.8, 0.8, true)
            end
        elseif self.locked then
            GameTooltip:SetText("Bag slot not bought yet", 1, 1, 1)
            GameTooltip:AddLine("Buy it at the banker.", 0.8, 0.8, 0.8, true)
        else
            GameTooltip:SetText("Empty bag slot", 1, 1, 1)
            GameTooltip:AddLine("At the banker, drag a bag here to add it to your bank.", 0.8, 0.8, 0.8, true)
        end
        if bankLive and self.link then
            GameTooltip:AddLine("Click to take this bag out (it must be empty). Drop a bag here to swap.", 0.5, 0.8, 1, true)
        elseif not bankLive then
            GameTooltip:AddLine("At your last visit.", 0.5, 0.5, 0.5)
        end
        GameTooltip:Show()
    end)
    s:SetScript("OnLeave", function() GameTooltip:Hide() end)
    stripSlots[i] = s
    return s
end

local function UpdateBagStrip()
    local w = bankWin
    local list = {}
    if bankLive then
        -- which slots are bought: from the bank tab list (this client) or the number of bought slots (older ones)
        local bought, boughtCount
        if C_Bank and C_Bank.FetchPurchasedBankTabData and BANK_TYPE then
            local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, BANK_TYPE)
            if ok and type(tabs) == "table" then
                bought = {}
                for _, t in ipairs(tabs) do if t.ID then bought[t.ID] = true end end
            end
        end
        if not bought and GetNumBankSlots then boughtCount = GetNumBankSlots() end
        local canBuy = BankPurchase() ~= nil
        local n = 0
        for _, bag in ipairs(BankBags()) do
            local inv = BagInvSlot(bag)
            if inv then
                n = n + 1
                local link = GetInventoryItemLink("player", inv)
                local locked
                if bought then locked = not bought[bag] elseif boughtCount then locked = n > boughtCount end
                list[#list + 1] = { inv = inv, link = link, icon = GetInventoryItemTexture("player", inv),
                    size = NumSlots(bag), locked = locked,
                    -- an empty slot can be bought when the game says one can be bought (and it isn't known to be owned)
                    buyable = canBuy and not link and locked ~= false }
            end
        end
    else
        local saved = SavedBank()
        for _, b in ipairs(saved and saved.bagItems or {}) do
            list[#list + 1] = { link = b.link, icon = b.icon, size = b.size }
        end
    end
    local show = db.bankBagsShown and #list > 0
    stripButton:SetShown(#list > 0)
    SetActive(stripButton, show and true or false)
    for i, s in ipairs(stripSlots) do if i > #list or not show then s:Hide() end end
    if show then
        for i, d in ipairs(list) do
            local s = GetStripSlot(i)
            s.inv, s.link, s.locked, s.buyable = d.inv, d.link, d.locked, d.buyable
            s.icon:SetTexture(d.icon)
            s.icon:SetShown(d.icon ~= nil)
            s.icon:SetDesaturated(not bankLive)
            if d.buyable then
                s.count:SetText("|cff7fff7f+|r") -- can be bought: click it
            else
                s.count:SetText((d.size and d.size > 0) and d.size or "")
            end
            if d.locked or d.buyable then s.bg:SetVertexColor(1, 0.35, 0.35) else s.bg:SetVertexColor(1, 1, 1) end
            s:Show()
        end
    end
    w.SetTopRow(show and STRIP or 0)
end

stripButton:SetScript("OnClick", function()
    db.bankBagsShown = not db.bankBagsShown or nil
    PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
    UpdateBagStrip()
end)

---------------------------------------------------------------------------
-- At the banker: Deposit materials (bags -> bank) and Take to sell (bank -> bags).
-- Items move a few at a time (the server drops moves sent too fast), each only if its slot still
-- holds the same item, and never more than the free slots on the other side.
---------------------------------------------------------------------------
local MOVE_STEP, MOVE_PAUSE = 8, 0.25
local ItemClass = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
local moving = false

local function MoveSlot(e)
    local cur = SlotInfo(e.bag, e.slot)
    if not (cur and e.info and cur.itemID == e.info.itemID and not cur.isLocked) then return false end
    if C and C.UseContainerItem and USES_TABS and BANK_TYPE then
        C.UseContainerItem(e.bag, e.slot, nil, BANK_TYPE)
    else
        UseSlot(e.bag, e.slot)
    end
    return true
end

local function MoveList(list, done)
    if moving or #list == 0 then return end
    moving = true
    local i, moved = 1, 0
    local function Step()
        if not atBank then moving = false return end
        for _ = 1, MOVE_STEP do
            local e = list[i]
            if not e then break end
            -- one failed move must not stop the others (or leave the buttons stuck)
            local ok, did = pcall(MoveSlot, e)
            if ok and did then moved = moved + 1 end
            i = i + 1
        end
        if list[i] then
            C_Timer.After(MOVE_PAUSE, Step)
        else
            moving = false
            done(moved)
        end
    end
    Step()
end

-- materials your professions (or your other characters') use: Keep, trade goods, in normal bags
local function DepositList()
    local list = {}
    for _, e in ipairs(entries) do
        local info = e.info
        if info and not e.special and e.verdict == "K" and not e.fav and not info.isLocked then
            local classID = ItemClass and select(6, ItemClass(info.itemID))
            if classID == 7 then list[#list + 1] = e end
        end
    end
    local free = FreeCount(bankEntries)
    while #list > free do table.remove(list) end
    return list
end

-- what the bank holds to sell: Auction and Sell
local function TakeOutList()
    local list = {}
    for _, e in ipairs(bankEntries) do
        local info = e.info
        if info and not e.ghost and (e.verdict == "A" or e.verdict == "S") and not info.isLocked then
            list[#list + 1] = e
        end
    end
    local free = FreeCount(entries)
    while #list > free do table.remove(list) end
    return list
end

local depositButton = FlatButton(bankWin.f, "Deposit materials", 112)
depositButton:SetPoint("BOTTOMLEFT", PAD, 8)
depositButton:Hide()
depositButton:SetScript("OnClick", function()
    MoveList(DepositList(), function(n)
        print(("|cffd4a84bBags QoL|r: %d material%s put in the bank."):format(n, n == 1 and "" or "s"))
    end)
end)

local takeOutButton = FlatButton(bankWin.f, "Take to sell", 86)
takeOutButton:SetPoint("LEFT", depositButton, "RIGHT", 4, 0)
takeOutButton:Hide()
takeOutButton:SetScript("OnClick", function()
    MoveList(TakeOutList(), function(n)
        print(("|cffd4a84bBags QoL|r: %d item%s to sell taken out of the bank."):format(n, n == 1 and "" or "s"))
    end)
end)

local function UpdateMoveButtons()
    local live = bankLive and atBank
    depositButton:SetShown(live)
    takeOutButton:SetShown(live)
    if not live then return end
    local d, t = #DepositList(), #TakeOutList()
    depositButton.tip = d > 0
        and ("Put in the bank the %d material%s that your professions use (Keep, trade goods)."):format(d, d == 1 and "" or "s")
        or "No materials to put in the bank (or the bank is full)."
    takeOutButton.tip = t > 0
        and ("Take out of the bank the %d item%s marked Auction or Sell, to sell them."):format(t, t == 1 and "" or "s")
        or "Nothing to sell in the bank (or your bags are full)."
    depositButton:SetAlpha(d > 0 and 1 or 0.5)
    takeOutButton:SetAlpha(t > 0 and 1 or 0.5)
end

---------------------------------------------------------------------------
-- Disenchant next: a button on the Disenchant section's header. One click = one item (the game allows no
-- more), the least valuable first. A secure button: it can't change during combat, so it hides then.
---------------------------------------------------------------------------
do
local DISENCHANT_ID = 13262
local deButton = FlatButton(UIParent, "Disenchant next", 104, "SecureActionButtonTemplate")
deButton:RegisterForClicks("AnyUp", "AnyDown")
-- the spell with the item as its target: the game uses the item only while Disenchant waits for one, so a cast
-- that fails (cooldown, another cast going on, a second click) never equips the item, as a macro's /use would
deButton:SetAttribute("type", "spell")
deButton:Hide()

local function KnowsDisenchant()
    if IsPlayerSpell then return IsPlayerSpell(DISENCHANT_ID) end
    return IsSpellKnown and IsSpellKnown(DISENCHANT_ID)
end

local function DisenchantName()
    if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(DISENCHANT_ID) end
    return GetSpellInfo and GetSpellInfo(DISENCHANT_ID)
end

local function NextToDisenchant()
    local best
    for _, e in ipairs(entries) do
        local info = e.info
        -- (never one the game refused, also when you chose Disenchant yourself: it would come back at every click)
        if e.verdict == "D" and info and not info.isLocked and not ns.NoDisenchant(info.itemID) then
            if not best or (e.value or 0) < (best.value or 0) then best = e end
        end
    end
    return best
end

deButton:SetScript("OnEnter", function(self)
    ns.PaintButton(self, true)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if self.zBag then
        GameTooltip:SetBagItem(self.zBag, self.zSlot)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click to disenchant this item.", 0.4, 0.8, 1)
    else
        GameTooltip:SetText("Nothing left to disenchant.", 1, 1, 1)
    end
    GameTooltip:Show()
end)

-- called after each layout of the bags window, with the Disenchant header (or nil)
function ns.PlaceDisenchant(header)
    if InCombatLockdown() then return end
    local e = header and KnowsDisenchant() and NextToDisenchant()
    local name = e and DisenchantName()
    if not (e and name) then
        deButton.zBag, deButton.zSlot, deButton.zItem, deButton.zKey = nil, nil, nil, nil
        deButton:SetAttribute("spell", nil)
        deButton:Hide()
        return
    end
    deButton.zBag, deButton.zSlot, deButton.zItem = e.bag, e.slot, e.info.itemID
    deButton.zKey = e.stackKey -- (the very same stack: another copy may be a version you keep)
    if deButton:GetParent() ~= bagWin.content then deButton:SetParent(bagWin.content) end
    deButton:SetAttribute("type", "spell")
    deButton:SetAttribute("spell", name)
    deButton:SetAttribute("target-bag", e.bag)
    deButton:SetAttribute("target-slot", e.slot)
    deButton:ClearAllPoints()
    -- a secure button can't be anchored to a text (a region), only to a frame: anchor it to the header,
    -- left of its value text
    deButton:SetPoint("RIGHT", header, "RIGHT", -(math.ceil(header.value:GetStringWidth() or 0) + 8), 0)
    deButton:SetFrameLevel(header:GetFrameLevel() + 2)
    -- no room for everything: the number of new ones goes
    if ns.TitleEnd(header) + deButton:GetWidth() + (header.value:GetStringWidth() or 0) + 24 > header:GetWidth() then
        header.tight = true
        ns.CountNew(header)
    end
    deButton:Show()
end

local deEvents = CreateFrame("Frame")
deEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
deEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
-- when the game refuses to disenchant an item, remember it: no more Disenchant label for it
deEvents:RegisterEvent("UI_ERROR_MESSAGE")
local tried, triedAt -- the item of the last click on the button, and when
deButton:HookScript("PreClick", function(self, _, down)
    -- (each click comes twice, pressed and released: only one of them acts, as the game's setting says)
    local onDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") or false
    if (down and true or false) ~= onDown then return end
    local s = self.zBag and SlotInfo(self.zBag, self.zSlot)
    -- the bags changed since the button was placed (sorted, moved): no click on what is there now
    if not InCombatLockdown() and (not s or s.itemID ~= self.zItem
        or (self.zKey and ns.StackKey(self.zBag, self.zSlot) ~= self.zKey)) then
        self:SetAttribute("type", nil)
        tried = nil
        if ns.Refresh then C_Timer.After(0.3, ns.Refresh) end
        return
    end
    tried, triedAt = s and s.itemID, GetTime()
end)
deEvents:SetScript("OnEvent", function(_, event, _, message)
    if event == "UI_ERROR_MESSAGE" then
        if not tried or GetTime() - triedAt > 2 or (issecretvalue and issecretvalue(message)) then return end
        local never = message and message == SPELL_FAILED_CANT_BE_DISENCHANTED
        local lowSkill = message and message == SPELL_FAILED_CANT_BE_DISENCHANTED_SKILL
        if never or lowSkill then
            local id = tried
            tried = nil
            ns.LearnNoDisenchant(id, lowSkill)
            print(("|cffd4a84bBags QoL|r: %s can't be disenchanted%s, I'll remember it."):format(
                select(2, ns.GetInfo(id)) or "this item", lowSkill and " with your skill" or ""))
            if ns.Refresh then ns.Refresh() end
        end
        return
    end
    if event == "PLAYER_REGEN_DISABLED" then
        -- out of the bags window, so the window stays free to open and close during combat
        deButton:Hide()
        deButton:ClearAllPoints()
        deButton:SetParent(UIParent)
    elseif ns.Layout then ns.Layout() end
end)
end -- (do: Lua allows only 200 locals at the top of a file)

local function UpdateBankFooter()
    local w = bankWin
    UpdateBagStrip()
    UpdateMoveButtons()
    w.money:SetText("")
    local free, total = FreeCount(bankEntries)
    local saved = SavedBank()
    if bankLive then
        w.subtitle:SetText(UnitName("player") or "")
    elseif saved then
        w.subtitle:SetText(("%s  ·  seen %s"):format(atBank and UnitName("player") or ViewName(), Ago(saved.t)))
    else
        w.subtitle:SetText(("%s  ·  not seen yet"):format(atBank and UnitName("player") or ViewName()))
    end
    if bankLive or saved then w.SetFree(free, total, free == 0 and "full" or nil) else w.SetFree(nil) end
    w.UpdateViewButton()
    if w.sortButton then
        -- away from the banker the game can't sort the bank: the button stays, greyed, and says why
        local live = bankLive and atBank
        w.sortButton.disabled = not live
        w.sortButton:SetAlpha(live and 1 or 0.4)
        w.sortButton.tip = live and "Let the game tidy your bank."
            or "Sorting works only at the banker. This is your bank as it was at your last visit."
    end
    local what, cost = BankPurchase()
    local buy = w.actionButton
    local sb = what and ns.SecureBuy and ns.SecureBuy()
    if not sb and w.secureBuy and w.secureBuy:IsShown() and not InCombatLockdown() then w.secureBuy:Hide() end
    if sb then
        -- our button presses the game's own Purchase button, and the game asks to confirm
        sb.tip = ("A new bag slot for your bank costs %s. The game asks you to confirm."):format(cost and ns.Money(cost) or "?")
        if not sb:IsShown() and not InCombatLockdown() then sb:Show() end
        buy:Hide()
        w.hint:Hide()
    elseif what then
        buy.zWhat, buy.zCost = what, cost
        buy.text:SetText("Buy bag slot")
        buy.tip = ("A new bag slot for your bank costs %s. Click to open the game's bank window and buy it there (only the game's own window can buy bank space)."):format(cost and ns.Money(cost) or "?")
        buy:Show()
        w.hint:Hide()
    else
        buy:Hide()
        w.hint:SetShown(ns.HintOn(w) and not depositButton:IsShown())
    end
end

local function UpdateFooter()
    if bagWin.f:IsShown() then UpdateBagFooter() end
    if bankWin.f:IsShown() then UpdateBankFooter() end
end

-- look at another character ("Name-Realm"), or at yourself again (nil)
function ns.SetView(key)
    if key == BankKey() then key = nil end
    if key == viewKey then return end
    -- (at the banker only the bags window changes: the bank window stays your own bank, live)
    viewKey = key
    charMenu:Hide()
    BuildAltEntries()
    if bankWin.f:IsShown() then ScanBank() end
    Layout()
    UpdateFooter()
end

-- Buying bank space is allowed only from the game's own bank window: an addon that tries is blocked
-- ("BagsQoL has been blocked from an action only available to the Blizzard UI"). So this brings the
-- game's bank window forward, on top, and you buy there; it goes back out of sight when you leave.
local bankFrameShown = nil -- the game's bank window's layer before we brought it forward
function ns.BuyBankSlot()
    local what = BankPurchase()
    if not what or not BankFrame then return end
    if InCombatLockdown() then
        print("|cffd4a84bBags QoL|r: after the fight, please.")
        return
    end
    ns.HideBlizzardBank(false) -- (defined further down)
    if not bankFrameShown then bankFrameShown = BankFrame:GetFrameStrata() end
    BankFrame:SetFrameStrata("DIALOG")
    BankFrame:Raise()
    print("|cffd4a84bBags QoL|r: buy it in the game's bank window, now open: only the game's own window can buy bank space.")
end

-- leaving the banker: the game's bank window goes back as it was
local function RestoreBlizzardBank()
    if not bankFrameShown or not BankFrame or InCombatLockdown() then return end
    BankFrame:SetFrameStrata(bankFrameShown)
    bankFrameShown = nil
    ns.HideBlizzardBank(not db.blizzBank)
end

bankWin.actionButton:SetScript("OnClick", function() ns.BuyBankSlot() end)

-- Buy bag slot (also on banks with tabs): a secure button that clicks the game's own Purchase button,
-- which stays out of sight with the game's bank window. A click forwarded this way counts as yours,
-- so the game allows the purchase: it shows its own question with the price, and Yes buys the slot.
-- Made the first time it's needed (out of combat), and never given an OnClick of ours.
-- A secure button makes its window "protected" in combat (it could no longer open, close or resize):
-- so, like Disenchant next, it leaves the bank window when a fight starts and comes back after it.
function ns.SecureBuy()
    if InCombatLockdown() then return nil end -- (during a fight the plain button just says "after the fight")
    local sb = bankWin.secureBuy
    if not sb then
        local panel = BankFrame and BankFrame.BankPanel or _G.BankPanel
        local target = (panel and panel.PurchaseButton) or _G.BankFramePurchaseButton
        if not target then return nil end
        sb = FlatButton(bankWin.f, "Buy bag slot", 140, "SecureActionButtonTemplate")
        sb:RegisterForClicks("AnyUp", "AnyDown")
        sb:SetAttribute("type", "click")
        sb:SetAttribute("clickbutton", target)
        sb:Hide()
        bankWin.secureBuy = sb
    end
    -- in the window, where the plain footer button sits (anchored to the window, never to that button)
    if sb:GetParent() ~= bankWin.f then sb:SetParent(bankWin.f) end
    local _, _, _, x, y = bankWin.actionButton:GetPoint(1)
    sb:ClearAllPoints()
    sb:SetPoint("BOTTOMRIGHT", bankWin.f, "BOTTOMRIGHT", x or -10, y or 8)
    return sb
end

bankWin.combatWatch = CreateFrame("Frame")
bankWin.combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
bankWin.combatWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
bankWin.combatWatch:SetScript("OnEvent", function(_, event)
    local sb = bankWin.secureBuy
    if event == "PLAYER_REGEN_DISABLED" then
        if sb then
            sb:Hide()
            sb:ClearAllPoints()
            sb:SetParent(UIParent)
        end
    elseif bankWin.f:IsShown() then
        UpdateBankFooter()
    end
end)

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
local dirty = true
local function AnyShown()
    return bagWin.f:IsShown() or bankWin.f:IsShown() or (ns.overview and ns.overview:IsShown()) or false
end

-- force: also read again prices, professions and alts (otherwise at most every 30 seconds)
local function Refresh(force)
    if not AnyShown() then dirty = true return end
    dirty = false
    Scan(force)
    if viewKey then BuildAltEntries() end
    if bankWin.f:IsShown() or atBank then ScanBank() end
    Layout()
    UpdateFooter()
    if ns.UpdateOverview then ns.UpdateOverview() end
end
ns.Refresh = Refresh

-- Many events in a row make one refresh, at most four times a second
local refreshQueued = false
local function QueueRefresh()
    if not AnyShown() then dirty = true return end
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.25, function()
        refreshQueued = false
        Refresh()
    end)
end

---------------------------------------------------------------------------
-- Overview: a window of its own about your character: what your things are worth, your quest items
-- and what sells over its average price. It only shows: selling and destroying stay in the bags window.
-- Always about you, also while the other windows show another character.
---------------------------------------------------------------------------
do
    local W, PADO, ICON_S, MAX_ICONS, MAX_GOOD = 320, 12, 28, 16, 5
    local GREY, WHITE, GOLD, GREEN = { 0.6, 0.6, 0.6 }, { 0.9, 0.9, 0.9 }, { 1, 0.82, 0.25 }, { 0.35, 0.85, 0.45 }
    local ov
    local heads, rows, icons = {}, {}, {}
    local usedHeads, usedRows, usedIcons, y = 0, 0, 0, 0

    local function Create()
        ov = CreateFrame("Frame", "BagsQoLOverviewFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate")
        ov:Hide()
        ov:SetSize(W, 200)
        ov:SetFrameStrata("HIGH")
        ov:SetToplevel(true)
        ov:SetClampedToScreen(true)
        ov:EnableMouse(true)
        ns.PaintPanel(ov)
        tinsert(UISpecialFrames, "BagsQoLOverviewFrame")
        ns.AddPanel(ov)
        -- opened together with the bags, it closes with them
        f:HookScript("OnShow", function() if ov:IsShown() then ov.zWithBags = true end end)
        hooksecurefunc(f, "Hide", function() if ov.zWithBags then ov:Hide() end end)
        local title = ns.PanelHeader(ov, "Overview", function() ov:Hide() end)
        ov.who = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ov.who:SetPoint("LEFT", title, "RIGHT", 8, -1)
        ov.who:SetTextColor(0.75, 0.75, 0.75)
        ov:SetScript("OnShow", function()
            SetActive(ns.overviewButton, true)
            ov.zWithBags = f:IsShown()
            if dirty then Refresh(true) else ns.UpdateOverview() end
            ns.PanelShown(ov)
        end)
        ov:SetScript("OnHide", function() SetActive(ns.overviewButton, false) end)
        ns.overview = ov
    end

    local function Head(text)
        usedHeads = usedHeads + 1
        local h = heads[usedHeads]
        if not h then
            h = { text = ov:CreateFontString(nil, "OVERLAY", "GameFontNormal"), line = ov:CreateTexture(nil, "ARTWORK") }
            ns.PaintText(h.text, "title")
            h.line:SetTexture("Interface\\Buttons\\WHITE8X8")
            ns.Rule(h.line)
            ns.PaintTexture(h.line, "border", 0.6)
            h.line:SetPoint("LEFT", h.text, "RIGHT", 8, 0)
            h.line:SetPoint("RIGHT", ov, "RIGHT", -PADO, 0)
            heads[usedHeads] = h
        end
        y = y + 8
        h.text:ClearAllPoints()
        h.text:SetPoint("TOPLEFT", PADO, -y)
        h.text:SetText(text)
        h.text:Show() h.line:Show()
        y = y + 20
    end

    -- tip: a function(tooltip) that fills the tooltip shown when you hover the row (or nil); big: a larger text
    local function Row(left, right, lc, rc, indent, height, tip, big)
        usedRows = usedRows + 1
        local r = rows[usedRows]
        if not r then
            r = { left = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"),
                right = ov:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
            r.left:SetJustifyH("LEFT")
            r.left:SetWordWrap(false)
            r.right:SetJustifyH("RIGHT")
            rows[usedRows] = r
        end
        height = height or 16
        lc, rc = lc or WHITE, rc or WHITE
        r.left:SetFontObject(big and GameFontNormal or GameFontHighlightSmall)
        r.right:SetFontObject(big and GameFontNormalLarge or GameFontHighlightSmall)
        r.right:ClearAllPoints()
        r.right:SetPoint("RIGHT", ov, "TOPRIGHT", -PADO, -(y + height / 2))
        r.right:SetText(right or "")
        r.right:SetTextColor(rc[1], rc[2], rc[3])
        r.left:ClearAllPoints()
        r.left:SetPoint("LEFT", ov, "TOPLEFT", PADO + (indent or 0), -(y + height / 2))
        r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
        r.left:SetText(left)
        r.left:SetTextColor(lc[1], lc[2], lc[3])
        r.left:Show() r.right:Show()
        if tip then
            if not r.hit then
                r.hit = CreateFrame("Frame", nil, ov)
                r.hit:EnableMouse(true)
                local light = r.hit:CreateTexture(nil, "HIGHLIGHT")
                light:SetPoint("TOPLEFT", -4, 0)
                light:SetPoint("BOTTOMRIGHT", 4, 0)
                light:SetColorTexture(1, 1, 1, 0.06)
                r.hit:SetScript("OnEnter", function(self)
                    if not self.zTip then return end
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    self.zTip(GameTooltip)
                    GameTooltip:Show()
                end)
                r.hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
                r.hit:SetScript("OnHide", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
            end
            r.hit.zTip = tip
            r.hit:ClearAllPoints()
            r.hit:SetPoint("TOPLEFT", ov, "TOPLEFT", PADO, -y)
            r.hit:SetPoint("TOPRIGHT", ov, "TOPRIGHT", -PADO, -y)
            r.hit:SetHeight(height)
            r.hit:Show()
            -- the Overview was drawn again under the mouse: the tooltip shows the new row
            if GameTooltip:IsOwned(r.hit) then
                GameTooltip:ClearLines()
                tip(GameTooltip)
                GameTooltip:Show()
            end
        elseif r.hit then
            r.hit.zTip = nil
            r.hit:Hide()
        end
        y = y + height
    end

    ns.OverviewRow = Row -- (Worth collects its rows in a function of the same name)

    -- an item's picture, with its normal tooltip (nothing happens on a click)
    local function Icon(e, x, size)
        usedIcons = usedIcons + 1
        local b = icons[usedIcons]
        if not b then
            b = CreateFrame("Frame", nil, ov)
            b:EnableMouse(true)
            b.edge = b:CreateTexture(nil, "BACKGROUND")
            b.edge:SetAllPoints()
            b.edge:SetTexture("Interface\\Buttons\\WHITE8X8")
            b.tex = b:CreateTexture(nil, "ARTWORK")
            b.tex:SetPoint("TOPLEFT", 1, -1)
            b.tex:SetPoint("BOTTOMRIGHT", -1, 1)
            b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
            b.count:SetPoint("BOTTOMRIGHT", -1, 2)
            b.zNoHint = true -- (no Alt+click here)
            b:SetScript("OnEnter", function(self)
                local en = self.zEntry
                if not (en and en.info) then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if en.ghost then
                    GameTooltip:SetHyperlink(en.info.hyperlink or ("item:" .. en.info.itemID))
                else
                    GameTooltip:SetBagItem(en.bag, en.slot)
                end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            b:SetScript("OnHide", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
            icons[usedIcons] = b
        end
        b.zEntry = e
        b:SetSize(size, size)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", x, -y)
        b.tex:SetTexture(e.info.iconFileID)
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality or 1]
        b.edge:SetVertexColor(c and c.r or 0.6, c and c.g or 0.6, c and c.b or 0.6, 1)
        local n = e.info.stackCount or 1
        b.count:SetText((n > 1 and size >= ICON_S) and n or "")
        b:Show()
    end

    -- how many slots and how much money a label has in a list (what is in special bags counts too)
    local function Sum(list, verdict)
        local n, value = 0, 0
        for _, e in ipairs(list) do
            if e.info and e.verdict == verdict then n, value = n + 1, value + (e.value or 0) end
        end
        return n, value
    end
    local function Items(n) return ("|cff999999(%d item%s)|r"):format(n, n == 1 and "" or "s") end

    local function Worth(bank, saved)
        Head("Worth")
        local total = GetMoney()
        -- the answer first: the rows wait until the total is known
        local later = {}
        local function Row(...) later[#later + 1] = { n = select("#", ...), ... } end
        Row("Your gold", ns.Money(total))
        -- your other characters on this server: their gold as it was when you last played them
        local inv, chars = BagsQoLDB and BagsQoLDB.inv, BagsQoLDB and BagsQoLDB.chars
        if type(inv) == "table" then
            local myKey, server, alts, all = BankKey(), ns.ServerId and ns.ServerId(), {}, total
            for key, c in pairs(inv) do
                local ch = type(chars) == "table" and chars[key]
                if key ~= myKey and type(c) == "table" and type(c.money) == "number"
                    and not (type(ch) == "table" and ch.server and ch.server ~= server) then
                    alts[#alts + 1] = { key = key, c = c }
                end
            end
            table.sort(alts, function(a, b) return a.c.money > b.c.money end)
            for _, a in ipairs(alts) do
                local c = a.c
                local name = c.name or a.key:match("^([^-]+)") or a.key
                if c.name == UnitName("player") and c.realm then name = name .. " " .. c.realm end -- (its surname)
                local when = c.bagsCopy and c.bagsCopy.t or c.t
                Row(name .. (when and (" |cff999999(" .. Ago(when) .. ")|r") or ""), ns.Money(c.money), nil, nil, 10)
                all = all + c.money
            end
            if #alts > 0 then Row("Gold, all characters", ns.Money(all)) end
        end
        for _, v in ipairs({ { "A", "To auction " }, { "D", "To disenchant " }, { "S", "To sell " } }) do
            local n, value = Sum(entries, v[1])
            if n > 0 then
                Row(v[2] .. Items(n), ns.Money(value), ns.VERDICT[v[1]].color)
                total = total + value
            end
        end
        if saved then
            local value = 0
            for _, k in ipairs({ "A", "D", "S" }) do value = value + select(2, Sum(bank, k)) end
            Row("In your bank, to sell |cff999999(" .. (atBank and "now" or Ago(saved.t)) .. ")|r", ns.Money(value))
            total = total + value
        else
            Row("Your bank: visit a banker once", "", GREY)
        end
        ns.OverviewRow("Total (estimate)", ns.Money(total), GOLD, GOLD, 0, 24, nil, true)
        for _, r in ipairs(later) do ns.OverviewRow(unpack(r, 1, r.n)) end
        Row = ns.OverviewRow
        if not ns.HasPrices() then Row("Scan the auction house to see auction values.", "", GREY) end
    end

    local function QuestItems()
        Head("Quest items in your bags")
        local n = { log = 0, open = 0, ["repeat"] = 0, other = 0, done = 0, reward = 0, forever = 0, unknown = 0 }
        local items = {} -- row -> { { e, advice }, ... } (one per item, for the tooltip)
        local function Add(cat, e, a)
            items[cat] = items[cat] or {}
            for _, x in ipairs(items[cat]) do if x.e.info.itemID == e.info.itemID then return end end
            table.insert(items[cat], { e = e, a = a })
        end
        local over, sell, sellValue, any = {}, 0, 0, false
        for _, e in ipairs(entries) do
            if e.info and e.verdict == "Q" then
                any = true
                local a = ns.QuestAdvice(e.info.itemID, e.questStart, e.name)
                if e.canDestroy then
                    over[#over + 1] = e
                elseif e.canSell then
                    sell, sellValue = sell + 1, sellValue + (e.value or 0)
                elseif e.manual then
                    n.yours = (n.yours or 0) + 1
                elseif a.reason and a.reason:find("^Keep") then
                    n.log = n.log + 1
                    Add("log", e, a)
                else
                    local state
                    for _, r in ipairs(a.rows) do
                        if r.state == "open" then state = "open" break end
                        if r.state == "repeat" then state = "repeat"
                        elseif r.state == "other" and state ~= "repeat" then state = "other"
                        elseif (r.state == "done" or r.state == "closed") and not state then state = "done" end
                    end
                    state = state or (a.rewards and "reward") or (a.forever and "forever") or "unknown"
                    n[state] = n[state] + 1
                    Add(state, e, a)
                end
            end
        end
        if not any then Row("None.", "", GREY) return end
        -- hovering a row lists its items, each with its quests: state, level and where
        local NOTE = {
            ["repeat"] = "Quests you can do again and again, mostly for reputation.",
            reward = "No quest asks for these: a quest gave them to you, often a key or a tool.",
            forever = "WoW Forever's own items: Bags QoL learns their quest when it is in your log.",
            unknown = "No quest in Bags QoL's data asks for these, gives them or starts with them.",
        }
        local function Tip(cat, title)
            return function(tt)
                tt:AddLine(title)
                if NOTE[cat] then tt:AddLine(NOTE[cat], 0.7, 0.7, 0.7, true) end
                local lines = 0
                for _, x in ipairs(items[cat] or {}) do
                    if lines >= 24 then tt:AddLine("...", 0.6, 0.6, 0.6) break end
                    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[x.e.quality or 1]
                    tt:AddLine(x.e.name or ("item " .. x.e.info.itemID), c and c.r or 1, c and c.g or 1, c and c.b or 1)
                    lines = lines + 1
                    local quests = (x.a.rewards and #x.a.rows == 0) and x.a.rewards or x.a.rows
                    for i, r in ipairs(quests) do
                        if i > 3 then break end
                        local text = r.text or ((r.state == "done" and "done") or (r.level and r.level > 0 and ("level " .. r.level)) or "")
                        if r.zone then text = text .. (text ~= "" and ", " or "") .. r.zone end
                        tt:AddDoubleLine("   " .. ((x.a.rewards and #x.a.rows == 0) and "Reward of: " or "") .. r.title, text,
                            0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
                        lines = lines + 1
                    end
                end
            end
        end
        local function Line(cat, label, color)
            if n[cat] > 0 then Row(label, n[cat], nil, color, nil, nil, Tip(cat, label)) end
        end
        Line("log", "Quest in your log: keep", GOLD)
        if n.yours then Row("Put here by you", n.yours) end
        Line("open", "Quest not taken yet")
        Line("repeat", "Repeatable quests")
        Line("other", "Another class or race")
        Line("done", "Quest done")
        Line("reward", "Reward of a quest (a key, a tool)")
        Line("forever", "WoW Forever items")
        Line("unknown", "No quest uses it")
        local function Why(title, text)
            return function(tt)
                tt:AddLine(title)
                tt:AddLine(text, 0.8, 0.8, 0.8, true)
            end
        end
        if sell > 0 then
            Row(("Can sell |cff999999(%d)|r"):format(sell), ns.Money(sellValue), nil, GREEN, nil, nil,
                Why("Can sell", "No known quest needs them any more, and someone pays for them."))
        end
        if #over > 0 then
            Row(("Can destroy |cff999999(%d)|r"):format(#over), "", nil, nil, nil, nil,
                Why("Can destroy", "No quest needs them any more, and nobody pays for them."))
            y = y + 2
            local cols = math.floor((W - PADO * 2 + 4) / (ICON_S + 4))
            local shown = math.min(#over, MAX_ICONS)
            for i = 1, shown do
                local col = (i - 1) % cols
                if i > 1 and col == 0 then y = y + ICON_S + 4 end
                Icon(over[i], PADO + col * (ICON_S + 4), ICON_S)
            end
            y = y + ICON_S + 4
            if #over > shown then Row(("...and %d more"):format(#over - shown), "", GREY) end
        end
    end

    local function GoodToSell(bank)
        Head("Good time to sell")
        local good, seen, anyAvg, anyNow, fresh, versions = {}, {}, false, false, false, false
        for _, list in ipairs({ entries, bank }) do
            for _, e in ipairs(list) do
                local id = e.info and e.verdict == "A" and not e.info.isBound and e.info.itemID
                -- (the average would mix all the versions of an item)
                if id and ns.Version(e.info.hyperlink) then id, versions = nil, true end
                if id and not seen[id] then
                    seen[id] = true
                    local a = ns.AveragePrice(id)
                    if a then
                        anyAvg = true
                        if a.pct then anyNow = true end
                        if a.fresh then fresh = true end
                        if a.pct and a.pct >= ns.GOOD_PCT then good[#good + 1] = { e = e, pct = a.pct } end
                    end
                end
            end
        end
        table.sort(good, function(a, b)
            if a.pct ~= b.pct then return a.pct > b.pct end
            return a.e.info.itemID < b.e.info.itemID
        end)
        for i = 1, math.min(#good, MAX_GOOD) do
            local e = good[i].e
            local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality or 1]
            Icon(e, PADO, 20)
            Row((e.name or "?") .. (e.ghost and " |cff999999(bank)|r" or ""),
                ("%d%% over average"):format(math.floor(good[i].pct + 0.5)), c and { c.r, c.g, c.b }, GREEN, 26, 20)
            y = y + 3
        end
        if #good > MAX_GOOD then Row(("...and %d more"):format(#good - MAX_GOOD), "", GREY) end
        if #good == 0 then
            if next(seen) == nil and versions then Row("No average for gear \"of the...\".", "", GREY)
            elseif next(seen) == nil then Row("Nothing to auction right now.", "", GREY)
            elseif not anyAvg then Row("Fills in after auction scans on 3 days.", "", GREY)
            elseif fresh and not anyNow then Row("None of them listed at the last scan.", "", GREY)
            elseif not anyNow then Row("Scan the auction house for today's prices.", "", GREY)
            else Row("Nothing well over its average today.", "", GREY) end
        end
    end

    function ns.UpdateOverview()
        if not (ov and ov:IsShown()) then return end
        usedHeads, usedRows, usedIcons, y = 0, 0, 0, 34
        ov.who:SetText(UnitName("player") or "")
        -- your bank as it was saved (at the banker it's saved again at every change)
        local bank = {}
        local saved = BagsQoLDB and BagsQoLDB.banks and BagsQoLDB.banks[BankKey()]
        if saved then FromSaved(bank, saved) end
        Worth(bank, saved)
        QuestItems()
        GoodToSell(bank)
        for i = usedHeads + 1, #heads do heads[i].text:Hide() heads[i].line:Hide() end
        for i = usedRows + 1, #rows do
            rows[i].left:Hide() rows[i].right:Hide()
            if rows[i].hit then rows[i].hit:Hide() end
        end
        for i = usedIcons + 1, #icons do icons[i]:Hide() end
        ov:SetHeight(y + PADO)
    end

    function ns.ToggleOverview()
        if not ov then Create() end
        ov:SetShown(not ov:IsShown())
        PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841)
    end
end

---------------------------------------------------------------------------
-- Appearance: themes, your own colours and the opacity of the background (Options opens it).
-- Beside the bags like the Overview, so you see every change right away; it closes with the bags.
---------------------------------------------------------------------------
do
    local W, PADA, ROW_H = 280, 12, 22
    local ap
    local rows, swatches = {}, {}

    -- the game's colour picker: the windows follow while you choose; Cancel puts back what was there
    local function Pick(key)
        local picker = ColorPickerFrame
        if not (picker and picker.SetupColorPickerAndShow) then return end
        local saved = BagsQoLDB and BagsQoLDB.look or {}
        local before = { theme = saved.theme, bg = saved.bg, ac = saved.ac, op = saved.op }
        local c = ns.look[key]
        local changed = false
        picker:SetupColorPickerAndShow({
            r = c[1], g = c[2], b = c[3], hasOpacity = false,
            swatchFunc = function()
                local r, g, b = picker:GetColorRGB()
                -- (it's called once when it opens, with the colour it was given)
                if not changed and math.abs(r - c[1]) + math.abs(g - c[2]) + math.abs(b - c[3]) < 0.015 then return end
                changed = true
                ns.SetLook({ [key] = { r, g, b } })
            end,
            cancelFunc = function()
                if not changed then return end
                BagsQoLDB.look = before
                ns.ApplyLook()
            end,
        })
    end

    local function Head(text, y)
        local h = ap:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        h:SetPoint("TOPLEFT", PADA, -y)
        h:SetText(text)
        ns.PaintText(h, "title")
        return h
    end

    -- a small square: the background inside, the border colour around
    local function Square(parent)
        local edge = parent:CreateTexture(nil, "ARTWORK")
        edge:SetSize(26, 14)
        edge:SetTexture("Interface\\Buttons\\WHITE8X8")
        local inner = parent:CreateTexture(nil, "ARTWORK", nil, 1)
        inner:SetPoint("TOPLEFT", edge, 2, -2)
        inner:SetPoint("BOTTOMRIGHT", edge, -2, 2)
        inner:SetTexture("Interface\\Buttons\\WHITE8X8")
        return edge, inner
    end

    local function Create()
        ap = CreateFrame("Frame", "BagsQoLAppearanceFrame", f, BackdropTemplateMixin and "BackdropTemplate")
        ap:Hide()
        ap:SetFrameLevel(f:GetFrameLevel() + 30)
        ap:SetClampedToScreen(true)
        ap:EnableMouse(true)
        ns.PaintPanel(ap)
        tinsert(UISpecialFrames, "BagsQoLAppearanceFrame")
        ns.PanelHeader(ap, "Appearance", function() ap:Hide() end, PADA + 28)
        local back = FlatButton(ap, "<", 20)
        back:SetPoint("TOPLEFT", PADA, -6)
        back.tip = "Back to Options."
        back:SetScript("OnClick", function() ns.ToggleOptions() end)

        local y = 42
        Head("Theme", y)
        y = y + 18
        for i, t in ipairs(ns.THEMES) do
            local row = FlatButton(ap, t.name, W - PADA * 2)
            row.plain = true
            row:SetBackdropBorderColor(0, 0, 0, 0)
            row:SetHeight(ROW_H)
            row:SetPoint("TOPLEFT", PADA, -y)
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", 40, 0)
            local edge, inner = Square(row)
            edge:SetPoint("LEFT", 6, 0)
            edge:SetVertexColor(t.ac[1], t.ac[2], t.ac[3])
            inner:SetVertexColor(t.bg[1], t.bg[2], t.bg[3])
            row:SetScript("OnClick", function()
                ns.SetLook({ theme = t.key })
                PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
            end)
            rows[i] = row
            y = y + ROW_H
        end

        y = y + 10
        Head("Your own colors", y)
        y = y + 18
        for _, o in ipairs({
            { "bg", "Background", "Choose the background color. Bright colors are darkened, so the text stays readable. Press Okay to keep it: a click outside the color window undoes it." },
            { "ac", "Borders and titles", "Choose the color of borders and titles. Section colors stay the same. Press Okay to keep it: a click outside the color window undoes it." },
        }) do
            local row = FlatButton(ap, o[2], W - PADA * 2)
            row.plain = true
            row:SetBackdropBorderColor(0, 0, 0, 0)
            row:SetHeight(ROW_H)
            row:SetPoint("TOPLEFT", PADA, -y)
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", 6, 0)
            ns.PaintButton(row)
            row.tip = o[3]
            local edge, inner = Square(row)
            edge:SetPoint("RIGHT", -6, 0)
            edge:SetVertexColor(0.6, 0.6, 0.6)
            swatches[o[1]] = inner
            row:SetScript("OnClick", function() Pick(o[1]) end)
            y = y + ROW_H
        end

        y = y + 10
        Head("Background opacity", y)
        local value = ap:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        value:SetPoint("TOPRIGHT", -PADA, -y)
        y = y + 18
        local slider = CreateFrame("Slider", nil, ap)
        slider:SetOrientation("HORIZONTAL")
        slider:SetSize(W - PADA * 2, 16)
        slider:SetPoint("TOPLEFT", PADA, -y)
        local track = slider:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT")
        track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetTexture("Interface\\Buttons\\WHITE8X8")
        track:SetVertexColor(1, 1, 1, 0.15)
        local thumb = slider:CreateTexture(nil, "OVERLAY")
        thumb:SetSize(8, 16)
        thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
        ns.PaintTexture(thumb, "mark")
        slider:SetThumbTexture(thumb)
        slider:SetMinMaxValues(20, 100)
        slider:SetValueStep(5)
        slider:SetObeyStepOnDrag(true)
        slider:SetValue(math.floor(ns.look.op * 100 + 0.5))
        slider:SetScript("OnValueChanged", function(_, v)
            v = math.floor(v / 5 + 0.5) * 5
            if v ~= math.floor(ns.look.op * 100 + 0.5) then ns.SetLook({ op = v / 100 }) end
        end)
        y = y + 24
        local reset = FlatButton(ap, "Reset", W - PADA * 2)
        reset:SetPoint("TOPLEFT", PADA, -y)
        reset.tip = "Back to Classic gold at 95%."
        reset:SetScript("OnClick", function() ns.SetLook({ theme = "gold", op = 0.95 }) end)
        y = y + 20
        ap:SetSize(W, y + PADA)

        -- what is chosen now
        ns.OnLook(function(L)
            for i, t in ipairs(ns.THEMES) do
                SetActive(rows[i], t.key == L.theme and not L.ownBg and not L.ownAc)
            end
            for key, tex in pairs(swatches) do tex:SetVertexColor(L[key][1], L[key][2], L[key][3]) end
            local op = math.floor(L.op * 100 + 0.5)
            value:SetText(op .. "%")
            if math.floor(slider:GetValue() + 0.5) ~= op then slider:SetValue(op) end
        end)
        ns.AddPanel(ap)
        ap:SetScript("OnShow", ns.PanelShown)
        f:HookScript("OnHide", function() ap:Hide() end)
    end

    function ns.ToggleAppearance()
        if not ap then Create() end
        if not f:IsShown() then OpenAllBags() end
        ap:SetShown(not ap:IsShown())
    end
end

---------------------------------------------------------------------------
-- What's new: opens by itself once for each new list, at the first login after the update.
-- BagsQoLDB.news = the list you have seen, BagsQoLDB.newsOff = never open it by itself (for all your characters).
-- At a release with something new: change version and lines here (at most 5, one short sentence each).
-- A release with only fixes leaves the list as it is, and nothing opens.
---------------------------------------------------------------------------
ns.NEWS = {
    version = "1.13.0",
    { icon = "INV_Misc_Note_01", title = "Shorter item tooltips",
      text = "Only the main lines. Hold Alt for every detail, or turn off Short tooltips in Options." },
}

do
    local W, PADN, ICON_N = 440, 14, 34
    local win, fill
    local waiting -- it's time to show it, but you are fighting

    local function Tex(parent, layer, sub)
        local t = parent:CreateTexture(nil, layer, nil, sub)
        t:SetTexture("Interface\\Buttons\\WHITE8X8")
        return t
    end
    local function Icon(parent, size, name)
        local t = parent:CreateTexture(nil, "ARTWORK")
        t:SetSize(size, size)
        t:SetTexture("Interface\\Icons\\" .. name)
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        return t
    end

    local function Create()
        win = CreateFrame("Frame", "BagsQoLNewsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate")
        win:Hide()
        win:SetFrameStrata("DIALOG")
        win:SetToplevel(true)
        win:SetClampedToScreen(true)
        win:SetMovable(true)
        win:EnableMouse(true)
        win:RegisterForDrag("LeftButton")
        win:SetScript("OnDragStart", win.StartMoving)
        win:SetScript("OnDragStop", win.StopMovingOrSizing)
        win:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
        ns.PaintPanel(win, true)
        tinsert(UISpecialFrames, "BagsQoLNewsFrame")

        local band = Tex(win, "BACKGROUND", 1)
        band:SetPoint("TOPLEFT", 1, -1)
        band:SetPoint("TOPRIGHT", -1, -1)
        band:SetHeight(54)
        ns.PaintTexture(band, "hd", 0.95)
        local line = Tex(win, "BORDER")
        line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
        line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
        ns.Rule(line)
        ns.PaintTexture(line, "border", 0.6)
        local bag = Icon(win, ICON_N, "INV_Misc_Bag_08")
        bag:SetPoint("TOPLEFT", PADN, -11)
        local title = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        title:SetPoint("LEFT", bag, "RIGHT", 10, 0)
        title:SetText("What's new in Bags QoL")
        local version = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        version:SetPoint("LEFT", title, "RIGHT", 6, 0)
        version:SetText(ns.NEWS.version)
        ns.PaintText(version, "title")
        local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
        close:SetSize(24, 24)
        close:SetPoint("TOPRIGHT", -5, -5)
        close:SetScript("OnClick", function() win:Hide() end)

        local y = 66
        for _, n in ipairs(ns.NEWS) do
            local row = Tex(win, "BORDER")
            row:SetPoint("TOPLEFT", PADN, -y)
            row:SetVertexColor(1, 1, 1, 0.05)
            local mark = Tex(win, "ARTWORK")
            mark:SetPoint("TOPLEFT", row)
            mark:SetPoint("BOTTOMLEFT", row)
            mark:SetWidth(2)
            ns.PaintTexture(mark, "mark")
            local icon = Icon(win, ICON_N, n.icon)
            icon:SetPoint("LEFT", row, "LEFT", 10, 0)
            local width = W - PADN * 2 - ICON_N - 30
            local head = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            head:SetPoint("TOPLEFT", row, "TOPLEFT", ICON_N + 20, -9)
            head:SetWidth(width)
            head:SetJustifyH("LEFT")
            head:SetText(n.title)
            ns.PaintText(head, "title")
            local text = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            text:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)
            text:SetWidth(width)
            text:SetJustifyH("LEFT")
            text:SetText(n.text)
            local h = math.max(ICON_N + 14, math.ceil(head:GetStringHeight() + text:GetStringHeight()) + 22)
            row:SetSize(W - PADN * 2, h)
            y = y + h + 8
        end

        -- "Don't show again": the same setting as in Options
        local again = CreateFrame("Button", nil, win)
        again:SetSize(140, 20)
        again:SetPoint("TOPLEFT", PADN, -y - 5)
        local box = Tex(again, "ARTWORK")
        box:SetSize(12, 12)
        box:SetPoint("LEFT")
        ns.PaintTexture(box, "mark", 0.9)
        local inner = Tex(again, "ARTWORK", 1)
        inner:SetPoint("TOPLEFT", box, 1, -1)
        inner:SetPoint("BOTTOMRIGHT", box, -1, 1)
        ns.PaintTexture(inner, "bg")
        fill = Tex(again, "ARTWORK", 2)
        fill:SetPoint("TOPLEFT", box, 3, -3)
        fill:SetPoint("BOTTOMRIGHT", box, -3, 3)
        ns.PaintTexture(fill, "mark")
        local label = again:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("LEFT", box, "RIGHT", 8, 0)
        label:SetText("Don't show again")
        again:SetScript("OnClick", function()
            BagsQoLDB = BagsQoLDB or {}
            BagsQoLDB.newsOff = not BagsQoLDB.newsOff or nil
            PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
            ns.UpdateNewsBox()
            UpdateSwitches()
        end)
        again:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Don't show again", 1, 1, 1)
            GameTooltip:AddLine("This window won't open by itself after the next updates. You can turn it on again in Options; /qb new opens it at any time.", 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        again:SetScript("OnLeave", function() GameTooltip:Hide() end)

        local open = FlatButton(win, "Open bags", 110)
        open:SetHeight(24)
        open:SetPoint("TOPRIGHT", -PADN, -y - 3)
        open:SetScript("OnClick", function()
            win:Hide()
            if not f:IsShown() then OpenAllBags() end
        end)
        win:SetSize(W, y + 27 + PADN)
    end

    function ns.UpdateNewsBox()
        if fill then fill:SetShown(BagsQoLDB and BagsQoLDB.newsOff and true or false) end
    end

    function ns.ToggleNews()
        if not win then Create() end
        ns.UpdateNewsBox()
        win:SetShown(not win:IsShown())
    end

    -- fresh: the addon was never here before, so everything is new and there is nothing to show
    function ns.NewsLoaded(fresh)
        BagsQoLDB = BagsQoLDB or {}
        if fresh then BagsQoLDB.news = ns.NEWS.version end
    end

    function ns.NewsAtLogin()
        if BagsQoLDB.newsOff or BagsQoLDB.news == ns.NEWS.version then return end
        if InCombatLockdown() then
            if not waiting then
                waiting = CreateFrame("Frame")
                waiting:SetScript("OnEvent", function(self)
                    self:UnregisterAllEvents()
                    ns.NewsAtLogin()
                end)
            end
            waiting:RegisterEvent("PLAYER_REGEN_ENABLED")
            return
        end
        BagsQoLDB.news = ns.NEWS.version
        if not (win and win:IsShown()) then ns.ToggleNews() end
    end
end

-- Light updates that don't need a new scan
local function ForEachShownButton(fn)
    for _, list in pairs(buttons) do
        for _, b in pairs(list) do
            if b:IsShown() then fn(b) end
        end
    end
end

local function UpdateCooldowns()
    ForEachShownButton(function(b)
        if b.cd and b.hasItem then
            local start, duration, enable = SlotCooldown(b.bag, b.slot)
            CooldownFrame_Set(b.cd, start or 0, duration or 0, enable or 0)
        end
    end)
end

local function UpdateLock(bag, slot)
    local b = buttons[bag] and buttons[bag][slot]
    if b and b:IsShown() then
        local info = SlotInfo(bag, slot)
        local locked = info and info.isLocked or false
        SetItemButtonDesaturated(b, locked)
        -- keep the saved copy right too: the next layout (a search, a sort) draws from it
        local e = b.zEntry
        if e and e.info and e.bag == bag and e.slot == slot then e.info.isLocked = locked end
    end
    -- an item unlocked (a sort or a move ended): read the bags again so nothing stays grey
    if bag and slot then
        local info = SlotInfo(bag, slot)
        if not (info and info.isLocked) then QueueRefresh() end
    end
end

-- Showing and hiding, for both windows.
-- Hidden on purpose (also while the interface is hidden with Alt+Z): the next open plays the sound.
for _, w in ipairs({ bagWin, bankWin }) do
    local wf = w.f
    hooksecurefunc(wf, "Hide", function(self)
        self.zOpen = nil
        -- closing the bags goes back to your own (the next open shows yours)
        if not w.isBank then
            charMenu:Hide()
            if viewKey then
                viewKey = nil
                wipe(altEntries)
                dirty = true
                if bankWin.f:IsShown() then
                    ScanBank()
                    LayoutWindow(bankWin)
                    UpdateBankFooter()
                end
            end
        end
    end)
    wf:SetScript("OnShow", function(self)
        if dirty then
            Refresh(true)
        else
            if w.isBank then ScanBank() end
            LayoutWindow(w)
            UpdateFooter()
        end
        if w.isBank and bagWin.f:IsShown() then UpdateBagFooter() end -- the Bank button lights up
        -- no sound when it only comes back with the interface (Alt+Z)
        if not self.zOpen then PlaySound(SOUNDKIT and SOUNDKIT.IG_BACKPACK_OPEN or 862) end
        self.zOpen = true
        ns.PlacePanels() -- (now that it has its size)
    end)
    w.search:SetScript("OnTextChanged", function() if wf:IsShown() then LayoutWindow(w) end end)
    w.search:SetScript("OnEditFocusGained", function() w.searchHint:Hide() end)
    w.search:SetScript("OnEditFocusLost", function(self) w.searchHint:SetShown((self:GetText() or "") == "") end)
    w.viewButton:SetScript("OnClick", function()
        db.view = db.view == "plain" and "sections" or "plain"
        Layout()
        UpdateFooter()
    end)
end

-- the label you choose for an item (nil: the automatic one); it's for every copy of it
function ns.SetManual(itemID, label)
    if BagsQoLDB and BagsQoLDB.fav then BagsQoLDB.fav[itemID] = nil end -- (another label: no longer a favorite)
    db.manual[itemID] = label
    print(("|cffd4a84bBags QoL|r: %s is now %s."):format(select(2, ns.GetInfo(itemID)) or itemID,
        label and ns.VERDICT[label].label or "automatic"))
    QueueRefresh()
end

-- a favorite: always Keep with a star, for every character (saved for the account); Bags QoL never sells it,
-- destroys it or moves it to the bank
function ns.IsFavorite(itemID)
    local f = BagsQoLDB and BagsQoLDB.fav
    return (itemID and f and f[itemID]) and true or false
end

function ns.SetFavorite(itemID, on)
    BagsQoLDB = BagsQoLDB or {}
    BagsQoLDB.fav = BagsQoLDB.fav or {}
    BagsQoLDB.fav[itemID] = on or nil
    if on then db.manual[itemID] = nil end
    print(("|cffd4a84bBags QoL|r: %s %s."):format(select(2, ns.GetInfo(itemID)) or itemID,
        on and "is now a favorite: always kept, on all your characters" or "is no longer a favorite"))
    QueueRefresh()
end

-- Alt+click: a favorite or a label you chose goes back to automatic, an automatic item becomes a favorite
function ns.CycleManual(itemID)
    if ns.IsFavorite(itemID) then
        db.manual[itemID] = nil -- (back to automatic, whatever another label said before)
        ns.SetFavorite(itemID, false)
    elseif db.manual[itemID] then
        ns.SetManual(itemID, nil)
    else
        ns.SetFavorite(itemID, true)
    end
end

---------------------------------------------------------------------------
-- Sell all
---------------------------------------------------------------------------
-- Sells one bag slot, only if it still holds the item we listed (bags can change in between)
local function SellIfSame(e)
    local cur = SlotInfo(e.bag, e.slot)
    -- (the very same stack: another copy may be a version you keep)
    if cur and e.info and cur.itemID == e.info.itemID and not cur.isLocked
        and (not e.stackKey or ns.StackKey(e.bag, e.slot) == e.stackKey) then
        UseSlot(e.bag, e.slot)
        NoteSold(cur.itemID)
        return true
    end
    return false
end
ns.SellIfSame = SellIfSame

do
local STEP, STEP_PAUSE = 6, 0.25 -- items per step, and the pause between steps (the server drops sales sent too fast)

local function SellBatch()
    if not atMerchant then return end
    local list = SellList()
    local todo = math.min(#list, SELL_BATCH)
    if todo > 0 then wipe(lastBatch) end -- a new sale: Buy back undoes this one
    local i, sold = 1, 0
    local function Step()
        if not atMerchant then return end
        local last = math.min(i + STEP - 1, todo)
        for k = i, last do
            if SellIfSame(list[k]) then sold = sold + 1 end
        end
        i = last + 1
        if i <= todo then
            C_Timer.After(STEP_PAUSE, Step)
        elseif #list > todo then
            print(("|cffd4a84bBags QoL|r: sold %d. Press Sell all again for the other %d."):format(sold, #list - todo))
        end
    end
    Step()
end

StaticPopupDialogs["BAGSQOL_SELL_ALL"] = {
    text = "Sell %d items for %s?\nThe merchant's Buyback tab keeps only the last 12.",
    button1 = YES,
    button2 = NO,
    OnAccept = SellBatch,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

bagWin.actionButton:SetScript("OnClick", function()
    local list = SellList()
    if #list == 0 then return end
    -- the value of what this press sells (at most SELL_BATCH items), not of the whole Sell section
    local n, value = math.min(#list, SELL_BATCH), 0
    for k = 1, n do value = value + (list[k].value or 0) end
    StaticPopup_Show("BAGSQOL_SELL_ALL", n, ns.Money(value))
end)
end -- (do)

---------------------------------------------------------------------------
-- Auto-sell at merchants (Options): greys, and/or everything in Sell
---------------------------------------------------------------------------
do
local AUTO_BATCH = 8      -- items sold at a time
local AUTO_PAUSE = 0.25   -- seconds between two batches (the server drops sales sent too fast)

local function AutoSellList()
    Scan(true)
    local list, total = {}, 0
    for _, e in ipairs(entries) do
        local info = e.info
        if info and not e.special and not info.isLocked and not info.hasNoValue then
            local q = info.quality or 1
            -- greys only when Bags QoL says Sell (not Quest, Keep or Auction)
            local grey = db.autoSellGrey and q == 0 and e.verdict == "S"
            local marked = db.autoSellAll and e.verdict == "S" and not e.unsure and (q <= 2 or e.manual)
            if grey or marked then
                local vendor = select(11, ns.GetInfo(info.hyperlink or info.itemID)) or 0
                if vendor > 0 then
                    e.zVendor = vendor * (info.stackCount or 1)
                    list[#list + 1] = e
                    total = total + e.zVendor
                end
            end
        end
    end
    return list, total
end

function ns.AutoSell()
    if not atMerchant or not (db.autoSellGrey or db.autoSellAll) then return end
    local list = AutoSellList()
    if #list == 0 then return end
    wipe(lastBatch) -- a new sale: Buy back undoes this one
    local i, sold, value = 1, 0, 0
    local function Batch()
        if not atMerchant then return end
        for _ = 1, AUTO_BATCH do
            local e = list[i]
            if not e then break end
            if SellIfSame(e) then
                sold, value = sold + 1, value + (e.zVendor or 0)
            end
            i = i + 1
        end
        if list[i] then
            C_Timer.After(AUTO_PAUSE, Batch)
        elseif sold > 0 then
            print(("|cffd4a84bBags QoL|r: sold %d item%s for %s."):format(sold, sold == 1 and "" or "s", ns.Money(value)))
        end
    end
    Batch()
end
end -- (do: Lua allows only 200 locals at the top of a file)

---------------------------------------------------------------------------
-- Tooltip: all our lines sit in one section of the item's tooltip, under a gold "Bags QoL" title
-- between two thin lines. The title row is an empty tooltip line with the title and lines drawn on it.
---------------------------------------------------------------------------
local function BeginSection(tooltip)
    if tooltip.zBQOpen then return end
    tooltip.zBQOpen = true
    tooltip:AddLine(" ")
    local name = tooltip.GetName and tooltip:GetName()
    local row = name and _G[name .. "TextLeft" .. tooltip:NumLines()]
    local d = tooltip.zBQDivider
    if not d then
        d = CreateFrame("Frame", nil, tooltip)
        d:SetHeight(12)
        d.title = d:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        d.title:SetPoint("CENTER")
        d.title:SetText("Bags QoL")
        d.title:SetTextColor(0.83, 0.66, 0.29)
        d.left = d:CreateTexture(nil, "ARTWORK")
        d.right = d:CreateTexture(nil, "ARTWORK")
        for _, t in ipairs({ d.left, d.right }) do
            t:SetColorTexture(0.83, 0.66, 0.29, 0.8)
            t:SetHeight(1)
        end
        d.left:SetPoint("LEFT", d, "LEFT")
        d.left:SetPoint("RIGHT", d.title, "LEFT", -6, 0)
        d.right:SetPoint("LEFT", d.title, "RIGHT", 6, 0)
        d.right:SetPoint("RIGHT", d, "RIGHT")
        tooltip.zBQDivider = d
        -- gone with the tooltip's lines
        tooltip:HookScript("OnTooltipCleared", function(self)
            self.zBQOpen, self.zBQAlt, self.zBQLines, self.zBQCount = nil, nil, nil, nil
            self.zBQDivider:Hide()
        end)
    end
    if not row then
        -- (a tooltip without named lines: a plain title line instead)
        d:Hide()
        tooltip:AddLine("Bags QoL", 0.83, 0.66, 0.29)
        return
    end
    d:ClearAllPoints()
    d:SetPoint("LEFT", row, "LEFT", 0, 0)
    d:SetPoint("RIGHT", tooltip, "RIGHT", -10, 0)
    d:SetFrameLevel(tooltip:GetFrameLevel() + 1)
    d:Show()
end

-- Short tooltips: the details show while you hold Alt. Asked right before a detail is added; false: leave it out (a line
-- at the end then says there is more). A clicked chat link stays open by itself, so it always shows everything.
function ns.FullTip(tooltip)
    if tooltip ~= GameTooltip or not db or db.longTips then return true end
    tooltip.zBQAlt = true
    return IsAltKeyDown() and true or false
end

-- our label and its reason
local function AddVerdictLines(tooltip)
    local owner = tooltip:GetOwner()
    local e = owner and owner.zEntry
    if not e or not e.verdict or not AnyShown() then return end
    local v = ns.VERDICT[e.verdict]
    local c = v.color
    BeginSection(tooltip)
    local right = (e.value and e.value > 0) and ns.Money(e.value) or ""
    tooltip:AddDoubleLine(v.label .. (e.fav and ", favorite" or e.manual and " (set by you)" or ""), right, c[1], c[2], c[3], 1, 1, 1)
    if e.reason then tooltip:AddLine(e.reason, 0.8, 0.8, 0.8, true) end
    -- quest items: each quest it's for, and where you are with it
    if e.verdict == "Q" and ns.QuestAdvice and e.info and e.info.itemID then
        local name = ns.GetInfo(e.info.hyperlink or e.info.itemID)
        local advice = ns.QuestAdvice(e.info.itemID, e.questStart, name, e.otherChar)
        local colors = { log = { 1, 0.82, 0.2 }, done = { 0.45, 0.85, 0.45 }, closed = { 0.45, 0.85, 0.45 },
            other = { 1, 0.45, 0.4 }, ["repeat"] = { 0.5, 0.75, 1 }, open = { 1, 1, 1 } }
        -- later quests of its chain: the ones in your log, else only the next one left (not the whole chain)
        local thenLog, thenShown = false, false
        for _, r in ipairs(advice.rows) do if r.kind == "Then" and r.state == "log" then thenLog = true end end
        for _, r in ipairs(advice.rows) do
            local show = r.kind ~= "Then" or r.state == "log"
                or (not thenLog and not thenShown and (r.state == "open" or r.state == "repeat"))
            if r.kind == "Then" and show then thenShown = true end
            local c = colors[r.state] or colors.open
            if show then tooltip:AddDoubleLine(r.kind .. ": " .. r.title, r.text, 0.85, 0.85, 0.85, c[1], c[2], c[3])
            -- where to go, for a quest you can still do
            if r.zone and (r.state == "open" or r.state == "repeat") then tooltip:AddLine("   " .. r.zone, 0.6, 0.6, 0.6) end
            end
        end
        if #advice.rows == 0 and advice.rewards then
            for _, r in ipairs(advice.rewards) do
                local where = (r.level > 0 and ("level " .. r.level) or "") .. (r.zone and ((r.level > 0 and ", " or "") .. r.zone) or "")
                tooltip:AddDoubleLine("Reward of: " .. r.title, r.state == "done" and "done" or where, 0.85, 0.85, 0.85, 0.7, 0.7, 0.7)
            end
            tooltip:AddLine("No quest asks for it: a key or a tool a quest gave you.", 0.5, 0.5, 0.5, true)
        elseif #advice.rows == 0 and not advice.hidden then
            tooltip:AddLine(advice.forever and "WoW Forever's own item: its quest is learned when it is in your log."
                or "No quest known for it.", 0.5, 0.5, 0.5, true)
        end
    elseif ns.QuestUses and e.info and e.info.itemID and not e.otherChar then
        -- a material some quests still ask for (not taken yet, or in your log)
        local rows = ns.QuestUses(e.info.itemID, ns.GetInfo(e.info.hyperlink or e.info.itemID))
        if rows and #rows > 0 then
            for i = 1, math.min(#rows, 3) do
                local r = rows[i]
                local c = r.state == "log" and { 1, 0.82, 0.2 } or { 1, 1, 1 }
                tooltip:AddDoubleLine("Quest: " .. r.title, r.text, 0.85, 0.85, 0.85, c[1], c[2], c[3])
            end
            if #rows > 3 then tooltip:AddLine(("...and %d more quests"):format(#rows - 3), 0.6, 0.6, 0.6) end
        end
    end
    -- (not on gear you can't wear anyway: equipping it isn't a risk)
    if e.boe and e.verdict == "A" and not (type(e.reason) == "string" and e.reason:find("can't use it.", 1, true)) then
        tooltip:AddLine("Unbound: sell it before you equip it.", 0.4, 0.9, 1, true)
    end
    -- the vendor price of one, and of the stack (gear gets it in the comparison lines further down)
    local info = e.info
    local sell = info and select(11, ns.GetInfo(info.hyperlink or info.itemID))
    local compared = info and not db.hideSellLines and ns.SellOptions and ns.SellOptions(info.hyperlink, info.isBound, e.otherChar)
    if sell and sell > 0 and not compared then
        local n = info.stackCount or 1
        local txt = ns.Money(sell) .. " each"
        if n > 1 then txt = txt .. ("  (%s for %d)"):format(ns.Money(sell * n), n) end
        tooltip:AddDoubleLine("Vendor", txt, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    -- the auction house market for it, from your scans
    local id = e.info and e.info.itemID
    local book = id and ns.PriceBook and ns.PriceBook()
    local price, version, few, gone
    if book then price, version, few, gone = ns.PriceOf(id, e.info.hyperlink, book) end
    -- the auction price found by your scans (each, and for the whole stack), on every label, Keep included
    -- (gear has it in the comparison further down)
    if price and tonumber(price.p) and price.p > 0 and (not compared or ns.FullTip(tooltip)) then
        local n = e.info.stackCount or 1
        local txt = ns.Money(price.p) .. " each"
        if n > 1 then txt = txt .. "  (" .. ns.Money(price.p * n) .. ")" end
        local when = price.t and (" |cff999999" .. Ago(price.t) .. "|r") or "" -- (when your scans last found it)
        local what = (version == "few" or version == "old") and "Auction price, all versions" or "Auction price"
        tooltip:AddDoubleLine(what .. when, txt, 0.6, 0.8, 1, 1, 1, 1)
    end
    if few and (not compared or ns.FullTip(tooltip)) then
        tooltip:AddDoubleLine(gone and "Like this one" or ("Like this one: %d listed"):format(few.n),
            (gone and "last seen from " or "from ") .. ns.Money(few.p), 0.6, 0.8, 1, 1, 1, 1)
    end
    if price and price.n then
        if book.at and price.t and price.t < book.at then
            -- (u: the last scan couldn't tell the versions apart)
            local all = book.items[id]
            if not (version == "own" and all.u and (all.t or 0) >= book.at) then tooltip:AddLine("Not listed at the last scan.", 0.6, 0.8, 1) end
        elseif ns.FullTip(tooltip) then
            tooltip:AddDoubleLine("Listed at the last scan", BreakUpLargeNumbers and BreakUpLargeNumbers(price.n) or price.n, 0.6, 0.8, 1, 1, 1, 1)
        end
    end
    local sold = id and ns.SoldOrExpired and ns.SoldOrExpired(id)
    if sold and ns.FullTip(tooltip) then
        local span = sold.days >= 1 and ("%d days"):format(math.floor(sold.days + 0.5))
            or ("%d hours"):format(math.max(1, math.floor(sold.days * 24 + 0.5)))
        tooltip:AddDoubleLine(version and "Sold or expired, all versions" or "Sold or expired (estimate)", ("~%s in %s of your scans"):format(
            BreakUpLargeNumbers and BreakUpLargeNumbers(sold.gone) or sold.gone, span), 0.6, 0.8, 1, 1, 1, 1)
    elseif not sold and price and ns.SalesPending and ns.SalesPending(id) and ns.FullTip(tooltip) then
        tooltip:AddLine("Sold or expired: scan again later to compare.", 0.5, 0.5, 0.5)
    end
    -- does it really sell? (the bars on the icon)
    local liq = id and ns.Liquidity and ns.Liquidity(id)
    if liq then
        local lc = LIQ_COLOR[liq.level]
        local per = liq.perDay >= 10 and ("%d"):format(math.floor(liq.perDay + 0.5)) or ("%.1f"):format(liq.perDay)
        if ns.FullTip(tooltip) then
            tooltip:AddDoubleLine("Sells: " .. LIQ_TEXT[liq.level], (version and "all versions: ~%s gone a day, %d listed" or "~%s gone a day, %d listed"):format(per, liq.listed),
                lc[1], lc[2], lc[3], 1, 1, 1)
        elseif not compared or e.verdict == "A" then -- (gear you'd disenchant or sell to a vendor: only with Alt)
            tooltip:AddLine("Sells: " .. LIQ_TEXT[liq.level], lc[1], lc[2], lc[3])
        end
    end
    -- how the price moved between your scans (8, 12 and 24 hours); for gear with versions it would mix them all
    local average = id and not version and ns.AveragePrice and ns.AveragePrice(id)
    if average then
        local txt, pct = ns.Money(average.avg), average.pct
        if pct then
            local near = math.floor(math.abs(pct) + 0.5)
            if near == 0 then
                txt = txt .. "  (same now)"
            else
                txt = txt .. ("  (now %d%% %s)"):format(near, pct > 0 and "higher" or "lower")
            end
        end
        if ns.FullTip(tooltip) then
            tooltip:AddDoubleLine(("Average price, %d days"):format(average.days), txt, 0.6, 0.8, 1, 1, 1, 1)
        end
        -- (advice only for what you'd auction)
        if pct and e.verdict == "A" and not e.info.isBound then
            if pct >= ns.GOOD_PCT then tooltip:AddLine("Good time to sell.", 0.25, 1, 0.25)
            elseif pct <= -ns.GOOD_PCT then tooltip:AddLine("Cheaper than usual: wait if you can.", 1, 0.6, 0.3) end
        end
    end
    local trend = id and not version and ns.PriceTrend and ns.PriceTrend(id)
    if trend and ns.FullTip(tooltip) then
        local parts = {}
        for _, wnd in ipairs(trend.windows) do
            local pct = wnd.pct
            local color = pct > 0.5 and "|TInterface\\Buttons\\Arrow-Up-Up:12:12|t|cff40ff40" or (pct < -0.5 and "|TInterface\\Buttons\\Arrow-Down-Up:12:12|t|cffff5050" or "|cffcccccc=")
            parts[#parts + 1] = ("%dh %s%d%%|r"):format(wnd.h, color, math.floor(math.abs(pct) + 0.5))
        end
        if #parts > 0 then
            tooltip:AddDoubleLine("Price", table.concat(parts, "   "), 0.6, 0.8, 1, 1, 1, 1)
        end
        if trend.listedFrom then
            tooltip:AddDoubleLine("Listed 24h", ("%d, now %d"):format(trend.listedFrom, trend.listedTo), 0.6, 0.8, 1, 1, 1, 1)
        end
        if trend.gone24 and trend.gone24 > 0 then
            tooltip:AddDoubleLine("Sold or expired 24h", ("~%d"):format(trend.gone24), 0.6, 0.8, 1, 1, 1, 1)
        end
    end
    tooltip:Show()
end

-- the reminder goes last, under every other line of ours
local function AddHintLine(tooltip)
    local owner = tooltip:GetOwner()
    local e = owner and owner.zEntry
    if not e or not e.verdict or e.keyring or e.otherChar or owner.zNoHint or not AnyShown() then return end
    if not ns.FullTip(tooltip) then return end
    if not e.ghost then tooltip:AddLine("Drag it onto a section to change its label.", 0.5, 0.5, 0.5) end
    tooltip:AddLine(e.fav and "Alt+click: no longer a favorite." or e.manual and "Alt+click: back to the automatic label."
        or "Alt+click: favorite (always kept, with a star).", 0.5, 0.5, 0.5)
    tooltip:Show()
end

---------------------------------------------------------------------------
-- Tooltip: how many you have, in your bags and bank, on every character (any item tooltip in the game).
-- Your own bags are counted live; the bank and the other characters come from what was saved.
---------------------------------------------------------------------------
local ItemCount = (C_Item and C_Item.GetItemCount) or _G.GetItemCount

local function CountText(bags, bank)
    if bags > 0 and bank > 0 then return ("bags %d, bank %d"):format(bags, bank) end
    if bank > 0 then return "bank" end
    return "bags"
end

local function AddOwnedLines(tooltip, data)
    if not db or db.hideCounts then return end
    local id = data and type(data.id) == "number" and data.id
    if not id and tooltip.GetItem then
        local _, link = tooltip:GetItem()
        id = link and tonumber(link:match("item:(%d+)"))
    end
    local inv = BagsQoLDB and BagsQoLDB.inv
    if not id or not inv then return end
    local myKey, myRealm = BankKey(), ns.Realm and ns.Realm() or ""
    -- two characters with the same name: show the surname for both
    local seen, twin = {}, {}
    for key, c in pairs(inv) do
        local nm = c.name or key
        if seen[nm] then twin[nm] = true end
        seen[nm] = true
    end
    local rows, total = {}, 0
    for key, c in pairs(inv) do
        local bags = (c.bags and c.bags[id]) or 0
        if key == myKey then bags = ItemCount and ItemCount(id) or bags end -- your bags right now
        local bank = (c.bank and c.bank[id]) or 0
        if bags + bank > 0 then
            local name = c.name or key
            if c.realm and (c.realm ~= myRealm or twin[name]) then name = name .. " " .. c.realm end
            rows[#rows + 1] = { name = name, n = bags + bank, detail = CountText(bags, bank), class = c.class,
                me = key == myKey }
            total = total + bags + bank
        end
    end
    if #rows == 0 then return end
    -- you first, then the others by how many they have
    table.sort(rows, function(a, b)
        if a.me ~= b.me then return a.me end
        return a.n > b.n
    end)
    -- (short: the total is enough; your own count alone stays when some are in the bank, or when it's all we have to say)
    local short = (#rows > 1 or (rows[1].me and rows[1].detail == "bags" and tooltip.zBQOpen)) and not ns.FullTip(tooltip)
    BeginSection(tooltip)
    for _, r in ipairs(short and {} or rows) do
        local cc = r.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[r.class]
        local cr, cg, cb = cc and cc.r or 0.8, cc and cc.g or 0.8, cc and cc.b or 0.8
        tooltip:AddDoubleLine(("%s: %d"):format(r.name, r.n), r.detail, cr, cg, cb, 0.7, 0.7, 0.7)
    end
    if #rows > 1 then
        tooltip:AddDoubleLine("Total on account", tostring(total), 1, 0.82, 0, 1, 1, 1)
    end
    tooltip:Show()
end

---------------------------------------------------------------------------
-- Tooltip, green and blue gear: what disenchanting gives, and vendor vs auction vs disenchant, with the best.
---------------------------------------------------------------------------
local BEST_TEXT = { S = "Vendor", A = "Auction", D = "Disenchant" }

local function MatName(id)
    -- (the old global GetItemInfo fails on this client: ns.GetInfo is C_Item.GetItemInfo)
    local n = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ns.GetInfo(id)
    if not n and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    return n or ("item " .. id)
end

-- Disenchant section's title: what all the items in it give together (expected amounts) and their worth
function ns.DisenchantSummary(tooltip, list)
    local M = ns.Money
    local mats, order, total, items = {}, {}, 0, 0
    for _, e in ipairs(list or {}) do
        local info = e.info
        local o = info and ns.SellOptions and ns.SellOptions(info.hyperlink, info.isBound, e.otherChar)
        if o and o.rows and o.de then -- (o.de only with Enchanting and prices for its materials)
            items = items + 1
            total = total + o.de
            for _, r in ipairs(o.rows) do
                local m = mats[r.id]
                if not m then
                    m = { id = r.id, n = 0, price = r.price }
                    mats[r.id] = m
                    order[#order + 1] = m
                end
                m.n = m.n + r.count * r.chance
            end
        end
    end
    tooltip:SetText(items == 1 and "Disenchanting this item gives about"
        or ("Disenchanting these %d items gives about"):format(items), 0.70, 0.45, 1)
    local skipped = #(list or {}) - items
    if skipped > 0 then
        tooltip:AddLine(("(%d more can't be estimated)"):format(skipped), 0.6, 0.6, 0.6)
    end
    table.sort(order, function(a, b) return a.n > b.n end)
    for _, m in ipairs(order) do
        local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(m.id)
        local pic = icon and ("|T" .. icon .. ":14:14:0:0:64:64:5:59:5:59|t ") or ""
        local amount = m.n >= 1 and ("~%d"):format(math.floor(m.n + 0.5)) or ("%d%%"):format(math.floor(m.n * 100 + 0.5))
        tooltip:AddDoubleLine(("  %s%s %s"):format(pic, amount, MatName(m.id)),
            m.price and (M(m.price * m.n)) or "no price", 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if total > 0 then
        tooltip:AddDoubleLine("Worth on the auction house", "~" .. M(total), 1, 0.82, 0, 1, 1, 1)
    end
    tooltip:AddLine("An estimate: each disenchant is a roll.", 0.5, 0.5, 0.5)
end

-- The title of a bag for gathered materials (Herb Pouch, Mining Sack...): each item, how many and what they sell for
-- (keepColor: for the materials in Keep, in their color, instead of a gathering bag)
function ns.GoodsSummary(tooltip, list, keepColor)
    local MAX = 15
    local total, rows = ns.GoodsWorth(list)
    if keepColor then
        tooltip:SetText("These materials would sell for", keepColor[1], keepColor[2], keepColor[3])
    else
        tooltip:SetText("What is in this bag would sell for", 0.30, 0.75, 0.70)
    end
    for i = 1, math.min(#rows, MAX) do
        local r = rows[i]
        local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(r.id)
        local pic = icon and ("|T" .. icon .. ":14:14:0:0:64:64:5:59:5:59|t ") or ""
        tooltip:AddDoubleLine(("  %s%d %s"):format(pic, r.n, MatName(r.id)),
            r.value > 0 and ns.Money(r.value) or "no price", 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if #rows > MAX then tooltip:AddLine(("  and %d more"):format(#rows - MAX), 0.6, 0.6, 0.6) end
    tooltip:AddDoubleLine("Total", ns.Money(total), 1, 0.82, 0, 1, 1, 1)
    tooltip:AddLine(keepColor and "The best of auction house and vendor. You keep them for your professions: this is only what they are worth."
        or "The best of auction house and vendor, also for what you keep for a profession.", 0.5, 0.5, 0.5, true)
end

-- Outside our bags (the auction house, chat links, other windows), for what isn't gear we compare:
-- the auction price your scans found. In our bags the label lines already show it.
function ns.AddMarketLines(tooltip, link, e)
    if e and e.verdict and AnyShown() then return end
    local id = link and tonumber(link:match("item:(%d+)"))
    local book = id and ns.PriceBook and ns.PriceBook()
    if not book then return end
    local bindType = select(14, ns.GetInfo(link))
    if bindType == 1 or bindType == 4 then return end -- (bound when picked up, quest items: never on sale)
    -- bound already (an item you wear, a chat link of one): the auction house can't have it
    local name = tooltip.GetName and tooltip:GetName()
    for i = 2, math.min(tooltip:NumLines(), 6) do
        local fs = name and _G[name .. "TextLeft" .. i]
        local t = fs and fs:GetText()
        if t and (t == ITEM_SOULBOUND or t == ITEM_ACCOUNTBOUND or t == ITEM_BNETACCOUNTBOUND) then return end
    end
    local price, version = ns.PriceOf(id, link, book)
    if not (price and tonumber(price.p) and price.p > 0) then return end
    BeginSection(tooltip)
    local when = price.t and (" |cff999999" .. Ago(price.t) .. "|r") or ""
    local what = (version == "few" or version == "old") and "Auction price, all versions" or "Auction price"
    tooltip:AddDoubleLine(what .. when, ns.Money(price.p) .. " each", 0.6, 0.8, 1, 1, 1, 1)
    if price.n then
        if book.at and price.t and price.t < book.at then
            -- (u: the last scan couldn't tell the versions apart)
            local all = book.items[id]
            if not (version == "own" and all.u and (all.t or 0) >= book.at) then tooltip:AddLine("Not listed at the last scan.", 0.6, 0.8, 1) end
        else
            tooltip:AddDoubleLine("Listed at the last scan", BreakUpLargeNumbers and BreakUpLargeNumbers(price.n) or price.n, 0.6, 0.8, 1, 1, 1, 1)
        end
    end
    tooltip:Show()
end

local function AddSellLines(tooltip)
    if not db or db.hideSellLines or not ns.SellOptions then return end
    local _, link = tooltip:GetItem()
    local owner = tooltip:GetOwner()
    local e = owner and owner.zEntry
    local o = ns.SellOptions(link, e and e.info and e.info.isBound, e and e.otherChar)
    if not o then ns.AddMarketLines(tooltip, link, e) return end
    local M = ns.Money
    -- only the vendor would pay for it (soulbound, no disenchanting): the comparison would just repeat its price
    local vendorOnly = o.bound and not o.deNet
    if vendorOnly and not o.rows then return end -- (nothing to add: no empty title)
    BeginSection(tooltip)
    -- disenchant materials
    if o.rows and (vendorOnly or ns.FullTip(tooltip)) then
        tooltip:AddLine("Disenchant gives", 0.70, 0.45, 1)
        for _, r in ipairs(o.rows) do
            local count = r.count == math.floor(r.count) and tostring(r.count) or ("~" .. r.count)
            -- icon, count, name (chance)
            local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(r.id)
            local pic = icon and ("|T" .. icon .. ":14:14:0:0:64:64:5:59:5:59|t ") or ""
            tooltip:AddDoubleLine(("  %s%s %s (%d%%)"):format(pic, count, MatName(r.id), math.floor(r.chance * 100 + 0.5)),
                r.price and (M(r.price) .. " each") or "no price", 0.85, 0.85, 0.85, 1, 1, 1)
        end
    end
    -- the three choices, per item
    if vendorOnly then tooltip:Show() return end
    tooltip:AddDoubleLine("Vendor", M(o.vendor), 0.8, 0.8, 0.8, 1, 1, 1)
    if o.bound then
        tooltip:AddDoubleLine("Auction", "soulbound", 0.8, 0.8, 0.8, 0.6, 0.6, 0.6)
    else
        tooltip:AddDoubleLine(o.allVersions and "Auction, all versions (after cut)" or "Auction (after cut)", o.ahNet and ("~" .. M(o.ahNet)) or "no price", 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if o.deNet then
        tooltip:AddDoubleLine("Disenchant (after cut)", "~" .. M(o.deNet), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if o.check then
        tooltip:AddDoubleLine("Best: check the auction house", (o.checkGone and "one like it last seen from " or "few like it, from ")
            .. M(o.check.p), 0.25, 1, 0.25, 0.25, 1, 0.25)
    elseif o.best and BEST_TEXT[o.best] then
        local values = { S = o.vendor, A = o.ahNet, D = o.deNet }
        local bestV, second = values[o.best] or 0, 0
        for k, v in pairs(values) do
            if k ~= o.best and v and v > second then second = v end
        end
        local gain = bestV - second
        tooltip:AddDoubleLine("Best: " .. BEST_TEXT[o.best], gain > 0 and ("+" .. M(gain)) or (gain < 0 and "the rest pays little more" or ""), 0.25, 1, 0.25, 0.25, 1, 0.25)
    elseif not (ns.HasPrices and ns.HasPrices()) then
        tooltip:AddLine("Scan the auction house to compare prices.", 0.6, 0.6, 0.6)
    end
    tooltip:Show()
end

-- short tooltips: the last line, when something was left out
function ns.AddMoreLine(tooltip)
    if tooltip.zBQAlt and not IsAltKeyDown() then
        tooltip:AddLine("Hold Alt for more", 0.5, 0.5, 0.5)
        tooltip:Show()
    end
    tooltip.zBQCount = true -- (its lines are counted when the game shows it, after every addon's turn)
end

-- Alt pressed or released: the open tooltip is written again. On our own buttons by the button itself; elsewhere by the
-- game, and only when nobody added lines after it was shown (those would be lost: hover the item again instead).
do
    hooksecurefunc(GameTooltip, "Show", function(self)
        if self.zBQCount then self.zBQCount, self.zBQLines = nil, self:NumLines() end
    end)
    local keys = CreateFrame("Frame")
    keys:RegisterEvent("MODIFIER_STATE_CHANGED")
    keys:SetScript("OnEvent", function(_, _, key)
        local tip = GameTooltip
        if (key ~= "LALT" and key ~= "RALT") or not tip.zBQAlt or not tip:IsShown() then return end
        local owner = tip:GetOwner()
        local enter = owner and (owner.zEntry or owner.zBag) and owner.GetScript and owner:GetScript("OnEnter")
        if enter then
            enter(owner)
        elseif tip.RebuildFromTooltipInfo and tip.zBQLines == tip:NumLines() then
            tip:RebuildFromTooltipInfo()
        end
    end)
end

-- A mistake in our lines must never break the game's tooltips (and every other addon's lines):
-- each part runs on its own, and an error is reported once, not on every hover.
local reported = {}
local function Safe(part, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not reported[part] then
        reported[part] = true
        geterrorhandler()(("Bags QoL (%s): %s"):format(part, tostring(err)))
    end
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        if tooltip == GameTooltip then Safe("label", AddVerdictLines, tooltip) end -- (through the variable: /qb perf can time it)
        if tooltip == GameTooltip or tooltip == ItemRefTooltip then
            Safe("sell", AddSellLines, tooltip)
            Safe("counts", AddOwnedLines, tooltip, data)
        end
        if tooltip == GameTooltip then
            Safe("hint", AddHintLine, tooltip)
            Safe("more", ns.AddMoreLine, tooltip)
        end
    end)
else
    GameTooltip:HookScript("OnTooltipSetItem", function(tooltip)
        Safe("label", AddVerdictLines, tooltip)
        Safe("sell", AddSellLines, tooltip)
        Safe("counts", AddOwnedLines, tooltip)
        Safe("hint", AddHintLine, tooltip)
        Safe("more", ns.AddMoreLine, tooltip)
    end)
    if ItemRefTooltip then
        ItemRefTooltip:HookScript("OnTooltipSetItem", function(tooltip)
            Safe("sell", AddSellLines, tooltip)
            Safe("counts", AddOwnedLines, tooltip)
        end)
    end
end

---------------------------------------------------------------------------
-- Free slots on the backpack button of the game's bag bar: "5/89", as in the bags window's header.
-- Counted from the bags themselves, so it's right also while the window is closed.
---------------------------------------------------------------------------
do
    local text
    local function BlizzardCount(button)
        if not button.FreeSlots then return end
        local on = GetCVar and GetCVar("displayFreeBagSlots") == "1"
        button.FreeSlots:SetShown(on and db.hideBarCount and true or false)
    end

    function ns.UpdateBarCount()
        local button = MainMenuBarBackpackButton
        if not (button and db) then return end
        if not text then
            text = button:CreateFontString(nil, "OVERLAY", nil, 7)
            text:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
            text:SetPoint("BOTTOMRIGHT", -2, 3)
            -- the game shows its own number again when you change its setting: only one of the two
            if button.SetCountShown then hooksecurefunc(button, "SetCountShown", BlizzardCount) end
        end
        BlizzardCount(button)
        text:SetShown(not db.hideBarCount)
        if db.hideBarCount then return end
        local free, total = 0, 0
        for _, bag in ipairs(BAG_IDS) do
            local size = NumSlots(bag)
            if size > 0 and (bag == 0 or BagFamily(bag) == 0) then
                total = total + size
                free = free + ((C and C.GetContainerNumFreeSlots or GetContainerNumFreeSlots)(bag) or 0)
            end
        end
        if total == 0 then text:SetText("") return end -- (bags not loaded yet)
        text:SetFormattedText("%d/%d", free, total)
        local at = RoomAt()
        if free == 0 then
            text:SetTextColor(1, 0.25, 0.25)
        elseif at > 0 and free <= at then
            text:SetTextColor(1, 0.6, 0.2)
        else
            text:SetTextColor(1, 1, 1)
        end
    end

    local watch = CreateFrame("Frame")
    watch:RegisterEvent("PLAYER_ENTERING_WORLD")
    watch:RegisterEvent("BAG_UPDATE_DELAYED")
    watch:SetScript("OnEvent", function() ns.UpdateBarCount() end)
end

---------------------------------------------------------------------------
-- Replace the game's bag windows (bags 0-5 and the keyring)
---------------------------------------------------------------------------
local hider = CreateFrame("Frame")
hider:Hide()
local blizzParent = ContainerFrameContainer or UIParent

local function HideBlizzardBags()
    for i = 1, (NUM_CONTAINER_FRAMES or 13) do
        local cf = _G["ContainerFrame" .. i]
        if cf then
            hooksecurefunc(cf, "SetID", function(frame, bag)
                if bag and (bag == ns.KEYRING or bag >= 0 and bag <= NUM_BAGS) then
                    frame:SetParent(hider)
                elseif frame:GetParent() == hider then
                    frame:SetParent(blizzParent)
                end
            end)
        end
    end
    if ContainerFrameCombinedBags then ContainerFrameCombinedBags:SetParent(hider) end
end

-- One toggle per frame: the game's own bag functions call each other
local lastAction = -1
local function Claim()
    local now = GetTime()
    if now == lastAction then return false end
    lastAction = now
    return true
end

local closing = false
local function ShowBags() lastAction = GetTime() f:Show() end
local function HideBags() lastAction = GetTime() f:Hide() end
local function ToggleBags()
    if Claim() then
        if f:IsShown() then f:Hide() else f:Show() end
    end
end

-- a window closed in the middle of a resize: stop it (a hidden grip gets no mouse-up)
local function StopGrip(w)
    if w.grip:GetScript("OnUpdate") then w.grip:SetScript("OnUpdate", nil) w.SavePosition() end
end

f:HookScript("OnHide", function(self)
    -- hidden only because the whole interface is hidden (Alt+Z, a cinematic): the bags stay "open"
    if self:IsShown() then return end
    self.zOpen = nil
    self.zByBank = nil
    StopGrip(bagWin)
    PlaySound(SOUNDKIT and SOUNDKIT.IG_BACKPACK_CLOSE or 863)
    bagWin.search:ClearFocus()
    if not closing then
        closing = true
        CloseAllBags() -- keep the game's idea of "bags open" in step with ours
        closing = false
    end
end)

bankWin.f:HookScript("OnHide", function(self)
    if self:IsShown() then return end
    self.zOpen = nil
    self.zByBank = nil
    StopGrip(bankWin)
    PlaySound(SOUNDKIT and SOUNDKIT.IG_BACKPACK_CLOSE or 863)
    bankWin.search:ClearFocus()
    -- closing the bank window at the banker ends the talk with the banker (as the game's bank window does)
    if atBank and not db.blizzBank and CloseBank then CloseBank() end
    if f:IsShown() then UpdateBagFooter() end -- the Bank button goes dark
end)

hooksecurefunc("OpenAllBags", ShowBags)
-- (frame: the window that asks, a merchant or the bank. The game closes nothing when the bags were already open
-- before that window: then ours stay open too)
hooksecurefunc("CloseAllBags", function(frame)
    if closing or (frame and IsAnyBagOpen and IsAnyBagOpen()) then return end
    HideBags()
end)
hooksecurefunc("ToggleAllBags", ToggleBags)
hooksecurefunc("ToggleBackpack", ToggleBags)
if OpenBackpack then hooksecurefunc("OpenBackpack", ShowBags) end
hooksecurefunc("ToggleBag", function(bag)
    if not bag then return end
    if bag == ns.KEYRING then
        -- the keyring button: opens the bags with the Keyring section open, or closes them
        if not Claim() then return end
        local key = "bag" .. bag
        local folded = db.collapsed[key] and db.view ~= "plain" and not viewKey
        if folded then db.collapsed[key] = nil end
        if not f:IsShown() then
            -- through the game, so it knows the bags are open and B then closes them (its own keyring
            -- window first: with any bag window open it would open nothing)
            CloseBag(bag)
            OpenAllBags()
        elseif folded and ns.HasKeys() then
            Layout()
        else
            f:Hide()
        end
    elseif bag >= 0 and bag <= NUM_BAGS then
        ToggleBags()
    end
end)

---------------------------------------------------------------------------
-- The bank window
-- The game's bank window is kept out of sight while Bags QoL shows the bank (Options can bring it back).
-- It still opens and closes as usual, only inside a hidden parent, so the game's bank keeps working.
---------------------------------------------------------------------------
local bankParent = BankFrame and BankFrame:GetParent() or UIParent

-- The game's bank window is kept open but invisible (fully transparent and shrunk to a dot, so it
-- can't catch the mouse), not inside a hidden frame: that way its own code keeps running, and the
-- question it asks when you buy a bag slot shows the right price.
hider.bank = CreateFrame("Frame", nil, UIParent)
hider.bank:SetAllPoints()
hider.bank:SetAlpha(0)
hider.bank:SetScale(0.01)

local function HideBlizzardBank(hide)
    if not BankFrame or InCombatLockdown() then return end
    local want = hide and hider.bank or bankParent
    if BankFrame:GetParent() ~= want then BankFrame:SetParent(want) end
end
ns.HideBlizzardBank = HideBlizzardBank

local function ShowBank()
    bankWin.f:Show()
end

local function ToggleBank()
    if bankWin.f:IsShown() then bankWin.f:Hide() else ShowBank() end
end

bankButton:SetScript("OnClick", function()
    PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841)
    ToggleBank()
end)

function ns.ApplyBankChoice()
    local ours = not db.blizzBank
    HideBlizzardBank(ours)
    if atBank then
        if ours then
            ShowBank()
        else
            bankWin.f.zByBank = nil
            -- (hiding our window would close the bank: it is only hidden when you leave the banker)
        end
        Refresh(true)
    end
end

local function BankOpened()
    atBank = true
    if db.blizzBank then
        QueueRefresh() -- the bags are still read, and the bank saved
        return
    end
    HideBlizzardBank(true)
    -- opened by the banker: they close again when you walk away
    if not bankWin.f:IsShown() then bankWin.f.zByBank = true end
    if not f:IsShown() then f.zByBank = true end
    dirty = true
    if bankWin.f:IsShown() then Refresh(true) else ShowBank() end
    if not f:IsShown() then OpenAllBags() end
end

local function BankClosed()
    atBank = false
    RestoreBlizzardBank()
    if bankWin.f:IsShown() then
        if bankWin.f.zByBank then bankWin.f:Hide() else Refresh() end
    end
    if f:IsShown() and f.zByBank then CloseAllBags() end
    ns.UpdateOverview() -- (the bank is from a moment ago now, no longer live)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("ITEM_LOCK_CHANGED")
events:RegisterEvent("BAG_UPDATE_COOLDOWN")
events:RegisterEvent("PLAYER_MONEY")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_CLOSED")
events:RegisterEvent("MERCHANT_UPDATE")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("LOOT_READY")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")
events:RegisterEvent("QUEST_TURNED_IN")
-- the bank (some of these don't exist on every client)
for _, ev in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED",
        "PLAYERBANKBAGSLOTS_CHANGED", "PLAYERREAGENTBANKSLOTS_CHANGED", "BANK_TABS_CHANGED",
        "BANK_TAB_SETTINGS_UPDATED", "CURRENCY_DISPLAY_UPDATE" }) do
    pcall(events.RegisterEvent, events, ev)
end

local function PlaceWindow(w, defaultPoint, x, y)
    local p = db[w.posKey]
    w.f:ClearAllPoints()
    if p then
        w.f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        w.f:SetPoint(defaultPoint, UIParent, defaultPoint, x, y)
    end
end

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            ns.NewsLoaded(BagsQoLDB == nil and BagsQoLCharDB == nil) -- (before anything is created)
            BagsQoLCharDB = BagsQoLCharDB or {}
            db = BagsQoLCharDB
            db.manual = db.manual or {}
            db.view = db.view or "sections"
            db.collapsed = db.collapsed or {}
            db.newItems = db.newItems or {}
            ns.ApplyLook()
        end
    elseif event == "PLAYER_LOGIN" then
        f:SetScale(1)
        db.scale = nil -- (the old zoom grip)
        PlaceWindow(bagWin, "BOTTOMRIGHT", -60, 110)
        PlaceWindow(bankWin, "TOPLEFT", 40, -110)
        HideBlizzardBags()
        HideBlizzardBank(not db.blizzBank)
        C_Timer.After(4, ns.NewsAtLogin)
        pcall(ns.SetupMail)
        -- your bags, for your other characters to see (once the game has loaded them)
        C_Timer.After(5, function()
            pcall(ns.PriceBook) -- (first: it brings together what older versions saved under other names)
            pcall(SaveBagsCopy, true)
        end)
    elseif event == "PLAYER_LOGOUT" then
        pcall(SaveBagsCopy, true)
    elseif event == "BANKFRAME_OPENED" then
        if viewKey then ns.SetView(nil) end -- at the banker: your own bank, live
        BankOpened()
    elseif event == "BANKFRAME_CLOSED" then
        BankClosed()
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        if f:IsShown() then UpdateBagFooter() end
    elseif event == "PLAYER_MONEY" then
        if f:IsShown() then UpdateBagFooter() end
        ns.UpdateOverview()
    elseif event == "LOOT_READY" then
        -- Options: loot everything at once, with or without Shift
        if db and db.fastLoot then
            for i = GetNumLootItems(), 1, -1 do
                local locked = select(6, GetLootSlotInfo(i))
                if not locked then LootSlot(i) end
            end
        end
    elseif event == "MERCHANT_SHOW" then
        atMerchant = true
        if viewKey then ns.SetView(nil) end -- selling: your own bags
        SnapBuyback()
        QueueRefresh()
        C_Timer.After(0.3, ns.AutoSell)
    elseif event == "MERCHANT_UPDATE" then
        -- the Buyback tab changed: remember it (for buybacks) and update Buy back
        SnapBuyback()
        if f:IsShown() then UpdateBagFooter() end
    elseif event == "MERCHANT_CLOSED" then
        atMerchant = false
        wipe(lastBatch) -- Buy back works only during the same visit
        if f:IsShown() then UpdateBagFooter() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- only for items in our bags that were still loading
        if arg1 and pending[arg1] then
            pending[arg1] = nil
            QueueRefresh()
        elseif arg1 and arg2 and (ns.late[arg1] or 5) < 5 then
            ns.late[arg1] = ns.late[arg1] + 1
            QueueRefresh()
        end
    elseif event == "BAG_UPDATE_COOLDOWN" then
        if AnyShown() then UpdateCooldowns() end
    elseif event == "ITEM_LOCK_CHANGED" then
        if arg1 and arg2 then UpdateLock(arg1, arg2) end
    elseif event == "SKILL_LINES_CHANGED" or event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
        ns.ForgetContext()
        QueueRefresh()
    else -- BAG_UPDATE_DELAYED, bank changes, quests accepted or removed
        QueueRefresh()
    end
end)

---------------------------------------------------------------------------
-- /qb perf: measures where the time goes. Type it, hover your items, type it again.
-- Nothing is measured until you start it, and everything goes back as it was when you stop.
---------------------------------------------------------------------------
local perf -- nil, or { started, stats = { [label] = { n, total, max } }, saved = {...} }
local PerfStart, PerfStop
do -- (Lua allows only 200 locals at the top of a file)
local clock = debugprofilestop

local function Note(label, ms)
    local s = perf.stats[label]
    if not s then s = { 0, 0, 0 }; perf.stats[label] = s end
    s[1], s[2] = s[1] + 1, s[2] + ms
    if ms > s[3] then s[3] = ms end
end

local function Timed(label, fn)
    return function(...)
        local t0 = clock()
        local a, b2, c = fn(...)
        if perf then Note(label, clock() - t0) end
        return a, b2, c
    end
end

local frameWatch = CreateFrame("Frame")
frameWatch:Hide()
frameWatch:SetScript("OnUpdate", function(_, elapsed)
    if not perf then return end
    local hovering = GameTooltip:IsShown() and GameTooltip:GetOwner() and GameTooltip:GetOwner().zEntry ~= nil
    local key = hovering and "frames while hovering an item" or "frames otherwise"
    Note(key, elapsed * 1000)
end)

function PerfStart()
    perf = { started = GetTime(), stats = {}, saved = { buttons = {} } }
    -- the whole hover: the game's tooltip plus every addon that adds lines
    for _, list in pairs(buttons) do
        for _, b in pairs(list) do
            local enter, update = b:GetScript("OnEnter"), b.zThrottled
            perf.saved.buttons[b] = { enter, update }
            if enter then b:SetScript("OnEnter", Timed("hover: whole tooltip, all addons", enter)) end
            if update then b.zThrottled = Timed("tooltip refresh while hovering, all addons", update) end
            if b:GetScript("OnUpdate") then b:SetScript("OnUpdate", b.zThrottled) end
        end
    end
    perf.saved.layout, perf.saved.scan, perf.saved.lines = Layout, Scan, AddVerdictLines
    perf.saved.event = events:GetScript("OnEvent")
    Layout = Timed("Bags QoL: drawing the windows", Layout)
    Scan = Timed("Bags QoL: reading the bags", Scan)
    AddVerdictLines = Timed("Bags QoL: its tooltip lines", AddVerdictLines)
    events:SetScript("OnEvent", Timed("Bags QoL: game events", perf.saved.event))
    frameWatch:Show()
    print("|cffd4a84bBags QoL|r: measuring - now hover your items (with the auction house open), then type |cffffd140/qb perf|r again.")
end

function PerfStop()
    local p = perf
    perf = nil
    frameWatch:Hide()
    for b, s in pairs(p.saved.buttons) do
        b:SetScript("OnEnter", s[1])
        b.zThrottled = s[2]
        -- the refresh runs only while the mouse is on the button
        b:SetScript("OnUpdate", (s[2] and b:IsMouseOver()) and s[2] or nil)
    end
    Layout, Scan, AddVerdictLines = p.saved.layout, p.saved.scan, p.saved.lines
    events:SetScript("OnEvent", p.saved.event)
    print(("|cffd4a84bBags QoL|r: %d seconds measured (times in milliseconds: count, average, worst):"):format(math.floor(GetTime() - p.started)))
    local labels = {}
    for label in pairs(p.stats) do labels[#labels + 1] = label end
    table.sort(labels, function(a, b) return p.stats[a][2] > p.stats[b][2] end)
    for _, label in ipairs(labels) do
        local s = p.stats[label]
        print(("  %s: %d, %.1f, %.1f"):format(label, s[1], s[2] / s[1], s[3]))
    end
end
end -- (do)

---------------------------------------------------------------------------
-- /bagsqol and /qb
---------------------------------------------------------------------------
SLASH_BAGSQOL1 = "/bagsqol"
SLASH_BAGSQOL2 = "/qb"
SlashCmdList.BAGSQOL = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "reset" then
        db.pos, db.width, db.height = nil, nil, nil
        db.bankPos, db.bankWidth, db.bankHeight = nil, nil, nil
        PlaceWindow(bagWin, "BOTTOMRIGHT", -60, 110)
        PlaceWindow(bankWin, "TOPLEFT", 40, -110)
        Layout()
        ns.PlacePanels()
        print("|cffd4a84bBags QoL|r: windows moved back to their place and size.")
    elseif msg == "clear" then
        wipe(db.manual)
        print("|cffd4a84bBags QoL|r: all labels you set by hand are gone (your favorites stay: Alt+click one to remove it).")
        QueueRefresh()
    elseif msg == "perf" then
        if perf then PerfStop() else PerfStart() end
    elseif msg:match("^room") then
        -- /qb room 20: Make Room starts at 20 free slots (handy to try it with empty bags); /qb room 0: off
        local n = tonumber(msg:match("^room%s+(%d+)"))
        if n then
            db.roomAt = n
            ns.UpdateBarCount()
            print(("|cffd4a84bBags QoL|r: Make Room %s."):format(n > 0 and ("starts at " .. n .. " free slots") or "is off"))
            Refresh()
        else
            print(("|cffd4a84bBags QoL|r: Make Room starts at %d free slots. Change it with /qb room <number> (0 = off)."):format(RoomAt()))
        end
    elseif msg == "bank" then
        ToggleBank()
    elseif msg == "overview" then
        ns.ToggleOverview()
    elseif msg == "look" then
        ns.ToggleAppearance()
    elseif msg == "new" or msg == "news" then
        ns.ToggleNews()
    elseif msg == "bankinfo" then
        -- what this client calls the bank's containers (to check the bank works here)
        local parts = {}
        for _, bag in ipairs(BankBags()) do
            local inv = BagInvSlot(bag)
            parts[#parts + 1] = ("%d:%d%s"):format(bag, NumSlots(bag), inv and ("(slot " .. inv .. ")") or "")
        end
        local saved = SavedBank()
        print(("|cffd4a84bBags QoL|r: bank containers (id:slots) %s. Tabs: %s. At the banker: %s. Saved copy: %s."):format(
            table.concat(parts, " "), USES_TABS and "yes" or "no", atBank and "yes" or "no",
            saved and (#(saved.slots or {}) .. " items, " .. Ago(saved.t)) or "none"))
    elseif msg == "help" then
        print("|cffd4a84bBags QoL|r: /qb opens the bags, /qb bank opens the bank, /qb overview shows what your things are worth, /qb look changes theme, colors and opacity, /qb new shows what's new, /qb reset moves the windows back, /qb clear removes the labels you set by hand, /qb perf measures what is slow.")
    else
        if f:IsShown() then CloseAllBags() else OpenAllBags() end -- through the game, so B stays in step
    end
end

---------------------------------------------------------------------------
-- The mail panel, beside the game's Send Mail page: what your other characters can use of what you carry (the items
-- Bags QoL labels "mail it"). Prepare fills in the name and attaches the items; you check and press Send yourself.
-- (all in one function: Lua allows only 200 locals at the top of a file)
---------------------------------------------------------------------------
function ns.SetupMail()
    local parent = SendMailFrame
    if ns.mailPanel or not (parent and MailFrame and SendMailNameEditBox and PickupSlot
        and ClickSendMailItemButton and HasSendMailItem) then return end
    local W, PADM, LINES = 280, 12, 5
    local MAX = ATTACHMENTS_MAX_SEND or 12
    local p = CreateFrame("Frame", "BagsQoLMailPanel", parent, BackdropTemplateMixin and "BackdropTemplate")
    ns.mailPanel = p
    p:Hide()
    p:SetWidth(W)
    p:SetClampedToScreen(true)
    p:EnableMouse(true)
    ns.PaintPanel(p)
    ns.PanelHeader(p, "Mail to your characters")
    local sub = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", PADM, -40)
    sub:SetText("What your other characters can use")
    sub:SetTextColor(0.6, 0.6, 0.6)
    local note = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetWidth(W - PADM * 2)
    note:SetJustifyH("LEFT")
    local rows = {}
    local job -- the mail being prepared: { key, to, name, list = { { bag, slot, id, count } }, at, slot, since, done }

    local function Say(text, bad)
        note:SetText(text or "")
        if bad then note:SetTextColor(1, 0.5, 0.35) else note:SetTextColor(0.85, 0.85, 0.85) end
    end

    -- { { key, name, class, items = { { id, name, n, prof } }, slots = { { bag, slot, id, count, locked } } }, ... }
    local function Recipients()
        ns.BeginScan()
        local bags, out, byKey = {}, {}, {}
        ReadBags(bags, BAG_IDS, function(bag) return bag > 0 end)
        for _, e in ipairs(bags) do
            local to, info = e.mailTo, e.info
            if to then
                local r = byKey[to.key]
                if not r then
                    local c = BagsQoLDB.chars[to.key] or {}
                    r = { key = to.key, first = c.name, surname = c.realm, class = c.class, items = {}, byID = {}, slots = {} }
                    r.name = c.realm and c.realm ~= "" and (c.name .. " " .. c.realm) or c.name or to.key
                    byKey[to.key] = r
                    out[#out + 1] = r
                end
                local n = info.stackCount or 1
                local it = r.byID[info.itemID]
                if not it then
                    it = { id = info.itemID, name = e.name, n = 0, prof = to.prof }
                    r.byID[info.itemID] = it
                    r.items[#r.items + 1] = it
                end
                it.n = it.n + n
                r.slots[#r.slots + 1] = { bag = e.bag, slot = e.slot, id = info.itemID, count = n, locked = info.isLocked }
            end
        end
        table.sort(out, function(a, b) return a.name < b.name end)
        return out
    end

    -- The name as the game's mail wants it, asked to the game: it lists the characters of your account. Only one whose
    -- first name AND surname are right counts (your characters can share a first name). nil: the game doesn't know it.
    local function Bare(s) return (tostring(s or ""):gsub("[%s%-']", "")) end
    local function MailName(r)
        local want = Bare(r.name)
        local A = C_AutoComplete or {}
        local Results, Known = A.GetAutoCompleteResults or GetAutoCompleteResults, A.IsRecognizedName or IsRecognizedName
        local flags = Enum and Enum.AutoCompleteEntryFlag
        local mine = flags and flags.AccountCharacter or LE_AUTOCOMPLETE_FLAG_ACCOUNT_CHARACTER or 128
        local found
        if Results then
            for _, text in ipairs({ r.name, r.first or r.name }) do
                local ok, list = pcall(Results, text, 50, #text, true, mine, 0)
                for _, x in ipairs(ok and type(list) == "table" and list or {}) do
                    local n = type(x) == "table" and x.name or x
                    if not found and type(n) == "string" and Bare(n) == want then found = n end
                end
                if found then break end
            end
        end
        if not found and Known and r.surname and r.surname ~= "" then
            for _, n in ipairs({ r.first .. " " .. r.surname, r.first .. "-" .. r.surname }) do
                local ok, yes = pcall(Known, n, mine, 0)
                if ok and yes and not found then found = n end
            end
        end
        return found
    end

    local function Attached()
        local n = 0
        for i = 1, MAX do if HasSendMailItem(i) then n = n + 1 end end
        return n
    end

    -- what you already put in the mail besides items and the name: money, C.O.D. or a message
    local function Begun()
        local ok, copper = pcall(MoneyInputFrame_GetCopper, SendMailMoney)
        if not ok or (copper or 0) > 0 then return "money" end
        if SendMailCODButton and SendMailCODButton:GetChecked() then return "C.O.D." end
        if SendMailBodyEditBox and SendMailBodyEditBox.GetText then
            if (SendMailBodyEditBox:GetText() or "") ~= "" then return "a message" end
        elseif MailEditBox and MailEditBox.GetInputText and (MailEditBox:GetInputText() or "") ~= "" then return "a message" end
    end

    local Update
    local wrote -- the last name Prepare wrote: that one it may replace, never one you typed

    local function Stop(text, bad)
        job = nil
        Say(text, bad)
        Update()
    end

    -- one item at a time: the next one goes only when the game shows this one attached
    local function Step()
        local j = job
        if not j then return end
        if not p:IsVisible() then job = nil return end
        if SendMailNameEditBox:GetText() ~= j.box then return Stop("Stopped: the name was changed.", true) end
        if j.slot then
            if HasSendMailItem(j.slot) then
                j.slot, j.done = nil, j.done + 1
            elseif GetTime() - j.since > 2 then
                return Stop("The game refused an item. Check what is attached before you send.", true)
            else
                return C_Timer.After(0.05, Step)
            end
        end
        local free
        for i = 1, MAX do if not HasSendMailItem(i) then free = i break end end
        local x = j.list[j.at]
        while x do -- (skip what moved or changed in the meantime)
            local cur = SlotInfo(x.bag, x.slot)
            if cur and cur.itemID == x.id and (cur.stackCount or 1) == x.count and not cur.isLocked and not cur.isBound then break end
            j.at = j.at + 1
            x = j.list[j.at]
        end
        if not x or not free then
            local left = x and #j.list - j.at + 1 or 0
            local text = j.done == 0 and "Nothing to attach." or j.to and ("Ready for %s. Check it, then press Send."):format(j.name)
                or ("The game doesn't list %s: write the name yourself, then press Send."):format(j.name)
            if left > 0 then text = text .. (" %d more: press Prepare again after sending."):format(left) end
            return Stop(text, j.done == 0 or not j.to)
        end
        if GetCursorInfo() then return Stop("Stopped: something is on your mouse pointer.", true) end
        j.at = j.at + 1
        PickupSlot(x.bag, x.slot)
        local kind, id = GetCursorInfo()
        if kind ~= "item" or id ~= x.id then
            ClearCursor()
            return Stop("Stopped: your bags changed. Press Prepare again.", true)
        end
        ClickSendMailItemButton(free)
        if GetCursorInfo() then
            ClearCursor()
            return Stop("The game refused an item. Check what is attached before you send.", true)
        end
        j.slot, j.since = free, GetTime()
        C_Timer.After(0.05, Step)
    end

    local function Prepare(key)
        if job then return end
        local r
        for _, x in ipairs(Recipients()) do if x.key == key then r = x end end
        if not r then return Update() end
        local to, box = MailName(r), SendMailNameEditBox:GetText() or ""
        local same = Bare(box) == Bare(r.name)
        if not to and same then to = box end -- (the game doesn't list it, but you wrote it yourself)
        -- never into a mail you already began: it could go to the wrong one, or take your money with it
        if Attached() > 0 and not same then
            return Say("There is already something attached: send it or take it out first.", true)
        end
        if box ~= "" and not same and box ~= wrote then
            return Say("Another name is already written: send that mail or clear the name first.", true)
        end
        local begun = Begun()
        if begun then return Say(("This mail already has %s in it: send it or clear it first."):format(begun), true) end
        if GetCursorInfo() then return Say("Put down what is on your mouse pointer first.", true) end
        local list = {}
        for _, s in ipairs(r.slots) do if not s.locked then list[#list + 1] = s end end
        SendMailNameEditBox:SetText(to or "")
        SendMailNameEditBox:ClearFocus()
        wrote = to
        Say("Attaching...")
        -- (the subject: the game writes the first item's name there)
        job = { to = to, box = SendMailNameEditBox:GetText(), name = r.name, list = list, at = 1, done = 0 }
        Update()
        Step()
    end

    local function Row(i)
        local row = rows[i]
        if row then return row end
        row = CreateFrame("Frame", nil, p)
        row:SetWidth(W - PADM * 2)
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.name:SetPoint("TOPLEFT", 0, -7)
        row.name:SetPoint("RIGHT", row, "RIGHT", -74, 0)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.items = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.items:SetPoint("TOPLEFT", 0, -27)
        row.items:SetWidth(W - PADM * 2)
        row.items:SetJustifyH("LEFT")
        row.items:SetTextColor(0.75, 0.75, 0.75)
        row.button = FlatButton(row, "Prepare", 70)
        row.button:SetPoint("TOPRIGHT", 0, -3)
        row.button.tip = "Writes the name and attaches these items (12 at most in one mail). You check it and press Send."
        row.button:SetScript("OnClick", function(self) Prepare(self.zKey) end)
        local line = row:CreateTexture(nil, "BACKGROUND")
        line:SetTexture("Interface\\Buttons\\WHITE8X8")
        line:SetPoint("TOPLEFT")
        line:SetPoint("TOPRIGHT")
        ns.Rule(line)
        ns.PaintTexture(line, "border", 0.5)
        rows[i] = row
        return row
    end

    Update = function()
        if not parent:IsVisible() or not db or db.hideMail then p:Hide() return end
        local list = Recipients()
        -- (the note stays to be read, also when everything went)
        if #list == 0 and not job and (note:GetText() or "") == "" then p:Hide() return end
        local y = -58
        for i, r in ipairs(list) do
            local row = Row(i)
            row.name:SetText(r.name)
            local cc = r.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[r.class]
            if cc then row.name:SetTextColor(cc.r, cc.g, cc.b) else row.name:SetTextColor(0.9, 0.9, 0.9) end
            local text = {}
            for k = 1, math.min(#r.items, #r.items > LINES and LINES - 1 or LINES) do
                local it = r.items[k]
                text[k] = ("%d %s (%s)"):format(it.n, it.name, it.prof or "")
            end
            if #r.items > LINES then text[#text + 1] = ("and %d more"):format(#r.items - LINES + 1) end
            row.items:SetText(table.concat(text, "\n"))
            row.button.zKey = r.key
            local free = false
            for _, s in ipairs(r.slots) do if not s.locked then free = true end end
            row.button:SetShown(free and not job)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", PADM, y)
            local h = 27 + math.max(12, row.items:GetStringHeight() or 12) + 8
            row:SetHeight(h)
            row:Show()
            y = y - h
        end
        for i = #list + 1, #rows do rows[i]:Hide() end
        note:ClearAllPoints()
        note:SetPoint("TOPLEFT", PADM, y - 2)
        local nh = (note:GetText() or "") ~= "" and (note:GetStringHeight() or 12) + 8 or 0
        p:SetHeight(-y + nh + PADM - 4)
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 6, 0)
        p:Show()
    end

    -- many events in a row make one update
    local queued = false
    local function Queue()
        if queued or not parent:IsVisible() then return end
        queued = true
        C_Timer.After(0.2, function() queued = false Update() end)
    end
    ns.UpdateMail = Queue
    parent:HookScript("OnShow", function() Say("") Queue() end)
    parent:HookScript("OnHide", function() job = nil Say("") p:Hide() end)
    local ev = CreateFrame("Frame")
    for _, name in ipairs({ "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "GET_ITEM_INFO_RECEIVED", "MAIL_SEND_SUCCESS", "MAIL_FAILED" }) do
        pcall(ev.RegisterEvent, ev, name)
    end
    ev:SetScript("OnEvent", function(_, event)
        if not parent:IsVisible() then return end
        if event == "MAIL_SEND_SUCCESS" then Say("Sent.")
        elseif event == "MAIL_FAILED" then Say("The mail was not sent.", true) end
        Queue()
    end)
    if parent:IsVisible() then Queue() end
end
