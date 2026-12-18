-- RUIN Warfront: the kill announcer
-- Your sprees and multikills, big in the middle of your screen with the
-- game's own sounds: First Blood (your first kill of the session), Killing
-- Spree (3 without dying), Rampage (5), Dominating (7), Unstoppable (10),
-- Godlike (15), Legendary (20); Double, Triple, Multi, Mega and Monster Kill
-- for kills within 10 seconds of each other. When a spree of yours ends, it
-- says who ended it. Other RUIN members' sprees and multikills come as a line
-- in your chat (their kill messages carry them; Wanted.lua).
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local Announcer = {}
ns.Announcer = Announcer

-- streak -> label, colour, sounds (SOUNDKIT names, then a sound number)
local SPREES = {
    { n = 3,  label = "Killing Spree", color = "|cffffd200", sound = { "READY_CHECK" }, id = 8960 },
    { n = 5,  label = "Rampage",       color = "|cffff9a1a", sound = { "RAID_WARNING" }, id = 8959 },
    { n = 7,  label = "Dominating",    color = "|cffff5a1a", sound = { "PVP_THROUGH_QUEUE" }, id = 8459 },
    { n = 10, label = "Unstoppable",   color = "|cffff2a2a", sound = { "UI_RAID_BOSS_WHISPER_WARNING" }, id = 37666 },
    { n = 15, label = "Godlike",       color = "|cffd040ff", sound = { "LEVELUPSOUND", "LEVEL_UP" }, id = 888 },
    { n = 20, label = "Legendary",     color = "|cffff8000", sound = { "LEVELUPSOUND", "LEVEL_UP" }, id = 888 },
}
local MULTI = { [2] = "Double Kill", [3] = "Triple Kill", [4] = "Multi Kill", [5] = "Mega Kill" }
local MONSTER = "Monster Kill"           -- 6 or more
Announcer.SPREES = SPREES

local frame
local queue = {}
local function db() return ns.db.announce end

local function multiLabel(n)
    if not n or n < 2 then return nil end
    return MULTI[n] or MONSTER
end
Announcer.MultiLabel = multiLabel

local function sprees(streak)
    for i = #SPREES, 1, -1 do if SPREES[i].n == streak then return SPREES[i] end end
    -- past Legendary: every 5 more
    if streak > 20 and streak % 5 == 0 then return SPREES[#SPREES] end
end
local function tierOf(streak)
    for i = #SPREES, 1, -1 do if streak >= SPREES[i].n then return SPREES[i] end end
end
Announcer.Tier = tierOf

---------------------------------------------------------------------------
-- The big text
---------------------------------------------------------------------------
local HOLD, FADE = 2.2, 0.8

local function build()
    if frame then return frame end
    frame = CreateFrame("Frame", "RUIN_WarfrontAnnounce", UIParent)
    frame:SetSize(800, 90)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -200)
    frame:SetFrameStrata("HIGH")
    frame:EnableMouse(false)
    frame.big = frame:CreateFontString(nil, "OVERLAY")
    frame.big:SetPoint("TOP", 0, 0)
    frame.small = frame:CreateFontString(nil, "OVERLAY")
    frame.small:SetPoint("TOP", frame.big, "BOTTOM", 0, -4)
    local font = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    frame.big:SetFont(font, 34, "THICKOUTLINE")
    frame.small:SetFont(font, 16, "OUTLINE")
    frame.big:SetShadowOffset(2, -2)
    frame:Hide()
    frame:SetScript("OnUpdate", function(self, elapsed)
        self.t = (self.t or 0) + elapsed
        local t = self.t
        if t < 0.15 then
            local s = 1.6 - 4 * t                              -- a quick punch in
            self.big:SetTextHeight(math.floor(34 * self.size * s + 0.5))
            self:SetAlpha(1)
        elseif t < HOLD then
            self.big:SetTextHeight(math.floor(34 * self.size + 0.5))
            self:SetAlpha(1)
        elseif t < HOLD + FADE then
            self:SetAlpha(1 - (t - HOLD) / FADE)
        else
            self:Hide()
            local nxt = table.remove(queue, 1)
            if nxt then Announcer.Show(nxt[1], nxt[2], nxt[3]) end
        end
    end)
    return frame
end

-- Show a line (and a smaller one under it); sounds are { names, number }.
function Announcer.Show(text, sub, sound)
    Announcer.lastText, Announcer.lastSub = text, sub
    local f = build()
    if f:IsShown() and (f.t or 0) < HOLD * 0.6 then
        if #queue < 3 then queue[#queue + 1] = { text, sub, sound } end
        return
    end
    f.size = tonumber(db().size) or 1
    f.big:SetText(text)
    f.small:SetText(sub or "")
    f.small:SetTextHeight(math.floor(16 * f.size + 0.5))
    f.t = 0
    f:SetAlpha(1)
    f:Show()
    if sound and db().sound then U.sound(sound[1], sound[2]) end
end

---------------------------------------------------------------------------
-- Your kills and deaths (from Stats.lua)
---------------------------------------------------------------------------
-- Returns the multikill label (if any), sent with your kill so others see it.
function Announcer.OnKill(feat, victim)
    local ml = multiLabel(feat.multi)
    if not db().on then return ml end
    local who = victim and (C.dim .. U.short(victim) .. "|r") or nil
    local sp = sprees(feat.streak)
    if ml then
        local sub = sp and (sp.color .. sp.label .. "|r") or (C.white .. feat.streak .. " without dying|r")
        Announcer.Show("|cffff3030" .. ml .. "!|r", sub, { { "UI_RAID_BOSS_WHISPER_WARNING", "RAID_WARNING" }, 8959 })
    elseif sp then
        Announcer.Show(sp.color .. sp.label .. "!|r", C.white .. feat.streak .. " kills without dying|r", { sp.sound, sp.id })
    elseif feat.first then
        Announcer.Show("|cffff3030First Blood!|r", who, { { "PVP_THROUGH_QUEUE", "RAID_WARNING" }, 8959 })
    end
    return ml
end

function Announcer.OnDeath(ended, killer)
    if not db().on or not ended or ended < 3 then return end
    local tier = tierOf(ended)
    Announcer.Show(C.dim .. "Spree ended|r",
        (tier and (tier.color .. tier.label .. "|r ") or "") .. C.white .. ended .. " kills" .. (killer and (", ended by " .. U.short(killer)) or "") .. "|r",
        nil)
end

---------------------------------------------------------------------------
-- The org's sprees: a line in chat
---------------------------------------------------------------------------
local lastOrg = {}
function Announcer.OrgKill(slayer, victim, streak, ml)
    if not (db().org and type(slayer) == "string") then return end
    streak = tonumber(streak)
    ml = type(ml) == "string" and (MULTI[2] == ml or MULTI[3] == ml or MULTI[4] == ml or MULTI[5] == ml or ml == MONSTER) and ml or nil
    local sp = streak and sprees(streak)
    if not (sp or ml) then return end
    local k = U.key(slayer) .. ":" .. tostring(streak) .. ":" .. tostring(ml)
    if lastOrg[k] and GetTime() - lastOrg[k] < 15 then return end
    lastOrg[k] = GetTime()
    local what = ml and ("|cffff3030" .. ml .. "|r" .. (sp and (" and " .. sp.color .. sp.label .. "|r") or ""))
        or (sp.color .. sp.label .. "|r")
    ns.WF:Print(("%s: %s (%d without dying, last %s)"):format(W.ClassName(slayer), what, streak or 0, U.short(victim)))
end

function Announcer.Init()
    -- nothing to wait for: the frame is made the first time it's needed
end
