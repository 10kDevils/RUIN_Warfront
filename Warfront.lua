-- RUIN Warfront: world PvP for the RUIN org.
-- What it does:
--   * Radar (Radar.lua): the enemy players you can see, up to 60 yards (the
--     game's nameplate distance), with stealth alerts, known healers marked
--     and Kill on Sight, Most Wanted and bountied players called out.
--   * Kill on Sight (KoS.lua): shared lists of enemy players and guilds, for
--     the whole org or one guild; seeing one tells the org where.
--   * Most Wanted (Wanted.lua) and bounties (Bounties.lua), moved here from
--     RUIN Muster, and enemy sightings (Sightings.lua): "Enemy group" and
--     "Under attack" reports with map pins, which contest Muster's rally points.
--   * The War Room (WarRoom.lua): squads, leaders, objectives and after-action
--     reports on RUIN Muster's events.
--   * Your record (Stats.lua): kills, deaths, streaks, rivals and achievements,
--     and the kill announcer (Announcer.lua): sprees and multikills on screen
--     with the game's own sounds, and the org's sprees in your chat.
-- WoW Forever keeps the combat log from addons, so everything here is seen
-- through nameplates, targets, casts and the game's kill and death messages.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then
    print("|cff54b7d9[RUIN]|r Warfront needs a newer RUIN Core.")
    return
end
local W = R.Widgets
local C = W.COLORS

local WF = R:RegisterModule("Warfront", { version = "0.3.3" })
ns.WF = WF

local DB_VERSION = 2
local DEFAULTS = {
    practice = false,
    radar = { on = true, plates = true, window = true, alerts = "kos", stealth = true, healers = true, sound = true },
    kos = { list = {}, share = true },
    healers = {},
    announce = { on = true, sound = true, org = true, size = 1 },
    sightings = { alerts = { enemy = true, attack = true, kos = true }, pins = true },
    wanted = nil, bounties = {}, claims = {},
    stats = {},
}

---------------------------------------------------------------------------
-- Shared helpers (the other files use ns.U)
---------------------------------------------------------------------------
local U = {}
ns.U = U
function U.now() return GetServerTime() end
function U.short(n) return R.Util.ShortName(n or "?") end
function U.key(n) return U.short(n):lower() end
function U.secret(v) return issecretvalue ~= nil and issecretvalue(v) == true end
function U.same(a, b)
    if R.SameName then return R:SameName(a, b) end
    return U.key(a) == U.key(b)
end
function U.band(a, b) return (bit and bit.band and bit.band(a, b)) or (a % (b * 2) >= b and b or 0) end
function U.zone() return (GetRealZoneText and GetRealZoneText()) or "" end
function U.sane(t)
    t = tonumber(t)
    if not t then return nil end
    if R.SaneTime then return R:SaneTime(t) end
    return t
end
-- Practice: on with the page's check box or /wf practice, and by itself while
-- not connected to RUIN. Practice things stay on your own screen.
function U.practicing() return (ns.db and ns.db.practice) or not R:IsConnected() end
-- Officers, the org admin and the Technical Officer may take down anyone's
-- entries; everyone else only their own.
function U.moderator(name)
    if R.IsModeratorName then return R:IsModeratorName(name) == true end
    return R:IsOfficerName(name)
end
function U.amModerator()
    local me = R:GetPlayer()
    return R:IsOfficer() or (me and me.name and U.moderator(me.name)) or false
end
-- Where you are: "Sub, Zone 45,62", map, x, y.
function U.where()
    local zone = GetZoneText and GetZoneText() or "?"
    local sub = GetSubZoneText and GetSubZoneText() or ""
    local coords = ""
    local map, x, y = R.Map:PlayerPos()
    if map then coords = (" %d,%d"):format(x * 100, y * 100) end
    return (sub ~= "" and (sub .. ", ") or "") .. zone .. coords, map, x, y
end
-- The name (with realm when it's another) and guild of a unit you can see,
-- or nil when the game hides them.
function U.unitInfo(unit)
    if not (unit and UnitExists and UnitExists(unit)) then return nil end
    local ok, name, realm = pcall(UnitName, unit)
    if not ok or type(name) ~= "string" or U.secret(name) or name == "" or name == UNKNOWNOBJECT then return nil end
    if realm and realm ~= "" and not U.secret(realm) then name = name .. "-" .. realm end
    local guild = GetGuildInfo and GetGuildInfo(unit)
    if U.secret(guild) or type(guild) ~= "string" then guild = nil end
    local _, class = UnitClass(unit)
    if U.secret(class) then class = nil end
    local level = UnitLevel and UnitLevel(unit)
    if U.secret(level) then level = nil end
    return name, guild, class, level
end
-- An enemy player (not you, not a friend).
function U.isEnemyPlayer(unit)
    if not (unit and UnitExists and UnitExists(unit) and UnitIsPlayer and UnitIsPlayer(unit)) then return false end
    if UnitIsUnit and UnitIsUnit(unit, "player") then return false end
    local ok, enemy = pcall(function()
        if UnitIsEnemy then return UnitIsEnemy("player", unit) end
        return UnitCanAttack and UnitCanAttack("player", unit)
    end)
    return ok and enemy == true
end
-- Kinds of entries go on the guild channel when marked guild-only, else the org's.
function U.scope(guildOnly) return guildOnly and "GUILD" or "ORG" end

-- Game sounds (WoW's own): by SOUNDKIT name, then by number, quietly.
function U.sound(names, fallback)
    if not PlaySound then return end
    local kit = SOUNDKIT or {}
    for _, n in ipairs(type(names) == "table" and names or { names }) do
        local id = kit[n]
        if id and pcall(PlaySound, id, "Master") then return end
    end
    if fallback then pcall(PlaySound, fallback, "Master") end
end

-- Sends a message, and also under Muster's name to members whose Muster is
-- older than the move (they still run these lists there).
function U.send(kind, data, scope, priority, target)
    WF:Send(kind, data, scope or "ORG", target, priority or R.PRIORITY.NORMAL)
end

---------------------------------------------------------------------------
-- Saved data: RUIN_WarfrontDB. The October 2026 Warfront's data (objectives)
-- is set aside; Muster's PvP lists come along once.
---------------------------------------------------------------------------
local function deepDefaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            if type(v) == "table" then dst[k] = {}; deepDefaults(dst[k], v) else dst[k] = v end
        elseif type(v) == "table" and type(dst[k]) == "table" and next(v) ~= nil then
            deepDefaults(dst[k], v)
        end
    end
end

function ns.MigrateFromMuster(db)
    local m = type(RUIN_MusterDB) == "table" and RUIN_MusterDB or nil
    if not m or m.movedToWarfront then return false end
    if type(m.wanted) == "table" then
        -- merged with what Warfront has already (it may have run with Muster off)
        if type(db.wanted) ~= "table" then db.wanted = m.wanted
        else
            for _, list in ipairs({ "deaths", "kills" }) do
                local into = type(db.wanted[list]) == "table" and db.wanted[list] or {}
                local have = {}
                for _, e in ipairs(into) do have[tostring(e.k) .. "|" .. tostring(e.v) .. "|" .. tostring(e.t)] = true end
                for _, e in ipairs(type(m.wanted[list]) == "table" and m.wanted[list] or {}) do
                    if not have[tostring(e.k) .. "|" .. tostring(e.v) .. "|" .. tostring(e.t)] then into[#into + 1] = e end
                end
                table.sort(into, function(x, y) return (x.t or 0) < (y.t or 0) end)
                db.wanted[list] = into
            end
        end
    end
    if type(m.bounties) == "table" then
        for id, b in pairs(m.bounties) do db.bounties[id] = db.bounties[id] or b end
    end
    if type(m.claims) == "table" then
        for id, c in pairs(m.claims) do db.claims[id] = db.claims[id] or c end
    end
    if type(m.world) == "table" and type(m.world.alerts) == "table" then
        for _, k in ipairs({ "enemy", "attack" }) do
            if m.world.alerts[k] ~= nil then db.sightings.alerts[k] = m.world.alerts[k] end
        end
        if m.world.pins ~= nil then db.sightings.pins = m.world.pins end
    end
    if m.practice ~= nil then db.practice = m.practice end
    m.wanted, m.bounties, m.claims = nil, nil, nil
    m.movedToWarfront = GetServerTime()
    return true
end

local function loadDB()
    if type(RUIN_WarfrontDB) ~= "table" or RUIN_WarfrontDB.v ~= DB_VERSION then
        local old = type(RUIN_WarfrontDB) == "table" and RUIN_WarfrontDB or nil
        RUIN_WarfrontDB = { v = DB_VERSION, retired = old and next(old) and old or nil }
    end
    local db = RUIN_WarfrontDB
    deepDefaults(db, DEFAULTS)
    ns.db = db
    if ns.MigrateFromMuster(db) then
        C_Timer.After(8, function()
            WF:Print("Most Wanted, bounties and enemy sightings moved here from RUIN Muster, with everything you had.")
        end)
    end
    return db
end

---------------------------------------------------------------------------
-- The Warfront tab
---------------------------------------------------------------------------
local TABS = { "Radar", "Wanted", "Kill on Sight", "Sightings", "War Room", "Record", "Settings" }
local SUBS = { Wanted = { "Most Wanted", "Bounties" } }
local ui = {}
ns.UI = ui
local function tabIndex(name) for i, n in ipairs(TABS) do if n == name then return i end end end

local function refreshPage()
    if not (ui.tabs and ui.panel and ui.panel:IsVisible()) then return end
    local name = TABS[ui.tabs.selected or 1]
    if name == "Radar" then ns.Radar.RefreshPage()
    elseif name == "Wanted" then
        if (ui.sub.Wanted.selected or 1) == 1 then ns.Wanted.Refresh() else ns.Bounties.Refresh() end
    elseif name == "Kill on Sight" then ns.KoS.Refresh()
    elseif name == "Sightings" then ns.Sightings.Refresh()
    elseif name == "War Room" then if ns.WarRoom then ns.WarRoom.Refresh() end
    elseif name == "Record" then ns.Stats.Refresh()
    elseif name == "Settings" then ns.Settings.Refresh() end
    local nw, nb = ns.Wanted.Count(), #ns.Bounties.Active()
    ui.sub.Wanted:SetLabel(1, nw > 0 and ("Most Wanted (" .. nw .. ")") or "Most Wanted")
    ui.sub.Wanted:SetLabel(2, nb > 0 and ("Bounties (" .. nb .. ")") or "Bounties")
    ui.tabs:SetLabel(tabIndex("Wanted"), (nw + nb) > 0 and ("Wanted (" .. (nw + nb) .. ")") or "Wanted")
    local ns_ = #ns.Sightings.Active()
    ui.tabs:SetLabel(tabIndex("Sightings"), ns_ > 0 and ("Sightings (" .. ns_ .. ")") or "Sightings")
    local nr = ns.Radar.Count()
    ui.tabs:SetLabel(tabIndex("Radar"), nr > 0 and ("Radar (" .. nr .. ")") or "Radar")
end
ns.RefreshPage = refreshPage

local function buildPage(panel)
    ui.panel = panel
    ui.tabs = W.SubTabs(panel, TABS, function() refreshPage() end)
    ui.sub = {}
    for name, names in pairs(SUBS) do
        ui.sub[name] = W.SubTabs(ui.tabs.pages[tabIndex(name)], names, function() refreshPage() end)
    end
    ns.Radar.BuildPage(ui.tabs.pages[tabIndex("Radar")])
    ns.Wanted.Build(ui.sub.Wanted.pages[1])
    ns.Bounties.Build(ui.sub.Wanted.pages[2])
    ns.KoS.Build(ui.tabs.pages[tabIndex("Kill on Sight")])
    ns.Sightings.Build(ui.tabs.pages[tabIndex("Sightings")])
    if ns.WarRoom then ns.WarRoom.Build(ui.tabs.pages[tabIndex("War Room")]) end
    ns.Stats.Build(ui.tabs.pages[tabIndex("Record")])
    ns.Settings.Build(ui.tabs.pages[tabIndex("Settings")])
    panel:SetScript("OnShow", function() refreshPage() end)
    ui.tabs:Select(1)
end

-- "Radar", "Wanted", "Most Wanted", "Bounties", "Kill on Sight", "Sightings", "War Room", "Record", "Settings"
function WF:SelectSubTab(name)
    if not ui.tabs then return end
    local i = tabIndex(name)
    if i then return ui.tabs:Select(i) end
    for top, names in pairs(SUBS) do
        for j, n in ipairs(names) do
            if n == name then ui.tabs:Select(tabIndex(top)); ui.sub[top]:Select(j); return end
        end
    end
end

function WF:Open(sub)
    self:OpenTab()
    if sub then self:SelectSubTab(sub) end
end

function WF:SetPractice(on)
    ns.db.practice = on and true or false
    if not ns.db.practice then
        -- practice items go when practice ends
        for _, t in ipairs({ ns.db.bounties, ns.db.claims, ns.db.kos.list }) do
            for id, e in pairs(t) do if type(e) == "table" and e.practice then t[id] = nil end end
        end
        ns.Marks.RefreshAll()
    end
    self:Print("Practice mode " .. (ns.db.practice and "on: what you post stays on your screen." or "off."))
    refreshPage()
end

---------------------------------------------------------------------------
-- Settings page
---------------------------------------------------------------------------
local Settings = {}
ns.Settings = Settings
local ALERT_CHOICES = { "Every enemy", "Kill on Sight and wanted", "Off" }
local ALERT_KEY = { ["Every enemy"] = "all", ["Kill on Sight and wanted"] = "kos", ["Off"] = "off" }
local ALERT_LABEL = { all = "Every enemy", kos = "Kill on Sight and wanted", off = "Off" }

function Settings.Build(page)
    local db = ns.db
    local y = 0
    local function header(text)
        local h = W.Header(page, text)
        h:SetPoint("TOPLEFT", 0, y)
        y = y - 22
    end
    local function check(text, get, set, tip)
        local c = W.Check(page, text, get, function(v) set(v); refreshPage() end)
        c:SetPoint("TOPLEFT", 4, y)
        c.tip = tip
        y = y - 24
        return c
    end
    header("Radar")
    check("Radar on", function() return db.radar.on end, function(v) ns.Radar.SetOn(v) end,
        "Watch for enemy players you can see (their nameplates, your target and mouseover).")
    check("Enemy nameplates as far as the game allows", function() return db.radar.plates end, function(v) db.radar.plates = v; ns.Radar.ApplyPlates() end,
        "Turns on enemy nameplates and shows them as far out as the game lets them be seen, up to 60 yards. The radar sees only enemies with a nameplate.")
    check("Radar window when enemies are near", function() return db.radar.window end, function(v) db.radar.window = v; ns.Radar.RefreshWindow() end)
    local alerts = W.Dropdown(page, 250, ALERT_CHOICES, function() return ALERT_LABEL[db.radar.alerts] or "Kill on Sight and wanted" end,
        function(v) db.radar.alerts = ALERT_KEY[v] or "kos" end, "Alert me for: ")
    alerts:SetPoint("TOPLEFT", 4, y); y = y - 30
    check("Stealth alerts", function() return db.radar.stealth end, function(v) db.radar.stealth = v end,
        "Warns when an enemy near you goes into stealth (Stealth, Prowl, Vanish, Shadowmeld).")
    check("Mark enemy healers", function() return db.radar.healers end, function(v) db.radar.healers = v; ns.Marks.RefreshAll() end,
        "Enemy players seen healing are marked on their nameplate, and the org learns who they are.")
    check("Radar sounds", function() return db.radar.sound end, function(v) db.radar.sound = v end)
    header("Kill announcer")
    check("Announce my sprees and multikills", function() return db.announce.on end, function(v) db.announce.on = v end,
        "Killing Spree, Rampage, Dominating, Unstoppable, Godlike; Double Kill, Triple Kill and more, big on your screen.")
    check("With the game's sounds", function() return db.announce.sound end, function(v) db.announce.sound = v end)
    check("Tell me about the org's sprees", function() return db.announce.org end, function(v) db.announce.org = v end,
        "When a RUIN member goes on a spree, a line in your chat.")
    header("Sharing")
    check("Share Kill on Sight sightings with the org", function() return db.kos.share end, function(v) db.kos.share = v end,
        "When you see someone on Kill on Sight, every RUIN member hears where.")
    check("Map pins for enemy sightings", function() return db.sightings.pins end, function(v) db.sightings.pins = v; ns.Sightings.RefreshPins() end)
    check("Practice mode", function() return db.practice end, function(v) WF:SetPractice(v) end,
        "Post bounties, Kill on Sight entries and sightings that stay on your own screen.")
end
function Settings.Refresh() end

---------------------------------------------------------------------------
-- Catching up: someone connected
---------------------------------------------------------------------------
local function onAsk()
    ns.Wanted.Share()
    ns.Bounties.Share()
    ns.KoS.Share()
    ns.Radar.ShareHealers()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
function WF:OnEnable()
    loadDB()
    self:Listen("ASK", onAsk)
    -- RUIN Muster asks when someone connects; with Muster installed that one
    -- question does for both (less traffic at login), and older Musters ask too
    self:ListenRaw("Muster:ASK", onAsk)
    self:AddTab("Warfront", buildPage)
    ns.Marks.Init()
    ns.Stats.Init()
    ns.Announcer.Init()
    ns.Wanted.Init()
    ns.Bounties.Init()
    ns.KoS.Init()
    ns.Sightings.Init()
    ns.Radar.Init()
    if ns.WarRoom then ns.WarRoom.Init() end
    self.WantedList = ns.Wanted          -- for RUIN Core's weekly recap
    R:Subscribe("CHANNELS_CHANGED", function()
        C_Timer.After(7, function()
            if R:IsConnected() and not R:GetModule("Muster") then self:Send("ASK", {}, "ORG") end
        end)
    end)
    C_Timer.NewTicker(30, function() refreshPage() end)
end

---------------------------------------------------------------------------
-- Key bindings and /wf
---------------------------------------------------------------------------
function RUIN_Warfront_Open() WF:Open() end
function RUIN_Warfront_Radar() ns.Radar.ToggleWindow() end
function RUIN_Warfront_Claim() ns.Bounties.ClaimKill() end
function RUIN_Warfront_KoSTarget() ns.KoS.AddTarget() end
function RUIN_Warfront_ReportEnemy() ns.Sightings.Report("enemy", "") end
function RUIN_Warfront_UnderAttack() ns.Sightings.Report("attack", "") end
BINDING_HEADER_RUIN_WARFRONT = "RUIN Warfront"
BINDING_NAME_RUIN_WARFRONT_OPEN = "Open Warfront"
BINDING_NAME_RUIN_WARFRONT_RADAR = "Show or hide the radar"
BINDING_NAME_RUIN_WARFRONT_KOS = "Kill on Sight: add your target"
BINDING_NAME_RUIN_WARFRONT_CLAIM = "Claim bounty kill on target"
BINDING_NAME_RUIN_WARFRONT_ENEMY = "Report enemy group here"
BINDING_NAME_RUIN_WARFRONT_ATTACK = "I'm under attack"

local HELP = {
    "|cffd4a017RUIN Warfront|r",
    "  /wf - open Warfront",
    "  /wf radar - show or hide the radar window  (/wf radar on|off, /wf radar plates)",
    "  /wf kos [name] - Kill on Sight: your target, or a player by name  (/wf kos guild <guild>, /wf kos remove <name>)",
    "  /wf healer [name] - mark your target (or a player) as an enemy healer",
    "  /wf bounty guild|player <name> (reward), /wf claim, /wf confirm",
    "  /wf spot enemy|attack [detail] - report what you see",
    "  /wf stats - your record and achievements;  /wf announce - the kill announcer on or off",
    "  /wf practice - practice mode on or off",
}

local function slash(input)
    input = input or ""
    local cmd, rest = input:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" then
        WF:Open()
    elseif cmd == "radar" then
        local a = rest:lower()
        if a == "on" or a == "off" then ns.Radar.SetOn(a == "on")
        elseif a == "plates" then ns.db.radar.plates = not ns.db.radar.plates; ns.Radar.ApplyPlates()
            WF:Print("Enemy nameplates as far as the game allows: " .. (ns.db.radar.plates and "on" or "left as they were"))
        else ns.Radar.ToggleWindow() end
    elseif cmd == "kos" then
        local sub, arg = rest:match("^(%S*)%s*(.-)$")
        sub = (sub or ""):lower()
        if sub == "guild" then ns.KoS.Add(arg, "G")
        elseif sub == "remove" or sub == "del" then ns.KoS.RemoveByName(arg)
        elseif rest == "" then ns.KoS.AddTarget()
        else ns.KoS.Add(rest, "P") end
    elseif cmd == "healer" then
        ns.Radar.MarkHealer(rest ~= "" and rest or nil)
    elseif cmd == "bounty" then
        local kind, target = rest:match("^(%S+)%s+(.+)$")
        kind = kind and kind:lower()
        if kind ~= "guild" and kind ~= "player" then return WF:Print("Usage: /wf bounty guild|player <name> (reward)") end
        local name, reward = target:match("^(.-)%s*%((.-)%)%s*$")
        ns.Bounties.Post(name or target, kind == "player" and "Player" or "Guild", reward)
    elseif cmd == "claim" then
        ns.Bounties.ClaimKill()
    elseif cmd == "confirm" then
        ns.Bounties.Confirm()
    elseif cmd == "spot" then
        ns.Sightings.Slash(rest)
    elseif cmd == "stats" or cmd == "record" then
        WF:Open("Record")
    elseif cmd == "wanted" then
        WF:Open("Most Wanted")
    elseif cmd == "war" or cmd == "warroom" then
        WF:Open("War Room")
    elseif cmd == "announce" then
        ns.db.announce.on = not ns.db.announce.on
        WF:Print("Kill announcer " .. (ns.db.announce.on and "on." or "off."))
    elseif cmd == "practice" then
        WF:SetPractice(not ns.db.practice)
    else
        for _, l in ipairs(HELP) do WF:Print(l) end
    end
end
ns.Slash = slash
SLASH_RUINWARFRONT1 = "/wf"
SLASH_RUINWARFRONT2 = "/warfront"
SlashCmdList.RUINWARFRONT = slash
