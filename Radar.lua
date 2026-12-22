-- RUIN Warfront: the enemy radar
-- Watches the enemy players you can see: their nameplates (turned on and
-- shown up to 60 yards, the farthest the game allows, unless you'd rather
-- not), your target and your mouseover. WoW Forever keeps the combat log from
-- addons, so this is what an addon can see.
--   * Alerts when an enemy shows up: every enemy, or only Kill on Sight, Most
--     Wanted and bountied ones (the default).
--   * Stealth: an enemy near you casting Stealth, Prowl, Vanish or Shadowmeld,
--     or a rogue or druid (or night elf) near you whose nameplate vanishes
--     while alive.
--   * Healers: enemies seen casting heals are marked on their nameplate, and
--     the org learns who they are (HEALER); /wf healer marks one by hand.
--   * Kill on Sight seen: tells the org where (a Kill on Sight sighting).
--   * The radar window: who's around, closest first, with their marks.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local Radar = {}
ns.Radar = Radar

local FORGET = 20                  -- an enemy not seen for this long leaves the radar window
local KEEP_PAGE = 5 * 60           -- and the Radar page after this long
local ALERT_AGAIN = 120            -- the same enemy alerts again only after this long out of sight
local KOS_REPORT_AGAIN = 180       -- you report the same Kill on Sight player at most this often
local HEALER_KEEP = 30 * 86400
local HEALER_MAX = 400           -- enemy healers remembered
local HEALER_ICON = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local HEALER_COORDS = { 20 / 64, 39 / 64, 1 / 64, 20 / 64 }
local STEALTHY = { ROGUE = true, DRUID = true }
local ROWS = 8

local M
local seen = {}                    -- key -> entry
local ui = {}
local function db() return ns.db.radar end
local function now() return GetTime() end

---------------------------------------------------------------------------
-- Spells: by ID, and by name (the game may give either; names are matched
-- in your client's language)
---------------------------------------------------------------------------
local STEALTH_IDS = { 1784, 1785, 1786, 1787, 115191, 1856, 1857, 11327, 11329, 26889, 5215, 6783, 9913, 20580, 58984 }
local HEAL_IDS = { 2061, 2060, 2054, 2050, 139, 596, 635, 19750, 20473, 5185, 8936, 774, 331, 8004, 1064, 47540, 34861,
                   33763, 18562, 61295, 974, 53563, 15237, 33076, 740, 32546 }
-- only healers cast these (talents)
local HEALER_ONLY_IDS = { 20473, 47540, 34861, 61295, 974, 53563, 33763, 18562 }
local stealthSpell, healSpell, healerOnly = {}, {}, {}
local function spellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local ok, n = pcall(C_Spell.GetSpellName, id)
        if ok and type(n) == "string" then return n end
    end
    if GetSpellInfo then
        local ok, n = pcall(GetSpellInfo, id)
        if ok and type(n) == "string" then return n end
    end
end
local function learn(ids, set)
    for _, id in ipairs(ids) do
        set[id] = true
        local n = spellName(id)
        if n then set[n:lower()] = true end
    end
end
local function spellKey(spell)
    if spell == nil or U.secret(spell) then return nil end
    if type(spell) == "number" then
        if stealthSpell[spell] or healSpell[spell] then return spell end
        local n = spellName(spell)
        return n and n:lower() or spell
    end
    return type(spell) == "string" and spell:lower() or nil
end

---------------------------------------------------------------------------
-- Who's around
---------------------------------------------------------------------------
local function isVisible(e) return e.unit ~= nil and UnitExists and UnitExists(e.unit) end

local function nearUnit(unit)
    if not CheckInteractDistance then return nil end
    local ok, near = pcall(CheckInteractDistance, unit, 4)   -- about 28 yards
    if not ok or U.secret(near) then return nil end
    return near and true or false
end

local function marksOf(e)
    return ns.Marks.For(e.name, e.guild, e.class)
end

local function flagged(e)
    if ns.KoS.Match(e.name, e.guild) then return "kos" end
    local r = ns.Wanted.Row(e.name)
    if r and r.week > 0 then return "wanted", r end
    if ns.Bounties.Match(e.name, e.guild) then return "bounty" end
    return nil
end

local function alert(text, sound)
    M:Toast(text, { sound = false })
    if sound and db().sound then U.sound({ "RAID_WARNING" }, 8959) end
end

local function describe(e)
    local lvl = e.level and e.level > 0 and (" " .. e.level) or ""
    local class = e.class and (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[e.class] or e.class:sub(1, 1) .. e.class:sub(2):lower()) or ""
    return ("%s%s%s"):format(e.class and W.ClassName(e.name, e.class) or (C.bad .. U.short(e.name) .. "|r"),
        (class ~= "" or lvl ~= "") and (C.dim .. " (" .. R.Util.Trim(class .. lvl) .. ")|r") or "",
        e.guild and (C.dim .. " <" .. e.guild .. ">|r") or "")
end

-- A Kill on Sight player seen: tell the org where (unless someone just did).
local lastKosReport = {}
local function reportKos(e, entry)
    if not ns.db.kos.share then return end
    local k = U.key(e.name)
    if lastKosReport[k] and now() - lastKosReport[k] < KOS_REPORT_AGAIN then return end
    for _, s in ipairs(ns.Sightings.Active()) do
        if s.kind == "kos" and s.name and U.key(s.name) == k and GetServerTime() - s.t < KOS_REPORT_AGAIN then
            lastKosReport[k] = now(); return
        end
    end
    lastKosReport[k] = now()
    local lvl = e.level and e.level > 0 and (" " .. e.level) or ""
    local text = U.short(e.name) .. (e.class and (" (" .. e.class:sub(1, 1) .. e.class:sub(2):lower() .. lvl .. ")") or "") .. (e.guild and (" <" .. e.guild .. ">") or "")
    ns.Sightings.Report("kos", text, { auto = true, name = e.name, guildOnly = entry.g ~= nil })
    ns.KoS.NoteSeen(entry, (U.where()))
end

local function onNew(e)
    if not db().on then return end
    local why, row = flagged(e)
    local mode = db().alerts
    if why == "kos" then
        local entry = ns.KoS.Match(e.name, e.guild)
        if mode ~= "off" then alert(("%sKill on Sight nearby:|r %s%s"):format(C.bad, describe(e),
            entry and entry.why ~= "" and (C.dim .. " — " .. entry.why .. "|r") or ""), true) end
        if entry then reportKos(e, entry) end
    elseif why == "wanted" then
        if mode ~= "off" then alert(("%sMost Wanted nearby:|r %s %s(%d RUIN kills this week)|r"):format(C.bad, describe(e), C.dim, row.week), true) end
    elseif why == "bounty" then
        if mode ~= "off" then alert(("%sBounty nearby:|r %s"):format(C.bad, describe(e)), true) end
    elseif mode == "all" then
        alert(("Enemy nearby: %s"):format(describe(e)), true)
    end
end

-- Seen (again): a unit token, or just a name (a cast, a mouseover).
local function touch(unit)
    if not U.isEnemyPlayer(unit) then return nil end
    local name, guild, class, level = U.unitInfo(unit)
    if not name then return nil end
    local k = U.key(name)
    local e = seen[k]
    local fresh = not e or (not isVisible(e) and now() - e.last > ALERT_AGAIN)
    if not e then
        e = { name = name, first = now() }
        seen[k] = e
    end
    e.guild = guild or e.guild
    e.class = class or e.class
    e.level = level or e.level
    e.last = now()
    if unit:find("^nameplate") then e.unit = unit elseif not isVisible(e) then e.unit = unit end
    local near = nearUnit(unit)
    if near ~= nil then e.near = near end
    local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost(unit)
    if not U.secret(dead) then e.dead = dead and true or false end
    if fresh then onNew(e) end
    return e
end
Radar.Touch = touch

function Radar.Seen(name)
    return name and seen[U.key(name)] or nil
end

-- Enemies you can see now (or saw in the last few seconds), closest first.
function Radar.Nearby(window)
    local out, t = {}, now()
    for k, e in pairs(seen) do
        local vis = isVisible(e) and not e.dead
        if not vis and e.unit and not (UnitExists and UnitExists(e.unit)) then e.unit = nil end
        local keep = window and FORGET or KEEP_PAGE
        if vis or t - e.last <= keep then
            out[#out + 1] = e
        elseif t - e.last > KEEP_PAGE then
            seen[k] = nil
        end
    end
    table.sort(out, function(a, b)
        local va, vb = isVisible(a) and 1 or 0, isVisible(b) and 1 or 0
        if va ~= vb then return va > vb end
        local na, nb = a.near and 1 or 0, b.near and 1 or 0
        if na ~= nb then return na > nb end
        return a.last > b.last
    end)
    return out
end
function Radar.Count()
    local n = 0
    for _, e in pairs(seen) do if isVisible(e) and not e.dead then n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- Stealth and healers, from what enemies cast
---------------------------------------------------------------------------
local stealthWarned = {}
local function stealthAlert(e, how)
    if not (db().on and db().stealth) then return end
    local k = U.key(e.name)
    if stealthWarned[k] and now() - stealthWarned[k] < 20 then return end
    stealthWarned[k] = now()
    e.stealthT = now()
    M:Toast(("%sStealth!|r %s %s"):format(C.bad, describe(e), how), { sound = false })
    if db().sound then U.sound({ "RAID_WARNING" }, 8959) end
    if ns.Stats then ns.Stats.Count("stealth") end
end

local function healers() return ns.db.healers end

-- Mark someone as an enemy healer (seen healing, or by hand), and tell the org.
function Radar.SetHealer(name, class, guild, how)
    if not name then return end
    local k = U.key(name)
    local h = healers()[k]
    local t = GetServerTime()
    local new = not h
    if h and t - (h.t or 0) < 86400 and h.c == (class or h.c) then h.t = t; return h end
    h = { n = name, c = class or (h and h.c), g = guild or (h and h.g), t = t, by = R:GetPlayer().name, how = how }
    healers()[k] = h
    Radar.TrimHealers()
    if not U.practicing() then M:Send("HEALER", { n = h.n, c = h.c, g = h.g, t = h.t }, "ORG", nil, R.PRIORITY.BULK) end
    if new and db().healers then M:Print(("Enemy healer: %s%s"):format(U.short(name), guild and (" <" .. guild .. ">") or "")) end
    ns.Marks.RefreshAll()
    return h
end

-- The shared list stays small: the oldest go first.
function Radar.HealerCount()
    local n = 0
    for _ in pairs(healers()) do n = n + 1 end
    return n
end
function Radar.TrimHealers(makeRoom)
    local list = {}
    for k, h in pairs(healers()) do list[#list + 1] = { k = k, t = h.t or 0 } end
    local limit = makeRoom and HEALER_MAX - 1 or HEALER_MAX
    if #list <= limit then return end
    table.sort(list, function(a, b) return a.t < b.t end)
    for i = 1, #list - limit do healers()[list[i].k] = nil end
end

function Radar.IsHealer(name)
    local h = name and healers()[U.key(name)]
    return h ~= nil and GetServerTime() - (h.t or 0) <= HEALER_KEEP
end

function Radar.MarkHealer(name)
    if not name then
        if not U.isEnemyPlayer("target") then return M:Print("Target an enemy healer (or /wf healer <name>).") end
        local n, g, c = U.unitInfo("target")
        if not n then return M:Print("The game is hiding that player's name right now.") end
        Radar.SetHealer(n, c, g, "marked")
        return M:Print(U.short(n) .. " is marked as an enemy healer.")
    end
    Radar.SetHealer(name, nil, nil, "marked")
    M:Print(U.short(name) .. " is marked as an enemy healer.")
end

local heals = {}           -- key -> { n = count, t = first, last = time counted }
local castsSeen, castsCount = {}, 0
-- One cast fires its start and its finish (and the same cast on every unit
-- token showing that player): count it once.
local function newCast(castGUID, k)
    if type(castGUID) == "string" and not U.secret(castGUID) and castGUID ~= "" then
        if castsSeen[castGUID] then return false end
        castsCount = castsCount + 1
        if castsCount > 200 then castsSeen, castsCount = {}, 0 end
        castsSeen[castGUID] = true
        return true
    end
    local hc = heals[k]
    return not (hc and hc.last and now() - hc.last < 2)
end
local function onCast(_, unit, castGUID, spell)
    if not (type(unit) == "string" and (unit:find("^nameplate") or unit == "target" or unit == "mouseover" or unit == "focus")) then return end
    if not U.isEnemyPlayer(unit) then return end
    local sk = spellKey(spell)
    if sk == nil then
        -- the spell may be hidden; the cast bar's name may not be
        local ok, n = pcall(UnitCastingInfo, unit)
        if ok and type(n) == "string" and not U.secret(n) then sk = n:lower() end
    end
    if sk == nil then return end
    local e = touch(unit)
    if not e then return end
    if stealthSpell[sk] then
        stealthAlert(e, "went into stealth" .. (e.near and " near you" or ""))
    elseif healSpell[sk] and db().healers then
        local k = U.key(e.name)
        if not newCast(castGUID, k) then return end
        local hc = heals[k]
        if not hc or now() - hc.t > 300 then hc = { n = 0, t = now() }; heals[k] = hc end
        hc.n = hc.n + 1
        hc.last = now()
        if healerOnly[sk] or hc.n >= 2 then
            if not Radar.IsHealer(e.name) then Radar.SetHealer(e.name, e.class, e.guild, "seen healing") end
        end
    end
end

-- A rogue or druid (or night elf) near you whose nameplate goes while alive:
-- most likely stealth (or Vanish, Shadowmeld).
local leaving = false
local function onPlateGone(_, unit)
    local any = false
    for _, e in pairs(seen) do
        if e.unit == unit then
            any = true
            local alive = not e.dead
            local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost(unit)
            if dead ~= nil and not U.secret(dead) then alive = not dead end
            local stealthy = (e.class and STEALTHY[e.class])
            if not stealthy and UnitRace then
                local ok, _, race = pcall(UnitRace, unit)
                stealthy = ok and race == "NightElf"
            end
            if alive and stealthy and e.near and not leaving and not (e.stealthT and now() - e.stealthT < 5) then
                stealthAlert(e, "vanished near you (stealth?)")
            end
            e.unit = nil
            e.last = now()
        end
    end
    if any then Radar.RefreshWindow() end
end

---------------------------------------------------------------------------
-- Nameplates: turned on, out to 60 yards (the radar sees only enemies with one)
---------------------------------------------------------------------------
local pendingPlates = false
function Radar.ApplyPlates()
    if not (SetCVar and GetCVar) then return end
    if InCombatLockdown and InCombatLockdown() then pendingPlates = true; return end
    pendingPlates = false
    local d = db()
    d.prevCVars = type(d.prevCVars) == "table" and d.prevCVars or nil
    if d.on and d.plates then
        if not d.prevCVars then
            d.prevCVars = { nameplateShowEnemies = GetCVar("nameplateShowEnemies"), nameplateMaxDistance = GetCVar("nameplateMaxDistance") }
        end
        pcall(SetCVar, "nameplateShowEnemies", "1")
        pcall(SetCVar, "nameplateMaxDistance", "60")
    elseif d.prevCVars then
        for k, v in pairs(d.prevCVars) do if v ~= nil then pcall(SetCVar, k, v) end end
        d.prevCVars = nil
    end
end

function Radar.SetOn(on)
    db().on = on and true or false
    Radar.ApplyPlates()
    M:Print("Radar " .. (db().on and "on." or "off."))
    Radar.RefreshWindow()
    if ns.RefreshPage then ns.RefreshPage() end
end

---------------------------------------------------------------------------
-- The radar window
---------------------------------------------------------------------------
local function buildWindow()
    if ui.win then return ui.win end
    local f = CreateFrame("Frame", "RUIN_WarfrontRadar", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(300, 28 + ROWS * 18)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        db().pos = { p, rp, x, y }
    end)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        f:SetBackdropColor(0.04, 0.05, 0.09, 0.82)
        f:SetBackdropBorderColor(0.77, 0.12, 0.23, 0.9)
    end
    local pos = db().pos
    if type(pos) == "table" and pos[1] then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 240, -200) end
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("TOPLEFT", 8, -6)
    f.title:SetText("|cffc41f3bRUIN|r Radar")
    f.count = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.count:SetPoint("TOPRIGHT", -8, -6)
    f.rows = {}
    for i = 1, ROWS do
        local r = CreateFrame("Frame", nil, f)
        r:SetSize(284, 16)
        r:SetPoint("TOPLEFT", 8, -24 - (i - 1) * 18)
        r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.icons = {}
        r.where = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.where:SetPoint("RIGHT", r, "RIGHT", -50, 0)
        r.where:SetJustifyH("RIGHT")
        r.text:SetPoint("LEFT", 0, 0)
        r.text:SetPoint("RIGHT", r.where, "LEFT", -4, 0)
        r.text:SetJustifyH("LEFT")
        r.text:SetWordWrap(false)
        for j = 1, 3 do
            local t = r:CreateTexture(nil, "OVERLAY")
            t:SetSize(14, 14)
            t:SetPoint("RIGHT", r, "RIGHT", -(j - 1) * 16, 0)
            t:Hide()
            r.icons[j] = t
        end
        r:Hide()
        f.rows[i] = r
    end
    f:Hide()
    ui.win = f
    return f
end

function Radar.RefreshWindow()
    local d = db()
    local list = (d.on and (d.window or ui.forced)) and Radar.Nearby(true) or {}
    if not ui.win and #list == 0 and not ui.forced then return end
    local f = buildWindow()
    local show = d.on and (ui.forced or (d.window and #list > 0))
    if not show then f:Hide() return end
    f:Show()
    f.count:SetText(("%d near"):format(Radar.Count()))
    for i, r in ipairs(f.rows) do
        local e = list[i]
        if e then
            local vis = isVisible(e) and not e.dead
            local where = vis and (e.near and (C.bad .. "near|r") or (C.dim .. "in view|r")) or (C.dim .. math.floor(now() - e.last) .. "s ago|r")
            r.text:SetText(W.ClassName(e.name, e.class) .. (e.level and e.level > 0 and (C.dim .. " " .. e.level .. "|r") or ""))
            r.where:SetText(where)
            local marks = marksOf(e)
            for j, t in ipairs(r.icons) do
                local m = marks[j]
                if m then
                    t:SetTexture(m.icon)
                    if m.coords then t:SetTexCoord(unpack(m.coords)) else t:SetTexCoord(0, 1, 0, 1) end
                    t:Show()
                else t:Hide() end
            end
            r:Show()
        else
            r:Hide()
        end
    end
    f:SetHeight(28 + math.max(1, math.min(ROWS, #list)) * 18)
    if #list == 0 then f.rows[1].text:SetText(C.dim .. "No enemies in sight.|r"); f.rows[1].where:SetText(""); f.rows[1]:Show() end
end

function Radar.ToggleWindow()
    ui.forced = not (ui.win and ui.win:IsShown() and ui.forced)
    if ui.forced and not db().on then Radar.SetOn(true) end
    Radar.RefreshWindow()
    if not ui.forced and ui.win then ui.win:Hide() end
    Radar.RefreshWindow()
end

---------------------------------------------------------------------------
-- The Radar page (Warfront > Radar)
---------------------------------------------------------------------------
function Radar.BuildPage(page)
    ui.page = page
    ui.status = W.Label(page, "", "GameFontHighlight")
    ui.status:SetPoint("TOPLEFT", 0, -2)
    ui.status:SetPoint("RIGHT", page, "RIGHT", -230, 0)
    ui.status:SetJustifyH("LEFT"); ui.status:SetWordWrap(false)
    local toggle = W.Button(page, "Radar window", 110, function() Radar.ToggleWindow() end)
    toggle:SetPoint("TOPRIGHT", page, "TOPRIGHT", -112, 2)
    local onoff = W.Button(page, "Radar on/off", 106, function() Radar.SetOn(not db().on) end)
    onoff:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, 2)
    ui.list = W.List(page, 22, function(row)
        row.a = W.Label(row, "")
        row.a:SetPoint("LEFT", 6, 0); row.a:SetWidth(330); row.a:SetWordWrap(false)
        row.b = W.Label(row, "", "GameFontHighlightSmall")
        row.b:SetPoint("LEFT", row.a, "RIGHT", 6, 0)
        row.b:SetPoint("RIGHT", row, "RIGHT", -150, 0)
        row.b:SetWordWrap(false)
        row.kos = W.Button(row, "Kill on Sight", 92)
        row.kos:SetPoint("RIGHT", -54, 0)
        row.heal = W.Button(row, "Healer", 52)
        row.heal:SetPoint("RIGHT", -2, 0)
    end, function(row, e)
        local vis = isVisible(e) and not e.dead
        local marks = marksOf(e)
        local icons = ""
        for _, m in ipairs(marks) do
            local c = m.coords
            icons = icons .. (c and ("|T%s:14:14:0:0:64:64:%d:%d:%d:%d|t"):format(m.icon, c[1] * 64, c[2] * 64, c[3] * 64, c[4] * 64) or ("|T" .. m.icon .. ":14:14|t"))
        end
        row.a:SetText(icons .. (icons ~= "" and " " or "") .. describe(e))
        local rec = ns.Stats.Versus(e.name)
        row.b:SetText((vis and (e.near and (C.bad .. "near you|r") or (C.white .. "in view|r")) or (C.dim .. "seen " .. W.Ago(math.max(1, math.floor(now() - e.last))) .. "|r"))
            .. ((rec.k > 0 or rec.d > 0) and (C.dim .. ("  ·  you %d - %d"):format(rec.k, rec.d) .. "|r") or ""))
        row.kos:SetShown(not ns.KoS.Match(e.name, e.guild))
        row.kos:SetScript("OnClick", function() ns.KoS.Add(e.name, "P") end)
        row.heal:SetShown(not Radar.IsHealer(e.name))
        row.heal:SetScript("OnClick", function() Radar.SetHealer(e.name, e.class, e.guild, "marked") end)
    end)
    ui.list:SetEmptyText("No enemy players seen in the last 5 minutes.")
    ui.list.frame:SetPoint("TOPLEFT", 0, -28)
    ui.list.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    page:SetScript("OnShow", Radar.RefreshPage)
end

function Radar.RefreshPage()
    if not (ui.page and ui.page:IsVisible()) then return end
    local d = db()
    local n = 0
    for _ in pairs(healers()) do n = n + 1 end
    ui.status:SetText(d.on and (("%sRadar on|r%s  ·  %d in sight  ·  %d known healers"):format(C.good,
        d.plates and (C.dim .. (" (nameplates to %s yards)"):format(tostring(GetCVar and GetCVar("nameplateMaxDistance") or 60)) .. "|r") or "", Radar.Count(), n))
        or (C.dim .. "Radar off. Turn it on to watch for enemy players near you.|r"))
    ui.list:SetItems(Radar.Nearby(false))
end

---------------------------------------------------------------------------
-- Sharing healers
---------------------------------------------------------------------------
local function onHealer(_, d, sender)
    if type(d) ~= "table" or type(d.n) ~= "string" then return end
    local t = U.sane(d.t)
    if not t or GetServerTime() - t > HEALER_KEEP then return end
    local k = U.key(d.n)
    local h = healers()[k]
    if h and (h.t or 0) >= t then return end
    if not h and Radar.HealerCount() >= HEALER_MAX then Radar.TrimHealers(true) end
    healers()[k] = { n = d.n:sub(1, 48), c = type(d.c) == "string" and d.c:sub(1, 16) or (h and h.c), g = type(d.g) == "string" and d.g:sub(1, 48) or (h and h.g),
                     t = t, by = sender }
    ns.Marks.RefreshAll()
end

function Radar.ShareHealers()
    C_Timer.After(4 + math.random() * 10, function()
        local me, list = R:GetPlayer().name, {}
        for _, h in pairs(healers()) do
            if U.same(h.by, me) and GetServerTime() - (h.t or 0) <= 7 * 86400 then list[#list + 1] = h end
        end
        table.sort(list, function(a, b) return a.t > b.t end)
        for i = 1, math.min(60, #list) do
            local h = list[i]
            M:Send("HEALER", { n = h.n, c = h.c, g = h.g, t = h.t }, "ORG", nil, R.PRIORITY.BULK)
        end
    end)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
function Radar.Init()
    M = ns.WF
    learn(STEALTH_IDS, stealthSpell)
    learn(HEAL_IDS, healSpell)
    learn(HEALER_ONLY_IDS, healerOnly)
    for k, h in pairs(healers()) do if GetServerTime() - (h.t or 0) > HEALER_KEEP then healers()[k] = nil end end
    M:Listen("HEALER", onHealer)
    -- every creature's nameplate comes through here too: only an enemy player's
    -- is worth looking at the window for
    M:RegisterEvent("NAME_PLATE_UNIT_ADDED", function(_, unit)
        local ok, e = pcall(touch, unit)
        if ok and e then Radar.RefreshWindow() end
    end)
    -- a loading screen takes every nameplate away: nobody went into stealth
    M:RegisterEvent("PLAYER_LEAVING_WORLD", function() leaving = true end)
    M:RegisterEvent("PLAYER_ENTERING_WORLD", function() leaving = false end)
    M:RegisterEvent("NAME_PLATE_UNIT_REMOVED", function(...) pcall(onPlateGone, ...) end)
    M:RegisterEvent("PLAYER_TARGET_CHANGED", function() pcall(touch, "target") end)
    M:RegisterEvent("UPDATE_MOUSEOVER_UNIT", function() pcall(touch, "mouseover") end)
    for _, ev in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START" }) do
        pcall(M.RegisterEvent, M, ev, function(...) pcall(onCast, ...) end)
    end
    M:RegisterEvent("PLAYER_REGEN_ENABLED", function() if pendingPlates then Radar.ApplyPlates() end end)
    ns.Marks.Add("healer", function(name)
        if db().healers and Radar.IsHealer(name) then return HEALER_ICON, HEALER_COORDS, "|cff40ff40Enemy healer|r" end
    end)
    -- every half second: who's still in view, and how close
    C_Timer.NewTicker(0.5, function()
        if not db().on then return end
        if next(seen) == nil and not ui.forced and not (ui.win and ui.win:IsShown()) then return end
        for _, e in pairs(seen) do
            if e.unit and UnitExists and UnitExists(e.unit) then
                local name = U.unitInfo(e.unit)
                if name and U.key(name) == U.key(e.name) then
                    e.last = now()
                    local near = nearUnit(e.unit)
                    if near ~= nil then e.near = near end
                    local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost(e.unit)
                    if not U.secret(dead) then e.dead = dead and true or false end
                else
                    e.unit = nil
                end
            end
        end
        Radar.RefreshWindow()
    end)
    C_Timer.After(3, function() Radar.ApplyPlates() end)
end
