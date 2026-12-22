-- RUIN Warfront: marks on enemy players.
-- A small row of icons over an enemy's nameplate, and beside your target's
-- portrait: Kill on Sight (a skull), a known healer (the healer cross), a
-- bounty (the crimson seal) and Most Wanted (a red crosshair). Their tooltip
-- says why, and your record against them.
-- Other files add a mark with Marks.Add(key, fn(name, guild, class) -> icon, coords, tip).
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local U = ns.U

local Marks = {}
ns.Marks = Marks

local providers = {}          -- { key, fn }
local ICON = 16

-- The radar asks for the same few players twice a second: answers are kept
-- a few seconds, and forgotten whenever a list changes (Marks.RefreshAll).
local cache, cacheAt = {}, 0
local function forget() cache, cacheAt = {}, GetTime() end

function Marks.Add(key, fn)
    forget()
    for _, p in ipairs(providers) do if p.key == key then p.fn = fn; return end end
    providers[#providers + 1] = { key = key, fn = fn }
end

-- The marks for a player: a list of { icon, coords, tip }.
function Marks.For(name, guild, class)
    if not name then return {} end
    if GetTime() - cacheAt > 5 then forget() end
    local ck = U.key(name) .. "\1" .. tostring(guild)
    local hit = cache[ck]
    if hit then return hit end
    local out = {}
    for _, p in ipairs(providers) do
        local ok, icon, coords, tip = pcall(p.fn, name, guild, class)
        if ok and icon then out[#out + 1] = { icon = icon, coords = coords, tip = tip, key = p.key } end
    end
    cache[ck] = out
    return out
end

-- The marks for a unit you can see (nothing when the game hides who it is).
function Marks.ForUnit(unit)
    if not U.isEnemyPlayer(unit) then return {} end
    local name, guild, class = U.unitInfo(unit)
    return Marks.For(name, guild, class), name, guild, class
end

-- It keeps its owner's strata, just above it: marks on nameplates used to be
-- drawn over open windows and bags.
local function strip(owner, keyName)
    local s = owner[keyName]
    if s then return s end
    s = CreateFrame("Frame", nil, owner)
    s:SetSize(ICON * 4 + 6, ICON)
    s:SetFrameLevel((owner:GetFrameLevel() or 0) + 20)
    s.icons = {}
    for i = 1, 4 do
        local t = s:CreateTexture(nil, "OVERLAY")
        t:SetSize(ICON, ICON)
        t:Hide()
        s.icons[i] = t
    end
    s:Hide()
    owner[keyName] = s
    return s
end

local function fill(s, marks)
    local n = math.min(#marks, #s.icons)
    for i, t in ipairs(s.icons) do
        local m = marks[i]
        if i <= n then
            t:SetTexture(m.icon)
            if m.coords then t:SetTexCoord(unpack(m.coords)) else t:SetTexCoord(0, 1, 0, 1) end
            t:ClearAllPoints()
            t:SetPoint("LEFT", s, "LEFT", (i - 1) * (ICON + 2) + (4 - n) * (ICON + 2) / 2, 0)
            t:Show()
        else
            t:Hide()
        end
    end
    s:SetShown(n > 0)
end

local function plateOf(unit)
    if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then return nil end
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    if not ok or type(plate) ~= "table" or (plate.IsForbidden and plate:IsForbidden()) then return nil end
    return plate
end

function Marks.Plate(unit)
    local plate = plateOf(unit)
    if not plate then return end
    local marks = Marks.ForUnit(unit)
    if #marks == 0 then
        if plate.ruinWarfront then plate.ruinWarfront:Hide() end
        return
    end
    local s = strip(plate, "ruinWarfront")
    s:ClearAllPoints()
    local anchor = plate.UnitFrame and plate.UnitFrame.name or plate.UnitFrame or plate
    s:SetPoint("BOTTOM", anchor, "TOP", 0, 2)
    fill(s, marks)
end

function Marks.Target()
    local tf = rawget(_G, "TargetFrame")
    if type(tf) ~= "table" then return end
    local s = strip(tf, "ruinWarfront")
    local marks = Marks.ForUnit("target")
    if #marks == 0 then s:Hide() return end
    local c = tf.TargetFrameContainer
    local portrait = (type(c) == "table" and type(c.Portrait) == "table" and c.Portrait) or tf.portrait or tf
    s:ClearAllPoints()
    s:SetPoint("BOTTOM", portrait, "TOP", 0, 0)
    fill(s, marks)
end

function Marks.RefreshAll()
    forget()
    if ns.Wanted and ns.Wanted.ForgetRows then ns.Wanted.ForgetRows() end
    if ns.KoS and ns.KoS.Forget then ns.KoS.Forget() end
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
            local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
            if unit then pcall(Marks.Plate, unit) elseif plate.ruinWarfront then plate.ruinWarfront:Hide() end
        end
    end
    pcall(Marks.Target)
end

-- Tooltip lines: each mark's reason, and your record against them.
local function onTooltip(tooltip)
    if not (tooltip and tooltip.GetUnit) then return end
    local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
    if not ok or not unit or U.secret(unit) then return end
    local marks, name = Marks.ForUnit(unit)
    for _, m in ipairs(marks) do
        if m.tip then
            local coords = m.coords and (":%d:%d:0:0:64:64:%d:%d:%d:%d"):format(16, 16, m.coords[1] * 64, m.coords[2] * 64, m.coords[3] * 64, m.coords[4] * 64) or ":16:16"
            tooltip:AddLine(("|T%s%s|t %s"):format(m.icon, coords, m.tip), 1, 1, 1, true)
        end
    end
    local rec = name and ns.Stats and ns.Stats.Versus(name)
    if rec and (rec.k > 0 or rec.d > 0) then
        tooltip:AddLine(("You %d - %d them"):format(rec.k, rec.d), 0.85, 0.75, 0.5)
    end
end

function Marks.Init()
    local WF = ns.WF
    WF:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, unit) pcall(Marks.Plate, unit) end)
    WF:RegisterEvent("NAME_PLATE_UNIT_REMOVED", function(_, unit)
        local plate = plateOf(unit)
        if plate and plate.ruinWarfront then plate.ruinWarfront:Hide() end
    end)
    WF:RegisterEvent("PLAYER_TARGET_CHANGED", function() pcall(Marks.Target) end)
    WF:RegisterEvent("UNIT_NAME_UPDATE", function(_, unit)
        if unit == "target" then pcall(Marks.Target) elseif type(unit) == "string" and unit:find("^nameplate") then pcall(Marks.Plate, unit) end
    end)
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt) pcall(onTooltip, tt) end)
    end
end
