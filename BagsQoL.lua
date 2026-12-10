-- Bags QoL: one bag window, items in sections (Keep, Quest, Auction, Disenchant, Sell).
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

---------------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------------
local f = CreateFrame("Frame", "BagsQoLFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate")
f:Hide()
f:SetFrameStrata("HIGH")
f:SetToplevel(true)
f:SetClampedToScreen(true)
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
f:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
f:SetBackdropBorderColor(0.60, 0.48, 0.25, 0.9)
tinsert(UISpecialFrames, "BagsQoLFrame")

-- header band
local band = f:CreateTexture(nil, "BACKGROUND", nil, 1)
band:SetPoint("TOPLEFT", 1, -1)
band:SetPoint("TOPRIGHT", -1, -1)
band:SetHeight(HEADER - 8)
band:SetTexture("Interface\\Buttons\\WHITE8X8")
band:SetVertexColor(0.12, 0.10, 0.08, 0.9)
local line = f:CreateTexture(nil, "BORDER")
line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
line:SetHeight(1)
line:SetTexture("Interface\\Buttons\\WHITE8X8")
line:SetVertexColor(0.60, 0.48, 0.25, 0.6)

local icon = f:CreateTexture(nil, "ARTWORK")
icon:SetSize(34, 34)
icon:SetPoint("TOPLEFT", 10, -10)
icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -1)
title:SetText("Bags QoL")

local subtitle = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
subtitle:SetTextColor(0.75, 0.75, 0.75)

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", 2, 2)

f:SetScript("OnDragStart", function(self) self:StartMoving() end)
f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, rel, x, y = self:GetPoint()
    db.pos = { point, rel, x, y }
end)
-- (the corner grip that resizes the window is made with the footer, below)

-- small flat button
local function FlatButton(text, width)
    local b = CreateFrame("Button", nil, f, BackdropTemplateMixin and "BackdropTemplate")
    b:SetSize(width, 20)
    b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    b:SetBackdropColor(0.15, 0.13, 0.10, 0.95)
    b:SetBackdropBorderColor(0.60, 0.48, 0.25, 0.7)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b:SetScript("OnEnter", function(self)
        self:SetBackdropColor(0.25, 0.21, 0.14, 0.95)
        if self.tip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        self:SetBackdropColor(0.15, 0.13, 0.10, 0.95)
        GameTooltip:Hide()
    end)
    return b
end

local viewButton = FlatButton("Sections", 70)
viewButton:SetPoint("TOPRIGHT", -30, -10)
viewButton.tip = "Switch between sections and the plain bag order."

local sortButton
if SortBagsFn then
    sortButton = FlatButton("Sort", 50)
    sortButton:SetPoint("RIGHT", viewButton, "LEFT", -4, 0)
    sortButton.tip = "Let the game tidy your bags."
    sortButton:SetScript("OnClick", function()
        PlaySound(SOUNDKIT and SOUNDKIT.UI_BAG_SORTING_01 or 852)
        SortBagsFn()
    end)
end

---------------------------------------------------------------------------
-- Options menu: a small panel under the header with on/off switches
---------------------------------------------------------------------------
local optionsButton = FlatButton("Options", 60)
optionsButton:SetPoint("RIGHT", sortButton or viewButton, "LEFT", -4, 0)
optionsButton.tip = "Bags QoL options."

local options = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate")
options:SetFrameLevel(f:GetFrameLevel() + 20)
options:SetPoint("TOPRIGHT", optionsButton, "BOTTOMRIGHT", 0, -4)
options:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
options:SetBackdropColor(0.07, 0.07, 0.09, 0.98)
options:SetBackdropBorderColor(0.60, 0.48, 0.25, 0.9)
options:EnableMouse(true)
options:Hide()

local OPTION_LIST = {
    { key = "autoSellGrey", label = "Auto-sell grey items at merchants",
      tip = "When you open a merchant, grey (poor quality) items are sold for you." },
    { key = "fastLoot", label = "Loot everything at once (Shift or not)",
      tip = "When a loot window opens, everything is picked up right away, whether you hold Shift or not. Items that ask for confirmation (bind on pickup) still ask. Locked items (group loot rolls) are left alone." },
    { key = "autoSellAll", label = "Auto-sell everything in Sell",
      tip = "When you open a merchant, every item in the Sell section is sold for you. Blue and better items are never sold unless you marked them Sell yourself." },
}

local switches = {}
local function UpdateSwitches()
    for _, sw in ipairs(switches) do
        local on = db and db[sw.key] and true or false
        sw.fill:SetShown(on)
        sw.label:SetTextColor(on and 1 or 0.75, on and 1 or 0.75, on and 1 or 0.75)
    end
end

for i, opt in ipairs(OPTION_LIST) do
    local row = CreateFrame("Button", nil, options)
    row:SetSize(250, 20)
    row:SetPoint("TOPLEFT", 10, -8 - (i - 1) * 22)
    -- a minimal switch: a thin square, filled when on
    local box = row:CreateTexture(nil, "ARTWORK")
    box:SetSize(12, 12)
    box:SetPoint("LEFT")
    box:SetTexture("Interface\\Buttons\\WHITE8X8")
    box:SetVertexColor(0.60, 0.48, 0.25, 0.9)
    local inner = row:CreateTexture(nil, "ARTWORK", nil, 1)
    inner:SetPoint("TOPLEFT", box, 1, -1)
    inner:SetPoint("BOTTOMRIGHT", box, -1, 1)
    inner:SetTexture("Interface\\Buttons\\WHITE8X8")
    inner:SetVertexColor(0.07, 0.07, 0.09, 1)
    local fill = row:CreateTexture(nil, "ARTWORK", nil, 2)
    fill:SetPoint("TOPLEFT", box, 3, -3)
    fill:SetPoint("BOTTOMRIGHT", box, -3, 3)
    fill:SetTexture("Interface\\Buttons\\WHITE8X8")
    fill:SetVertexColor(0.85, 0.68, 0.30, 1)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", box, "RIGHT", 8, 0)
    label:SetText(opt.label)
    row:SetScript("OnClick", function()
        db[opt.key] = not db[opt.key] or nil
        PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
        UpdateSwitches()
    end)
    row:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(opt.label, 1, 1, 1)
        GameTooltip:AddLine(opt.tip, 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    switches[#switches + 1] = { key = opt.key, fill = fill, label = label }
end
options:SetSize(270, 16 + #OPTION_LIST * 22)

optionsButton:SetScript("OnClick", function()
    options:SetShown(not options:IsShown())
    UpdateSwitches()
end)
f:HookScript("OnHide", function() options:Hide() end)

-- search box
local search = CreateFrame("EditBox", "BagsQoLSearch", f, "InputBoxTemplate")
search:SetSize(150, 18)
search:SetPoint("TOPRIGHT", -34, -36)
search:SetAutoFocus(false)
local searchHint = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
searchHint:SetPoint("LEFT", 2, 0)
searchHint:SetText("Search...")
search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

-- footer: money and Sell all
local money = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
money:SetPoint("BOTTOMLEFT", PAD + 16, 11)

-- Corner grip (bottom left): drag it to make the window wider/narrower and taller/shorter.
-- The items rearrange to the width; when they don't fit in the height, the mouse wheel scrolls them.
-- The top-right corner stays where it is.
local MIN_W, MIN_H = 330, 220
local SCROLLBAR = 8 -- room on the right for the scroll bar
local grip = CreateFrame("Button", nil, f)
grip:SetSize(16, 16)
grip:SetPoint("BOTTOMLEFT", 3, 3)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
-- the game's grip points to the bottom right: mirror it
for _, tex in ipairs({ grip:GetNormalTexture(), grip:GetHighlightTexture(), grip:GetPushedTexture() }) do
    tex:SetTexCoord(1, 0, 0, 1)
end

local function SavePosition()
    local point, _, rel, x, y = f:GetPoint()
    db.pos = { point, rel, x, y }
end

local function CursorUI()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    return x / s, y / s
end

grip:SetScript("OnMouseDown", function(self)
    -- pin the window by its top-right corner
    self.right, self.top = f:GetRight(), f:GetTop()
    f:ClearAllPoints()
    f:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", self.right, self.top)
    self:SetScript("OnUpdate", function(g)
        -- the button was released outside the grip, or the window closed: stop
        if not IsMouseButtonDown("LeftButton") then
            g:SetScript("OnUpdate", nil)
            SavePosition()
            return
        end
        local x, y = CursorUI()
        local w = math.floor(math.max(MIN_W, math.min(UIParent:GetWidth(), g.right - x)))
        local h = math.floor(math.max(MIN_H, math.min(UIParent:GetHeight(), g.top - y)))
        if w ~= db.width or h ~= db.height then
            db.width, db.height = w, h
            ns.Layout()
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

local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetPoint("BOTTOMRIGHT", -PAD, 12)
hint:SetText("Alt+click an item to change its label")

local sellButton = FlatButton("Sell all", 140)
sellButton:SetPoint("BOTTOMRIGHT", -PAD, 8)
sellButton:Hide()

-- the area that holds sections and items: it scrolls with the mouse wheel when the window is too short
local scroll = CreateFrame("ScrollFrame", nil, f)
scroll:SetPoint("TOPLEFT", PAD, -HEADER)
scroll:SetPoint("BOTTOMRIGHT", -PAD - SCROLLBAR, FOOTER)
local content = CreateFrame("Frame", nil, scroll)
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
thumb:SetVertexColor(0.60, 0.48, 0.25, 0.8)

local function UpdateScroll()
    local viewH = scroll:GetHeight()
    local contentH = content:GetHeight()
    local maxScroll = math.max(0, contentH - viewH)
    local cur = math.min(scroll:GetVerticalScroll(), maxScroll)
    scroll:SetVerticalScroll(cur)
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
    UpdateScroll()
end)

---------------------------------------------------------------------------
-- Section headers
---------------------------------------------------------------------------
local headers = {}
local function GetHeader(i)
    local h = headers[i]
    if h then return h end
    h = CreateFrame("Frame", nil, content)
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
        db.collapsed[self.key] = (not db.collapsed[self.key]) or nil
        PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
        ns.Layout()
    end)
    h:SetScript("OnEnter", function(self) self.label:SetAlpha(0.75) end)
    h:SetScript("OnLeave", function(self) self.label:SetAlpha(1) end)
    h.bar = h:CreateTexture(nil, "ARTWORK")
    h.bar:SetPoint("LEFT", h.toggle, "RIGHT", 6, 0)
    h.bar:SetSize(3, 14)
    h.bar:SetTexture("Interface\\Buttons\\WHITE8X8")
    h.label = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h.label:SetPoint("LEFT", h.bar, "RIGHT", 6, 0)
    h.value = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h.value:SetPoint("RIGHT")
    h.value:SetTextColor(0.85, 0.85, 0.85)
    h.rule = h:CreateTexture(nil, "BACKGROUND")
    h.rule:SetPoint("BOTTOMLEFT", 0, -1)
    h.rule:SetPoint("BOTTOMRIGHT", 0, -1)
    h.rule:SetHeight(1)
    h.rule:SetTexture("Interface\\Buttons\\WHITE8X8")
    headers[i] = h
    return h
end

---------------------------------------------------------------------------
-- Item buttons: one hidden frame per bag (its ID is the bag), one button per slot (its ID is the slot)
---------------------------------------------------------------------------
local bagFrames, buttons = {}, {}

local function BagFrame(bag)
    local p = bagFrames[bag]
    if not p then
        p = CreateFrame("Frame", nil, content)
        p:SetID(bag)
        p.GetBagID = p.GetID
        p:SetAllPoints()
        bagFrames[bag] = p
    end
    return p
end

---------------------------------------------------------------------------
-- New items: a soft pulsing glow on items that arrived in your bags, until the mouse passes over them.
-- Saved per character, so it survives a reload.
---------------------------------------------------------------------------
local function ClearNew(itemID)
    if not (itemID and db.newItems and db.newItems[itemID]) then return end
    db.newItems[itemID] = nil
    for _, list in pairs(buttons) do
        for _, b in pairs(list) do
            if b.itemID == itemID and b.newGlow then b.newGlow:Hide() b.newAnim:Stop() end
        end
    end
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

    -- The game's template refreshes the tooltip every frame, on every button, which runs every
    -- tooltip addon (Mastercraft too). Here it runs only on the button under the mouse, twice a second.
    -- the glow: the game's action-button border, added on top in gold, pulsing
    b.newGlow = b:CreateTexture(nil, "OVERLAY", nil, 4)
    b.newGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.newGlow:SetBlendMode("ADD")
    b.newGlow:SetVertexColor(1, 0.85, 0.4)
    b.newGlow:SetPoint("CENTER")
    b.newGlow:SetSize(SIZE * 1.85, SIZE * 1.85)
    b.newGlow:Hide()
    b.newAnim = b.newGlow:CreateAnimationGroup()
    b.newAnim:SetLooping("BOUNCE")
    local pulse = b.newAnim:CreateAnimation("Alpha")
    pulse:SetFromAlpha(1)
    pulse:SetToAlpha(0.35)
    pulse:SetDuration(0.8)

    local onUpdate = b:GetScript("OnUpdate")
    if not onUpdate then
        local enter = b:GetScript("OnEnter")
        b:SetScript("OnEnter", function(self, ...)
            ClearNew(self.itemID)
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
            ClearNew(self.itemID)
            self.zWait = 0
            self:SetScript("OnUpdate", self.zThrottled)
            if enter then return enter(self, ...) end
        end)
        b:SetScript("OnLeave", function(self, ...)
            self:SetScript("OnUpdate", nil)
            if leave then return leave(self, ...) end
        end)
    end

    -- label badge in the top-left corner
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

    -- Alt+click: change the label by hand
    b:HookScript("OnClick", function(self, button)
        if button == "LeftButton" and IsAltKeyDown() and self.itemID then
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
    -- the game's gold coin on items that go to the vendor
    if b.JunkIcon then b.JunkIcon:SetShown(e and e.verdict == "S" and true or false) end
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
    local isNew = info and db.newItems and db.newItems[info.itemID]
    if isNew then
        if not b.newGlow:IsShown() then b.newGlow:Show() b.newAnim:Play() end
    elseif b.newGlow:IsShown() then
        b.newGlow:Hide() b.newAnim:Stop()
    end
    -- In Sections the section already says it: letters only in the plain bag order
    local showLetter = db.view == "plain" and e and e.verdict
    ShowBadge(b, showLetter, e and e.manual)
end

---------------------------------------------------------------------------
-- Scanning
---------------------------------------------------------------------------
local entries = {}
local pending = {}  -- itemID -> true: its data is still loading
local tries = {}    -- itemID -> how many times we waited for it (some items never load)
local MAX_TRIES = 3

local function Scan(force)
    ns.BeginScan(force)
    wipe(entries)
    wipe(pending)
    for bag = 0, NUM_BAGS do
        local n = NumSlots(bag)
        local special = bag > 0 and BagFamily(bag) ~= 0
        for slot = 1, n do
            local e = { bag = bag, slot = slot, special = special }
            local info = SlotInfo(bag, slot)
            if info and info.itemID then
                e.info = info
                local isQuest = QuestInfo(bag, slot)
                local verdict, reason, value, loading = ns.Evaluate(info, isQuest)
                if loading and (tries[info.itemID] or 0) < MAX_TRIES then
                    pending[info.itemID] = true
                    tries[info.itemID] = (tries[info.itemID] or 0) + 1
                end
                local manual = db.manual[info.itemID]
                if manual and ns.VERDICT[manual] then
                    e.verdict, e.manual = manual, true
                    e.reason = "You set this label by hand (Alt+click to change)."
                    local vendor = select(11, ns.GetInfo(info.hyperlink or info.itemID)) or 0
                    local ah = ns.AuctionPrice(info.itemID)
                    e.value = (manual == "A" and ah and ah * (info.stackCount or 1)) or vendor * (info.stackCount or 1)
                else
                    e.verdict, e.reason, e.value = verdict, reason, value or 0
                end
                e.name = ns.GetInfo(info.hyperlink or info.itemID) or ""
                e.quality = info.quality or 1
            end
            entries[#entries + 1] = e
        end
        for slot = n + 1, #(buttons[bag] or {}) do
            buttons[bag][slot]:Hide()
        end
    end
    -- new items: an item whose total count went up since the last look is new
    local counts = {}
    for _, e in ipairs(entries) do
        if e.info and e.info.itemID then
            counts[e.info.itemID] = (counts[e.info.itemID] or 0) + (e.info.stackCount or 1)
        end
    end
    if db.known then -- (the very first look marks nothing)
        for id, n in pairs(counts) do
            if n > (db.known[id] or 0) then db.newItems[id] = true end
        end
    end
    for id in pairs(db.newItems) do
        if not counts[id] then db.newItems[id] = nil end -- gone from the bags
    end
    db.known = counts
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

local function Layout()
    local text = (search:GetText() or ""):lower()
    searchHint:SetShown(text == "" and not search:HasFocus())
    local y = 0
    local usedHeaders = 0
    -- columns from the window width (saved by the corner grip), 10 by default
    local frameW = db.width or (10 * SIZE + 9 * GAP + PAD * 2 + SCROLLBAR)
    local viewW = frameW - PAD * 2 - SCROLLBAR
    local cols = math.max(5, math.floor((viewW + GAP) / (SIZE + GAP)))
    local width = cols * SIZE + (cols - 1) * GAP
    local xoff = math.floor((viewW - width) / 2) -- center the grid

    -- buttons placed below are marked; the others are hidden at the end (closed sections).
    -- A button is never hidden and shown again: that would rebuild the tooltip under the mouse.
    local placed = {}

    -- returns true when the section is closed
    local function Header(label, color, valueText, key)
        usedHeaders = usedHeaders + 1
        local h = GetHeader(usedHeaders)
        local closed = key and db.collapsed[key] or false
        h.key = key
        h.toggleH:SetVertexColor(color[1], color[2], color[3], 0.9)
        h.toggleV:SetVertexColor(color[1], color[2], color[3], 0.9)
        h.toggleV:SetShown(closed)
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", xoff, -y)
        h:SetWidth(width)
        h.bar:SetVertexColor(color[1], color[2], color[3])
        h.label:SetText(label)
        h.label:SetTextColor(color[1], color[2], color[3])
        h.value:SetText(valueText or "")
        h.rule:SetVertexColor(color[1], color[2], color[3], 0.25)
        h:Show()
        y = y + SECTION
        return closed
    end

    local function Grid(list)
        for i, e in ipairs(list) do
            local b = GetButton(e.bag, e.slot)
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", content, "TOPLEFT", xoff + col * (SIZE + GAP), -(y + row * (SIZE + GAP)))
            UpdateButton(b, e)
            b:SetAlpha(Matches(e, text) and 1 or 0.25)
            if not b:IsShown() then b:Show() end
            placed[b] = true
        end
        if #list > 0 then
            y = y + math.ceil(#list / cols) * (SIZE + GAP) + 6
        end
    end

    if db.view == "plain" then
        Grid(entries)
    else
        local groups, empty, special = {}, {}, {}
        for _, k in ipairs(ns.ORDER) do groups[k] = {} end
        for _, e in ipairs(entries) do
            if e.special then
                special[#special + 1] = e
            elseif not e.info then
                empty[#empty + 1] = e
            else
                local g = groups[e.verdict] or groups.K
                g[#g + 1] = e
            end
        end
        for _, k in ipairs(ns.ORDER) do
            local list = groups[k]
            if #list > 0 then
                SortItems(list)
                local v = ns.VERDICT[k]
                local total = 0
                for _, e in ipairs(list) do total = total + (e.value or 0) end
                local valueText = ("%d item%s"):format(#list, #list == 1 and "" or "s")
                if total > 0 and k ~= "K" and k ~= "Q" then valueText = valueText .. "  ·  " .. ns.Money(total) end
                if not Header(v.label, v.color, valueText, k) then Grid(list) end
            end
        end
        -- every special bag (Soul Pouch, Herb Pouch, Enchanting Bag, Quiver, Ammo Pouch...) gets its own section
        local bySpecial = {}
        for _, e in ipairs(special) do
            local list = bySpecial[e.bag]
            if not list then list = {} bySpecial[e.bag] = list end
            list[#list + 1] = e
        end
        for bag = 1, NUM_BAGS do
            local list = bySpecial[bag]
            if list then
                local free = 0
                for _, e in ipairs(list) do if not e.info then free = free + 1 end end
                local family = BagFamily(bag)
                local isSoul = bit and bit.band(family, 4) ~= 0
                local color = isSoul and { 0.60, 0.40, 0.85 } or { 0.30, 0.75, 0.70 }
                if not Header(BagName(bag), color, ("%d free"):format(free), "bag" .. bag) then Grid(list) end
            end
        end
        if #empty > 0 then
            if not Header("Empty slots", { 0.55, 0.55, 0.55 }, ("%d free"):format(#empty), "empty") then Grid(empty) end
        end
    end

    for i = usedHeaders + 1, #headers do headers[i]:Hide() end
    for _, list in pairs(buttons) do
        for _, b in pairs(list) do
            if not placed[b] and b:IsShown() then b:Hide() end
        end
    end

    -- height: the one you chose with the grip, or just enough for everything (at most 80% of the screen)
    local frameH = db.height or math.min(math.max(y, SIZE) + HEADER + FOOTER, math.floor(UIParent:GetHeight() * 0.8))
    f:SetSize(frameW, frameH)
    content:SetSize(viewW, math.max(y, 1))
    hint:SetShown(frameW >= 430 and not sellButton:IsShown())
    UpdateScroll()
end
ns.Layout = Layout

---------------------------------------------------------------------------
-- Footer: money, free slots, Sell all
---------------------------------------------------------------------------
local atMerchant = false

local function SellList()
    local list, total = {}, 0
    for _, e in ipairs(entries) do
        if e.info and not e.special and e.verdict == "S" and not e.info.isLocked and not e.info.hasNoValue then
            local q = e.info.quality or 1
            if q <= 2 or e.manual then
                list[#list + 1] = e
                total = total + (e.value or 0)
            end
        end
    end
    return list, total
end

local function UpdateFooter()
    money:SetText(ns.Money(GetMoney()))
    local free, total = 0, 0
    for _, e in ipairs(entries) do
        if not e.special then
            total = total + 1
            if not e.info then free = free + 1 end
        end
    end
    subtitle:SetText(("%s  ·  %d / %d free"):format(UnitName("player"), free, total))
    viewButton.text:SetText(db.view == "plain" and "Bag order" or "Sections")
    local list, value = SellList()
    if atMerchant and #list > 0 then
        sellButton.text:SetText(("Sell all (%d)"):format(#list))
        sellButton.tip = ("Sell %d items marked S for %s."):format(#list, ns.Money(value))
        sellButton:Show()
        hint:Hide()
    else
        sellButton:Hide()
        hint:SetShown(f:GetWidth() >= 430)
    end
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
local dirty = true
-- force: also read again prices, professions and alts (otherwise at most every 30 seconds)
local function Refresh(force)
    if not f:IsShown() then dirty = true return end
    dirty = false
    Scan(force)
    Layout()
    UpdateFooter()
end
ns.Refresh = Refresh

-- Many events in a row make one refresh, at most four times a second
local refreshQueued = false
local function QueueRefresh()
    if not f:IsShown() then dirty = true return end
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.25, function()
        refreshQueued = false
        Refresh()
    end)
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
        SetItemButtonDesaturated(b, info and info.isLocked)
    end
end

-- hidden on purpose (also while the interface is hidden with Alt+Z): the next open plays the sound
hooksecurefunc(f, "Hide", function(self) self.zOpen = nil end)
f:SetScript("OnShow", function(self)
    if dirty then Refresh(true) else Layout() UpdateFooter() end
    -- no sound when it only comes back with the interface (Alt+Z)
    if not self.zOpen then PlaySound(SOUNDKIT and SOUNDKIT.IG_BACKPACK_OPEN or 862) end
    self.zOpen = true
end)

search:SetScript("OnTextChanged", function() if f:IsShown() then Layout() end end)
search:SetScript("OnEditFocusGained", function() searchHint:Hide() end)
search:SetScript("OnEditFocusLost", function(self) searchHint:SetShown((self:GetText() or "") == "") end)

viewButton:SetScript("OnClick", function()
    db.view = db.view == "plain" and "sections" or "plain"
    Layout()
    UpdateFooter()
end)

-- Alt+click order: auto -> Keep -> Sell -> Disenchant -> Auction -> auto
local CYCLE = { K = "S", S = "D", D = "A", A = nil }
function ns.CycleManual(itemID)
    local cur = db.manual[itemID]
    if cur == nil then
        db.manual[itemID] = "K"
    else
        db.manual[itemID] = CYCLE[cur]
    end
    local now = db.manual[itemID]
    local label = now and ns.VERDICT[now].label or "automatic"
    print(("|cffd4a84bBags QoL|r: %s is now %s."):format(select(2, ns.GetInfo(itemID)) or itemID, label))
    QueueRefresh()
end

---------------------------------------------------------------------------
-- Sell all
---------------------------------------------------------------------------
-- Sells one bag slot, only if it still holds the item we listed (bags can change in between)
local function SellIfSame(e)
    local cur = SlotInfo(e.bag, e.slot)
    if cur and e.info and cur.itemID == e.info.itemID and not cur.isLocked then
        UseSlot(e.bag, e.slot)
        return true
    end
    return false
end
ns.SellIfSame = SellIfSame

local STEP, STEP_PAUSE = 6, 0.25 -- items per step, and the pause between steps (the server drops sales sent too fast)

local function SellBatch()
    if not atMerchant then return end
    local list = SellList()
    local todo = math.min(#list, SELL_BATCH)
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

sellButton:SetScript("OnClick", function()
    local list = SellList()
    if #list == 0 then return end
    -- the value of what this press sells (at most SELL_BATCH items), not of the whole Sell section
    local n, value = math.min(#list, SELL_BATCH), 0
    for k = 1, n do value = value + (list[k].value or 0) end
    StaticPopup_Show("BAGSQOL_SELL_ALL", n, ns.Money(value))
end)

---------------------------------------------------------------------------
-- Auto-sell at merchants (Options): greys, and/or everything in Sell
---------------------------------------------------------------------------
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
            local marked = db.autoSellAll and e.verdict == "S" and (q <= 2 or e.manual)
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
    local list, total = AutoSellList()
    if #list == 0 then return end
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

---------------------------------------------------------------------------
-- Tooltip: our label and its reason under the item's own lines
---------------------------------------------------------------------------
local function AddVerdictLines(tooltip)
    local owner = tooltip:GetOwner()
    local e = owner and owner.zEntry
    if not e or not e.verdict or not f:IsShown() then return end
    local v = ns.VERDICT[e.verdict]
    local c = v.color
    tooltip:AddLine(" ")
    local right = (e.value and e.value > 0) and ns.Money(e.value) or ""
    tooltip:AddDoubleLine("Bags QoL: " .. v.label .. (e.manual and " (set by you)" or ""), right, c[1], c[2], c[3], 1, 1, 1)
    if e.reason then tooltip:AddLine(e.reason, 0.8, 0.8, 0.8, true) end
    -- the auction house market for it, from your scans
    local id = e.info and e.info.itemID
    local book = id and ns.PriceBook and ns.PriceBook()
    local price = book and book.items[id]
    if price and price.n then
        if book.at and price.t and price.t < book.at then
            tooltip:AddLine("Not listed at the last scan.", 0.6, 0.8, 1)
        else
            tooltip:AddDoubleLine("Listed at the last scan", BreakUpLargeNumbers and BreakUpLargeNumbers(price.n) or price.n, 0.6, 0.8, 1, 1, 1, 1)
        end
    end
    local sold = id and ns.SoldOrExpired and ns.SoldOrExpired(id)
    if sold then
        local span = sold.days >= 1 and ("%d days"):format(math.floor(sold.days + 0.5))
            or ("%d hours"):format(math.max(1, math.floor(sold.days * 24 + 0.5)))
        tooltip:AddDoubleLine("Sold or expired (estimate)", ("~%s in %s of your scans"):format(
            BreakUpLargeNumbers and BreakUpLargeNumbers(sold.gone) or sold.gone, span), 0.6, 0.8, 1, 1, 1, 1)
    elseif price and ns.SalesPending and ns.SalesPending(id) then
        tooltip:AddLine("Sold or expired: scan again later to compare.", 0.5, 0.5, 0.5)
    end
    tooltip:AddLine("Alt+click to change the label.", 0.5, 0.5, 0.5)
    tooltip:Show()
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
        if tooltip == GameTooltip then AddVerdictLines(tooltip) end -- (through the variable: /qb perf can time it)
    end)
else
    GameTooltip:HookScript("OnTooltipSetItem", AddVerdictLines)
end

---------------------------------------------------------------------------
-- Replace the game's bag windows (bags 0-4 only: the bank's bags stay the game's)
---------------------------------------------------------------------------
local hider = CreateFrame("Frame")
hider:Hide()
local blizzParent = ContainerFrameContainer or UIParent

local function HideBlizzardBags()
    for i = 1, (NUM_CONTAINER_FRAMES or 13) do
        local cf = _G["ContainerFrame" .. i]
        if cf then
            hooksecurefunc(cf, "SetID", function(frame, bag)
                if bag and bag >= 0 and bag <= NUM_BAGS then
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

f:HookScript("OnHide", function(self)
    -- hidden only because the whole interface is hidden (Alt+Z, a cinematic): the bags stay "open"
    if self:IsShown() then return end
    self.zOpen = nil
    -- closed in the middle of a resize: stop it (a hidden grip gets no mouse-up)
    if grip:GetScript("OnUpdate") then grip:SetScript("OnUpdate", nil) SavePosition() end
    PlaySound(SOUNDKIT and SOUNDKIT.IG_BACKPACK_CLOSE or 863)
    search:ClearFocus()
    if not closing then
        closing = true
        CloseAllBags() -- keep the game's idea of "bags open" in step with ours
        closing = false
    end
end)

hooksecurefunc("OpenAllBags", ShowBags)
hooksecurefunc("CloseAllBags", function() if not closing then HideBags() end end)
hooksecurefunc("ToggleAllBags", ToggleBags)
hooksecurefunc("ToggleBackpack", ToggleBags)
if OpenBackpack then hooksecurefunc("OpenBackpack", ShowBags) end
hooksecurefunc("ToggleBag", function(bag)
    if bag and bag >= 0 and bag <= NUM_BAGS then ToggleBags() end
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("ITEM_LOCK_CHANGED")
events:RegisterEvent("BAG_UPDATE_COOLDOWN")
events:RegisterEvent("PLAYER_MONEY")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_CLOSED")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("LOOT_READY")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            BagsQoLCharDB = BagsQoLCharDB or {}
            db = BagsQoLCharDB
            db.manual = db.manual or {}
            db.view = db.view or "sections"
            db.collapsed = db.collapsed or {}
            db.newItems = db.newItems or {}
        end
    elseif event == "PLAYER_LOGIN" then
        f:SetScale(1)
        db.scale = nil -- (the old zoom grip)
        f:ClearAllPoints()
        if db.pos then
            f:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
        else
            f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -60, 110)
        end
        HideBlizzardBags()
    elseif event == "PLAYER_MONEY" then
        if f:IsShown() then UpdateFooter() end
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
        QueueRefresh()
        C_Timer.After(0.3, ns.AutoSell)
    elseif event == "MERCHANT_CLOSED" then
        atMerchant = false
        if f:IsShown() then UpdateFooter() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- only for items in our bags that were still loading
        if arg1 and pending[arg1] then
            pending[arg1] = nil
            QueueRefresh()
        end
    elseif event == "BAG_UPDATE_COOLDOWN" then
        if f:IsShown() then UpdateCooldowns() end
    elseif event == "ITEM_LOCK_CHANGED" then
        if arg1 and arg2 then UpdateLock(arg1, arg2) end
    elseif event == "SKILL_LINES_CHANGED" or event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
        ns.ForgetContext()
        QueueRefresh()
    else -- BAG_UPDATE_DELAYED, PLAYER_EQUIPMENT_CHANGED, quests accepted or removed
        QueueRefresh()
    end
end)

---------------------------------------------------------------------------
-- /bagsqol
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- /qb perf: measures where the time goes. Type it, hover your items, type it again.
-- Nothing is measured until you start it, and everything goes back as it was when you stop.
---------------------------------------------------------------------------
local perf -- nil, or { started, stats = { [label] = { n, total, max } }, saved = {...} }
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

local function PerfStart()
    perf = { started = GetTime(), stats = {}, saved = { buttons = {} } }
    -- the whole hover: the game's tooltip plus every addon that adds lines (Mastercraft too)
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
    Layout = Timed("Bags QoL: drawing the bag", Layout)
    Scan = Timed("Bags QoL: reading the bags", Scan)
    AddVerdictLines = Timed("Bags QoL: its tooltip lines", AddVerdictLines)
    events:SetScript("OnEvent", Timed("Bags QoL: game events", perf.saved.event))
    frameWatch:Show()
    print("|cffd4a84bBags QoL|r: measuring - now hover your items (with the auction house open), then type |cffffd140/qb perf|r again.")
end

local function PerfStop()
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

SLASH_BAGSQOL1 = "/bagsqol"
SLASH_BAGSQOL2 = "/qb"
SlashCmdList.BAGSQOL = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "reset" then
        db.pos, db.width, db.height = nil, nil, nil
        if f:IsShown() then Layout() end
        f:ClearAllPoints()
        f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -60, 110)
        print("|cffd4a84bBags QoL|r: window moved back to its place and size.")
    elseif msg == "clear" then
        wipe(db.manual)
        print("|cffd4a84bBags QoL|r: all labels you set by hand are gone.")
        QueueRefresh()
    elseif msg == "perf" then
        if perf then PerfStop() else PerfStart() end
    elseif msg == "help" then
        print("|cffd4a84bBags QoL|r: /qb opens the bags, /qb reset moves the window back, /qb clear removes the labels you set by hand, /qb perf measures what is slow.")
    else
        if f:IsShown() then CloseAllBags() else OpenAllBags() end -- through the game, so B stays in step
    end
end
