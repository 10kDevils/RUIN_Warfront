-- RUIN Warfront: the automatic Most Wanted list (from RUIN Muster 0.9.14)
-- When an enemy player kills a RUIN member, that member's RUIN tells the org
-- who did it (from the game's death recap, or failing that the enemy player
-- near you who had you targeted). The killers of RUIN members, most kills
-- first over the last week, are the Most Wanted. When RUIN members kill
-- enemy players (honorable kills), that counts on the Slayers list, and
-- killing someone on the Most Wanted list is announced. The radar warns when
-- a Most Wanted player is near (Radar.lua), and their nameplate is marked.
-- Your own kills and deaths also go to your record and the kill announcer.
-- Members whose Muster is older than the move still send WANTED and SLAY
-- under Muster's name; those count too.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS

local Wanted = {}
ns.Wanted = Wanted

local WEEK = 7 * 86400
local KEEP = 30 * 86400
local DEDUPE = 20                -- the same kill reported twice within this many seconds counts once
local HOSTILE_PLAYER = 0x440     -- COMBATLOG_OBJECT_TYPE_PLAYER | COMBATLOG_OBJECT_REACTION_HOSTILE

local M, db
local U = ns.U

local function now() return GetServerTime() end
local function short(n) return R.Util.ShortName(n or "?") end
local function secret(v) return issecretvalue and issecretvalue(v) end
local function key(n) return short(n):lower() end
local function band(a, b) return (bit and bit.band and bit.band(a, b)) or (a % (b * 2) >= b and b or 0) end

local rowCache, rowCacheAt = {}, 0    -- Wanted.Row, for the radar and marks
local function store()
    db = ns.db
    db.wanted = type(db.wanted) == "table" and db.wanted or {}
    db.wanted.deaths = type(db.wanted.deaths) == "table" and db.wanted.deaths or {}   -- { k = killer, kg, v = victim, vg, z, t }
    db.wanted.kills = type(db.wanted.kills) == "table" and db.wanted.kills or {}     -- { k = RUIN member, v = enemy, vg, z, t }
    return db.wanted
end

local function prune(list)
    for i = #list, 1, -1 do if now() - (list[i].t or 0) > KEEP then table.remove(list, i) end end
end

-- the whole list: shared history comes in out of order
-- (the time is compared first: names are only worked out for the few entries
-- within DEDUPE seconds, not for every entry of the month)
local function seen(list, a, b, t)
    local ka, kb
    for i = #list, 1, -1 do
        local e = list[i]
        if math.abs((e.t or 0) - t) <= DEDUPE then
            ka, kb = ka or key(a), kb or key(b)
            if key(e.k) == ka and key(e.v) == kb then return true end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Who killed you
---------------------------------------------------------------------------
-- From the death recap: the killing blow is the newest row with overkill.
function Wanted.KillerFromRecap()
    if not (C_DeathRecap and C_DeathRecap.HasRecapEvents and C_DeathRecap.GetRecapEvents) then return nil end
    local ok, has = pcall(C_DeathRecap.HasRecapEvents)
    if not ok or not has then return nil end
    local ok2, rows = pcall(C_DeathRecap.GetRecapEvents)
    if not ok2 or type(rows) ~= "table" then return nil end
    for _, r in ipairs(rows) do
        if type(r) == "table" and (tonumber(r.overkill) or -1) >= 0 then
            local flags = tonumber(r.sourceFlags) or 0
            local name = r.sourceName
            if type(name) == "string" and not secret(name) and band(flags, HOSTILE_PLAYER) == HOSTILE_PLAYER then
                return name
            end
            return nil
        end
    end
    return nil
end

-- Failing that: an enemy player near you who had you targeted.
function Wanted.KillerNearby()
    for i = 1, 40 do
        local unit = "nameplate" .. i
        if UnitExists(unit) and UnitIsPlayer(unit) and UnitIsEnemy and UnitIsEnemy("player", unit)
            and UnitExists(unit .. "target") and UnitIsUnit(unit .. "target", "player") then
            local name, realm = UnitName(unit)
            if name and not secret(name) then
                local g = GetGuildInfo and GetGuildInfo(unit)
                return (realm and realm ~= "") and (name .. "-" .. realm) or name, (not secret(g)) and g or nil
            end
        end
    end
    return nil
end

local function myZone() return (GetRealZoneText and GetRealZoneText()) or "" end

local function onDeath()
    C_Timer.After(0.5, function()
        local killer, guild = Wanted.KillerFromRecap()
        if not killer then killer, guild = Wanted.KillerNearby() end
        if not killer then return end
        local p = R:GetPlayer()
        local d = { k = killer, kg = guild, v = p.name, vg = p.guild, z = myZone(), t = now() }
        Wanted.AddDeath(d, p.name)
        if ns.Stats then ns.Stats.OnDeath(killer, guild) end
        if U.practicing() then return end
        M:Send("WANTED", d, "ORG", nil, R.PRIORITY.NORMAL)
    end)
end
-- A death with nobody to blame still ends your streak.
local function onDeathEvent()
    C_Timer.After(0.6, function()
        if not (Wanted.KillerFromRecap() or Wanted.KillerNearby()) and ns.Stats then ns.Stats.OnDeath(nil) end
    end)
    onDeath()
end

function Wanted.AddDeath(d, sender)
    if type(d) ~= "table" or type(d.k) ~= "string" then return end
    local w = store()
    local t = tonumber(d.t) or now()
    if R.SaneTime and not R:SaneTime(t) then return end              -- never in the future
    local victim = type(d.v) == "string" and d.v or sender
    if seen(w.deaths, d.k, victim, t) then return end
    local e = { k = d.k:sub(1, 48), kg = type(d.kg) == "string" and d.kg:sub(1, 48) or nil, v = victim:sub(1, 48),
                vg = type(d.vg) == "string" and d.vg:sub(1, 48) or nil, z = type(d.z) == "string" and d.z:sub(1, 40) or "", t = t }
    w.deaths[#w.deaths + 1] = e
    prune(w.deaths)
    rowCache = {}
    local row = Wanted.Row(e.k)
    if row and row.week >= 3 and row.week % 3 == 0 and now() - t < 600 then      -- not for catch-up history
        M:Toast(("%s%s|r has killed %d RUIN members this week (last: %s in %s)."):format(C.bad, short(e.k), row.week, short(e.v), e.z), { sound = true })
    end
    Wanted.Refresh()
end

---------------------------------------------------------------------------
-- Your kills (honorable kills, and the combat log's party kills when the game gives them)
---------------------------------------------------------------------------
local lastKill = {}

local function reportKill(victim, guild)
    if type(victim) ~= "string" or victim == "" or secret(victim) then return end
    -- the same player can't die twice this fast; two nobody could name can
    local again = victim == ns.Stats.UNNAMED and 1 or DEDUPE
    if lastKill[key(victim)] and GetTime() - lastKill[key(victim)] < again then return end
    lastKill[key(victim)] = GetTime()
    local p = R:GetPlayer()
    local d = { k = p.name, v = victim, vg = guild, z = myZone(), t = now() }
    Wanted.AddKill(d, p.name)
    -- your record and the announcer: the streak and multikill go with the kill
    local feat = ns.Stats and ns.Stats.OnKill(victim, guild) or nil
    if feat then d.s, d.x = feat.streak, feat.multiLabel end
    if U.practicing() then return end
    M:Send("SLAY", d, "ORG", nil, R.PRIORITY.NORMAL)
end
Wanted.ReportKill = reportKill

-- Is this name one of the org's members (any guild of it)?
local function orgMember(name)
    if type(name) ~= "string" or name == "" then return false end
    if R.IsMember and R:IsMember(name) then return true end
    local ok, list = pcall(R.GetOrgMembers, R)
    if ok and type(list) == "table" then
        for _, m in ipairs(list) do if m.name and key(m.name) == key(name) then return true end end
    end
    return false
end
Wanted.OrgMember = orgMember

function Wanted.AddKill(d, sender)
    if type(d) ~= "table" or type(d.v) ~= "string" then return end
    local w = store()
    local t = tonumber(d.t) or now()
    if R.SaneTime and not R:SaneTime(t) then return end
    local slayer = type(d.k) == "string" and d.k or sender
    if seen(w.kills, slayer, d.v, t) then return end
    local e = { k = slayer:sub(1, 48), v = d.v:sub(1, 48), vg = type(d.vg) == "string" and d.vg:sub(1, 48) or nil,
                z = type(d.z) == "string" and d.z:sub(1, 40) or "", t = t }
    w.kills[#w.kills + 1] = e
    prune(w.kills)
    local fresh = now() - t < 600
    local row = Wanted.Row(e.v)
    if row and row.week > 0 and fresh then
        M:Toast(("Revenge! %s killed Most Wanted %s%s|r."):format(W.ClassName(e.k), C.bad, short(e.v)), { sound = true })
    end
    -- another member's spree or multikill (the announcer's line in chat)
    if fresh and not U.same(slayer, R:GetPlayer().name) and ns.Announcer then ns.Announcer.OrgKill(slayer, e.v, tonumber(d.s), d.x) end
    Wanted.Refresh()
end

-- "Grimtusk dies, honorable kill Rank: Sergeant (Estimated Honor Points: 12)",
-- or without the rank on clients with no PvP ranks (Retail 12, WoW Forever):
-- "Grimtusk dies, honorable kill (12 Honor Points)". Every wording the game
-- has is tried, then the part every one of them starts with.
local honorPatterns
local function toPattern(g)
    g = g:gsub("%%%d%$", "%%")                                  -- positional %1$s -> %s
    g = g:gsub("%%[%d%.]*f", "\3"):gsub("%%s", "\1"):gsub("%%d", "\2")
    g = g:gsub("([%(%)%.%-%+%[%]%?%*%^%$%%])", "%%%1")          -- everything else is plain text
    g = g:gsub("\1", "(.-)"):gsub("\2", "%%d+"):gsub("\3", "[%%d%%.]+")
    return "^" .. g .. "$"
end
function Wanted.HonorVictim(text)
    if type(text) ~= "string" or secret(text) then return nil end
    if not honorPatterns then
        honorPatterns = {}
        for _, name in ipairs({ "COMBATLOG_HONORGAIN", "COMBATLOG_HONORGAIN_NO_RANK", "COMBATLOG_HONORGAIN_EXHAUSTION1",
                                "COMBATLOG_HONORGAIN_EXHAUSTION1_NO_RANK" }) do
            local g = rawget(_G, name)
            if type(g) == "string" and g:find("%s", 1, true) then honorPatterns[#honorPatterns + 1] = toPattern(g) end
        end
        honorPatterns[#honorPatterns + 1] = toPattern("%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)")
        honorPatterns[#honorPatterns + 1] = toPattern("%s dies, honorable kill (Estimated Honor Points: %d)")
    end
    for _, pat in ipairs(honorPatterns) do
        local v = text:match(pat)
        if v and v ~= "" then return v end
    end
    return text:match("^(.-) dies, honorable kill") or text:match("^(.-) has died, honorable kill")
end

local lastHonor = -999
local function onHonor(_, text)
    local victim = Wanted.HonorVictim(text)
    if victim and victim ~= "" then lastHonor = GetTime(); reportKill(victim) end
end

-- Backup: the game counts your honorable kills even when its kill message
-- can't be read (a hidden value) or never comes. When the count goes up and no
-- message named the kill, the dead enemy player you were targeting gets it.
local hkCount
local function lifetimeKills()
    if not GetPVPLifetimeStats then return nil end
    local ok, hk = pcall(GetPVPLifetimeStats)
    hk = ok and tonumber(hk) or nil
    if hk and secret(hk) then return nil end
    return hk
end
local function deadEnemyName()
    for _, unit in ipairs({ "target", "focus", "mouseover" }) do
        if UnitExists and UnitExists(unit) and UnitIsPlayer(unit) and UnitIsDead and UnitIsDead(unit)
            and (not UnitIsEnemy or UnitIsEnemy("player", unit)) then
            local name, realm = UnitName(unit)
            if type(name) == "string" and not secret(name) then
                local g = GetGuildInfo and GetGuildInfo(unit)
                return (realm and realm ~= "" and not secret(realm)) and (name .. "-" .. realm) or name, (type(g) == "string" and not secret(g)) and g or nil
            end
        end
    end
    return nil
end
local function onKillsChanged()
    local hk = lifetimeKills()
    local before = hkCount
    hkCount = hk or hkCount
    if hk and before and hk <= before then return end
    local victim, guild = deadEnemyName()
    C_Timer.After(2, function()
        if GetTime() - lastHonor < 4 then return end                -- the message named it
        reportKill(victim or ns.Stats.UNNAMED, guild)
    end)
end
Wanted.OnKillsChanged = onKillsChanged

local function onCombatLog()
    if not CombatLogGetCurrentEventInfo then return end
    local ok, _, sub, _, srcGUID, _, _, _, _, destName, destFlags = pcall(CombatLogGetCurrentEventInfo)
    if not ok or sub ~= "PARTY_KILL" or srcGUID ~= R:GetPlayerGUID() then return end
    if band(tonumber(destFlags) or 0, HOSTILE_PLAYER) == HOSTILE_PLAYER then reportKill(destName) end
end

---------------------------------------------------------------------------
-- The lists
---------------------------------------------------------------------------
-- A killer's numbers: { name, guild, week, total, last, zone, victims }
-- One killer's row, as MostWanted(true) has it (asked for every enemy
-- nameplate, so only that killer's deaths are counted, with no sort)
function Wanted.Row(name)
    local want, r = key(name), nil
    if GetTime() - rowCacheAt > 30 then rowCache, rowCacheAt = {}, GetTime() end
    local hit = rowCache[want]
    if hit ~= nil then return hit or nil end
    for _, d in ipairs(store().deaths) do
        if key(d.k) == want then
            r = r or { name = d.k, week = 0, total = 0, last = 0, victims = {} }
            r.total = r.total + 1
            if now() - d.t <= WEEK then r.week = r.week + 1 end
            if d.t > r.last then r.last, r.zone = d.t, d.z end
            r.guild = d.kg or r.guild
            r.victims[short(d.v)] = true
        end
    end
    if not r then rowCache[want] = false; return nil end
    local n = 0
    for _ in pairs(r.victims) do n = n + 1 end
    r.victimCount = n
    rowCache[want] = r
    return r
end
function Wanted.ForgetRows() rowCache = {} end

function Wanted.MostWanted(all)
    local by = {}
    for _, d in ipairs(store().deaths) do
        local r = by[key(d.k)] or { name = d.k, week = 0, total = 0, last = 0, victims = {} }
        r.total = r.total + 1
        if now() - d.t <= WEEK then r.week = r.week + 1 end
        if d.t > r.last then r.last, r.zone = d.t, d.z end
        r.guild = d.kg or r.guild
        r.victims[short(d.v)] = true
        by[key(d.k)] = r
    end
    local out = {}
    for _, r in pairs(by) do
        local n = 0
        for _ in pairs(r.victims) do n = n + 1 end
        r.victimCount = n
        if all or r.week > 0 then out[#out + 1] = r end
    end
    table.sort(out, function(a, b)
        if a.week ~= b.week then return a.week > b.week end
        if a.total ~= b.total then return a.total > b.total end
        return a.last > b.last
    end)
    return out
end

function Wanted.Slayers()
    local by = {}
    for _, k in ipairs(store().kills) do
        local r = by[key(k.k)] or { name = k.k, week = 0, total = 0, last = 0, wanted = 0 }
        r.total = r.total + 1
        if now() - k.t <= WEEK then r.week = r.week + 1 end
        if k.t > r.last then r.last, r.lastVictim = k.t, k.v end
        by[key(k.k)] = r
    end
    local out = {}
    for _, r in pairs(by) do out[#out + 1] = r end
    table.sort(out, function(a, b) if a.week ~= b.week then return a.week > b.week end return a.total > b.total end)
    return out
end

-- Recent deaths and kills together, newest first.
function Wanted.Feed()
    local out = {}
    for _, d in ipairs(store().deaths) do out[#out + 1] = { death = true, e = d } end
    for _, k in ipairs(store().kills) do out[#out + 1] = { kill = true, e = k } end
    table.sort(out, function(a, b) return a.e.t > b.e.t end)
    for i = #out, 61, -1 do out[i] = nil end
    return out
end

-- Someone connected (Warfront's ASK): bring them up to date on the last week.
-- Every member sends their own kills and deaths (nobody else can vouch for
-- them), and one member, whoever goes first, passes on everything else the
-- org saw while they were away, marked as passed on (r).
local lastHeard, sharePending = -999, false
local function lastWeek(list, keep, limit)
    local out = {}
    for i = #list, 1, -1 do
        local e = list[i]
        if now() - (e.t or 0) <= WEEK and keep(e) then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return a.t > b.t end)
    for i = #out, limit + 1, -1 do out[i] = nil end
    return out
end
function Wanted.Share()
    if sharePending then return end
    sharePending = true
    local asked = GetTime()
    local me = key(R:GetPlayer().name)
    -- your own, soon
    C_Timer.After(1 + math.random() * 4, function()
        for _, k in ipairs(lastWeek(store().kills, function(e) return key(e.k) == me end, 40)) do
            M:Send("SLAY", { v = k.v, vg = k.vg, z = k.z, t = k.t }, "ORG", nil, R.PRIORITY.BULK)
        end
        for _, d in ipairs(lastWeek(store().deaths, function(e) return key(e.v) == me end, 40)) do
            M:Send("WANTED", { k = d.k, kg = d.kg, v = d.v, vg = d.vg, z = d.z, t = d.t }, "ORG", nil, R.PRIORITY.BULK)
        end
    end)
    -- everyone else's, from one member
    C_Timer.After(6 + math.random() * 10, function()
        sharePending = false
        if lastHeard >= asked then return end
        for _, d in ipairs(lastWeek(store().deaths, function(e) return key(e.v) ~= me end, 60)) do
            M:Send("WANTED", { k = d.k, kg = d.kg, v = d.v, vg = d.vg, z = d.z, t = d.t, r = 1 }, "ORG", nil, R.PRIORITY.BULK)
        end
        for _, k in ipairs(lastWeek(store().kills, function(e) return key(e.k) ~= me end, 60)) do
            M:Send("SLAY", { k = k.k, v = k.v, vg = k.vg, z = k.z, t = k.t, r = 1 }, "ORG", nil, R.PRIORITY.BULK)
        end
    end)
end

---------------------------------------------------------------------------
-- The Most Wanted, Slayers and Recent tabs (Wanted > ...)
---------------------------------------------------------------------------
local INFO = {
    ["Most Wanted"] = { "Enemy players who killed RUIN members this week, most kills first. Built automatically.", "Nobody has killed a RUIN member this week." },
    Slayers = { "RUIN members' kills of enemy players this week (honorable kills).", "No kills recorded yet." },
    Recent = { "The latest deaths and kills across the org.", "Nothing yet." },
}
local views = {}            -- view name -> { page, info, list }

function Wanted.Build(page, view)
    view = view or "Most Wanted"
    local v = { page = page }
    views[view] = v
    v.info = W.Label(page, C.dim .. INFO[view][1] .. "|r", "GameFontHighlightSmall")
    v.info:SetPoint("TOPLEFT", 2, -4)
    v.info:SetPoint("RIGHT", page, "RIGHT", -4, 0)
    v.info:SetJustifyH("LEFT")
    v.info:SetWordWrap(false)
    v.list = W.List(page, 22, function(row)
        row.a = W.Label(row, "")
        row.a:SetPoint("LEFT", 6, 0); row.a:SetWordWrap(false)
        row.b = W.Label(row, "", "GameFontHighlightSmall")
        row.b:SetWordWrap(false)
        -- the first column's width: a name (Most Wanted, Slayers), or "who killed whom" (Recent)
        function row.Columns(w)
            if row.colW == w then return end
            row.colW = w
            row.a:SetWidth(w)
            row.b:ClearAllPoints()
            row.b:SetPoint("LEFT", w + 10, 0); row.b:SetPoint("RIGHT", row, "RIGHT", -110, 0)
        end
        row.Columns(200)
        row.btn = W.Button(row, "Bounty", 70)
        row.btn:SetPoint("RIGHT", -2, 0)
    end, function(row, e)
        row.btn:Hide()
        row.Columns((e.mw or e.sl) and 200 or 420)
        if e.mw then
            local r = e.mw
            row.a:SetText(("%s%d.|r %s%s|r%s"):format(C.dim, e.i, C.bad, short(r.name), r.guild and (C.dim .. " <" .. r.guild .. ">|r") or ""))
            row.b:SetText(("%s%d|r this week  ·  %d in all  ·  %d victims  ·  %slast %s%s|r"):format(C.white, r.week, r.total, r.victimCount,
                C.dim, W.Ago(math.max(60, now() - r.last)), r.zone and r.zone ~= "" and (" in " .. r.zone) or ""))
            row.btn:SetScript("OnClick", function() ns.Bounties.Post(short(r.name), "Player", "Most Wanted") end)
            row.btn:Show()
        elseif e.sl then
            local r = e.sl
            row.a:SetText(("%s%d.|r %s"):format(C.dim, e.i, W.ClassName(r.name)))
            row.b:SetText(("%s%d|r this week  ·  %d in all  ·  %slast: %s|r"):format(C.white, r.week, r.total, C.dim, short(r.lastVictim)))
        else
            local d = e.e
            if e.death then
                row.a:SetText(C.bad .. short(d.k) .. "|r " .. C.dim .. "killed|r " .. short(d.v))
            else
                row.a:SetText(C.good .. short(d.k) .. "|r " .. C.dim .. "killed|r " .. short(d.v))
            end
            row.b:SetText(C.dim .. (d.z ~= "" and (d.z .. "  ·  ") or "") .. W.Ago(math.max(60, now() - d.t)) .. "|r")
        end
    end)
    v.list:SetEmptyText(INFO[view][2])
    v.list.frame:SetPoint("TOPLEFT", 0, -24)
    v.list.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    page:SetScript("OnShow", Wanted.Refresh)
end

function Wanted.Refresh()
    for view, v in pairs(views) do
        if v.page:IsVisible() then
            local items = {}
            if view == "Slayers" then
                for i, r in ipairs(Wanted.Slayers()) do items[#items + 1] = { sl = r, i = i } end
            elseif view == "Recent" then
                items = Wanted.Feed()
            else
                for i, r in ipairs(Wanted.MostWanted(false)) do items[#items + 1] = { mw = r, i = i } end
            end
            v.list:SetItems(items)
        end
    end
end

function Wanted.Count() return #Wanted.MostWanted(false) end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
-- a death is the sender's own (the victim is whoever sent it), except passing
-- on an org member's death from the last week (r)
local function onWanted(_, d, sender)
    if type(d) ~= "table" then return end
    if d.r then
        lastHeard = GetTime()                -- someone is already passing the week on
        if not orgMember(d.v) then return end
    else
        d.v = sender
    end
    Wanted.AddDeath(d, sender)
end
-- a kill is the sender's own: nobody claims kills for someone else, except
-- passing on an org member's kill from the last week (r)
local function onSlay(_, d, sender)
    if type(d) ~= "table" then return end
    if d.r then
        lastHeard = GetTime()
        if not orgMember(d.k) then return end
    else
        d.k = sender
    end
    Wanted.AddKill(d, sender)
end

function Wanted.Init()
    M, db = ns.WF, ns.db
    store()
    M:Listen("WANTED", onWanted)
    M:Listen("SLAY", onSlay)
    M:ListenRaw("Muster:WANTED", onWanted)
    M:ListenRaw("Muster:SLAY", onSlay)
    M:RegisterEvent("PLAYER_DEAD", onDeathEvent)
    M:RegisterEvent("CHAT_MSG_COMBAT_HONOR_GAIN", onHonor)
    hkCount = lifetimeKills()
    pcall(M.RegisterEvent, M, "PLAYER_PVP_KILLS_CHANGED", onKillsChanged)
    -- Retail 12 and WoW Forever keep the combat log for Blizzard's UI:
    -- registering it there raises the "blocked from an action" popup, so RUIN
    -- Core skips it on those clients. Kills and deaths still come from honor
    -- messages and your own death.
    pcall(M.RegisterEvent, M, "COMBAT_LOG_EVENT_UNFILTERED", onCombatLog)
    -- Most Wanted players' nameplates are marked
    ns.Marks.Add("wanted", function(name)
        local r = Wanted.Row(name)
        if r and r.week > 0 then
            return "Interface\\Minimap\\Tracking\\Target", nil, ("%sMost Wanted|r: %d RUIN kills this week"):format(C.bad, r.week)
        end
    end)
end
