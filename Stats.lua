-- RUIN Warfront: your record
-- Per character: honorable kills, deaths, your current and best streak, your
-- best multikill, how you stand against each enemy player (kills - deaths),
-- by class and by zone, revenge kills, and achievements with a toast when one
-- unlocks. Kills are the game's honorable kills (Wanted.lua sees them);
-- deaths, from your death recap. Kept in RUIN_WarfrontDB, never shared.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local Stats = {}
ns.Stats = Stats

local MULTI_WINDOW = 10               -- seconds between kills that still count as one multikill
local MAX_RIVALS = 400                -- enemy players remembered (the least met go first)

local M
local ui = {}
local session = { kills = 0, deaths = 0, start = 0 }
local multi = { n = 0, last = -999 }
local lastDeath = -999
Stats.UNNAMED = "an enemy player"     -- a kill the game counted without saying who

local function me()
    local s = ns.db.stats
    local k = R:GetPlayerGUID() or (R:GetPlayer().name or "?")
    s[k] = s[k] or {}
    local r = s[k]
    r.name = R:GetPlayer().name
    r.kills = r.kills or 0; r.deaths = r.deaths or 0
    r.streak = r.streak or 0; r.best = r.best or 0; r.bestMulti = r.bestMulti or 0
    r.vs = r.vs or {}; r.class = r.class or {}; r.zone = r.zone or {}
    r.counts = r.counts or {}; r.ach = r.ach or {}
    r.lastKiller = r.lastKiller
    return r
end
Stats.Me = me

---------------------------------------------------------------------------
-- Achievements: { id, name, what, test(record) }
---------------------------------------------------------------------------
local function c(r, k) return r.counts[k] or 0 end
local function classesBeaten(r) local n = 0 for _, v in pairs(r.class) do if v > 0 then n = n + 1 end end return n end
local function zonesWon(r) local n = 0 for _, v in pairs(r.zone) do if v > 0 then n = n + 1 end end return n end
local function nemesisKills(r) local best = 0 for _, v in pairs(r.vs) do if v.k > best then best = v.k end end return best end

local ACH = {}
local function ach(id, name, what, icon, test) ACH[#ACH + 1] = { id = id, name = name, what = what, icon = icon, test = test } end
local function kills(n, name, icon)
    ach("k" .. n, name, n == 1 and "Get your first honorable kill." or ("Get %d honorable kills."):format(n), icon, function(r) return r.kills >= n end)
end
kills(1, "First Blood", "Ability_Warrior_Rampage")
kills(10, "Blooded", "Ability_DualWield")
kills(50, "Soldier", "INV_Sword_04")
kills(100, "Centurion", "INV_Sword_27")
kills(250, "Veteran", "INV_Sword_39")
kills(500, "Warlord", "INV_Sword_48")
kills(1000, "Slayer of a Thousand", "INV_Sword_62")
kills(2500, "Butcher", "Ability_Warrior_Decisivestrike")
kills(5000, "Death Incarnate", "Spell_Shadow_DeathPact")
kills(10000, "The End of All Things", "Spell_Shadow_ShadowWordDominate")
local function streak(n, name, icon) ach("s" .. n, name, ("Kill %d enemies without dying."):format(n), icon, function(r) return r.best >= n end) end
streak(3, "Killing Spree", "Ability_Warrior_BloodFrenzy")
streak(5, "Rampage", "Ability_Druid_Rake")
streak(7, "Dominating", "Ability_Warrior_Bladestorm")
streak(10, "Unstoppable", "Ability_Warrior_Charge")
streak(15, "Godlike", "Spell_Holy_PowerInfusion")
streak(20, "Legendary", "INV_Misc_Head_Dragon_01")
streak(30, "Wicked Sick", "Spell_Shadow_UnholyFrenzy")
local function mk(n, name, icon) ach("m" .. n, name, ("%d kills, each within %ds of the last."):format(n, MULTI_WINDOW), icon, function(r) return r.bestMulti >= n end) end
mk(2, "Double Kill", "Ability_Warrior_Cleave")
mk(3, "Triple Kill", "Ability_Whirlwind")
mk(4, "Multi Kill", "Ability_Warrior_Bladestorm")
mk(5, "Mega Kill", "Spell_Fire_SelfDestruct")
mk(6, "Monster Kill", "Ability_Warrior_Rampage")
ach("rev1", "Revenge", "Kill the last player who killed you.", "Ability_Warrior_Revenge", function(r) return c(r, "revenge") >= 1 end)
ach("rev10", "Served Cold", "Get 10 revenge kills.", "Ability_Warrior_Revenge", function(r) return c(r, "revenge") >= 10 end)
ach("rev50", "Grudge Holder", "Get 50 revenge kills.", "Spell_Shadow_Charm", function(r) return c(r, "revenge") >= 50 end)
ach("end1", "Spree Survivor", "Fall after a streak of 5 or more.", "INV_Misc_Bone_HumanSkull_01", function(r) return c(r, "spreeEnded") >= 1 end)
ach("kos1", "Executioner", "Kill a player on Kill on Sight.", "Interface\\TargetingFrame\\UI-TargetingFrame-Skull", function(r) return c(r, "kos") >= 1 end)
ach("kos25", "Judge, Jury", "Kill 25 players on Kill on Sight.", "Ability_Warrior_Decisivestrike", function(r) return c(r, "kos") >= 25 end)
ach("kos100", "List Keeper", "Kill 100 players on Kill on Sight.", "INV_Misc_Note_02", function(r) return c(r, "kos") >= 100 end)
ach("w1", "Bounty of Justice", "Kill one of RUIN's Most Wanted.", "Ability_Hunter_SniperShot", function(r) return c(r, "wanted") >= 1 end)
ach("w25", "Manhunter", "Kill 25 of RUIN's Most Wanted.", "Ability_Hunter_MarkedForDeath", function(r) return c(r, "wanted") >= 25 end)
ach("b1", "Paid in Full", "Have a bounty kill confirmed.", "INV_Misc_Coin_02", function(r) return c(r, "bounty") >= 1 end)
ach("b10", "Bounty Hunter", "Have 10 bounty kills confirmed.", "INV_Misc_Coin_17", function(r) return c(r, "bounty") >= 10 end)
ach("h1", "Cut the Lifeline", "Kill an enemy healer.", "Spell_Holy_FlashHeal", function(r) return c(r, "healer") >= 1 end)
ach("h50", "Healer Hunter", "Kill 50 enemy healers.", "Spell_Holy_SealOfSalvation", function(r) return c(r, "healer") >= 50 end)
ach("st5", "Eyes Open", "Catch 5 enemies going into stealth.", "Ability_Stealth", function(r) return c(r, "stealth") >= 5 end)
ach("sp10", "Lookout", "Report 10 enemy sightings.", "INV_Misc_Spyglass_03", function(r) return c(r, "spot") >= 10 end)
ach("cls", "Every Class", "Kill enemies of 8 classes.", "INV_Misc_Book_11", function(r) return classesBeaten(r) >= 8 end)
ach("z5", "Wide Reach", "Get kills in 5 zones.", "INV_Misc_Map_01", function(r) return zonesWon(r) >= 5 end)
ach("z15", "Nowhere to Hide", "Get kills in 15 zones.", "INV_Misc_Map02", function(r) return zonesWon(r) >= 15 end)
ach("nem10", "Nemesis", "Kill the same enemy player 10 times.", "Spell_Shadow_DeathScream", function(r) return nemesisKills(r) >= 10 end)
ach("nem25", "Personal Problem", "Kill the same enemy player 25 times.", "Spell_Shadow_SoulLeech_3", function(r) return nemesisKills(r) >= 25 end)
ach("sess10", "Busy Night", "Get 10 kills in one session.", "Spell_Nature_TimeStop", function() return session.kills >= 10 end)
ach("sess25", "Long Night", "Get 25 kills in one session.", "Spell_Nature_TimeStop", function() return session.kills >= 25 end)
ach("flaw", "Flawless", "10 kills in a session, no deaths.", "Spell_Holy_DivineShield", function() return session.kills >= 10 and session.deaths == 0 end)
ach("d100", "Undeterred", "Fall to enemy players 100 times.", "Spell_Holy_Resurrection", function(r) return r.deaths >= 100 end)
Stats.ACH = ACH

local function iconPath(i)
    if i:find("\\") then return i end
    return "Interface\\Icons\\" .. i
end

local function checkAch(r, quiet)
    local got = {}
    for _, a in ipairs(ACH) do
        if not r.ach[a.id] and a.test(r) then
            r.ach[a.id] = GetServerTime()
            got[#got + 1] = a
        end
    end
    if quiet then return end
    for _, a in ipairs(got) do
        M:Toast(("|T%s:18:18|t %sAchievement:|r %s  %s%s|r"):format(iconPath(a.icon), C.gold, a.name, C.dim, a.what), { sound = false })
        U.sound({ "UI_ALERT_ACHIEVEMENT_EARNED", "ACHIEVEMENT_MENU_OPEN" }, 12891)
    end
    if #got > 0 then Stats.Refresh() end
end

---------------------------------------------------------------------------
-- Kills and deaths
---------------------------------------------------------------------------
local function rival(r, name)
    local k = U.key(name)
    local v = r.vs[k]
    if not v then
        local n = 0
        for _ in pairs(r.vs) do n = n + 1 end
        if n >= MAX_RIVALS then
            local worst, wk
            for kk, vv in pairs(r.vs) do
                local s = vv.k + vv.d
                if not worst or s < worst or (s == worst and (vv.t or 0) < (r.vs[wk].t or 0)) then worst, wk = s, kk end
            end
            if wk then r.vs[wk] = nil end
        end
        v = { n = U.short(name), k = 0, d = 0 }
        r.vs[k] = v
    end
    return v
end

-- You killed someone. Returns { streak, multi, multiLabel, first }.
function Stats.OnKill(victim, guild)
    if type(victim) ~= "string" or victim == "" then return nil end
    local r = me()
    r.kills = r.kills + 1
    session.kills = session.kills + 1
    r.streak = r.streak + 1
    if r.streak > r.best then r.best = r.streak end
    local t = GetTime()
    if t - multi.last <= MULTI_WINDOW then multi.n = multi.n + 1 else multi.n = 1 end
    multi.last = t
    if multi.n > r.bestMulti then r.bestMulti = multi.n end
    -- (an unnamed kill counts, but it's nobody's rival: "the same enemy
    -- player 10 times" isn't ten players nobody could name)
    local v = victim ~= Stats.UNNAMED and rival(r, victim) or {}
    v.k = (v.k or 0) + 1; v.t = GetServerTime(); v.g = guild or v.g
    local seen = ns.Radar and ns.Radar.Seen(victim)
    local class = seen and seen.class
    if class then r.class[class] = (r.class[class] or 0) + 1; v.c = class end
    local zone = U.zone()
    if zone ~= "" then r.zone[zone] = (r.zone[zone] or 0) + 1 end
    -- what kind of kill
    if r.lastKiller and U.same(r.lastKiller, victim) then
        r.counts.revenge = c(r, "revenge") + 1
        r.lastKiller = nil
        M:Print(("Revenge on %s%s|r!"):format(C.bad, U.short(victim)))
    end
    if ns.KoS and ns.KoS.Match(victim, guild) then r.counts.kos = c(r, "kos") + 1 end
    local row = ns.Wanted and ns.Wanted.Row(victim)
    if row and row.week > 0 then r.counts.wanted = c(r, "wanted") + 1 end
    if ns.Radar and ns.Radar.IsHealer(victim) then r.counts.healer = c(r, "healer") + 1 end
    local first = session.kills == 1
    local feat = { streak = r.streak, multi = multi.n, first = first }
    if ns.Announcer then feat.multiLabel = ns.Announcer.OnKill(feat, victim) end
    checkAch(r)
    Stats.Refresh()
    return feat
end

-- You died. killer: the enemy player who did it, or nil (a creature, a fall:
-- your streak still ends, but it isn't a PvP death on your record).
local counted = -999
function Stats.OnDeath(killer, guild)
    local r = me()
    local t = GetTime()
    local same = t - lastDeath < 3
    if not same then lastDeath = t end
    if killer and t - counted >= 3 then
        counted = t
        r.deaths = r.deaths + 1
        session.deaths = session.deaths + 1
        r.lastKiller = killer
        local v = rival(r, killer)
        v.d = v.d + 1; v.t = GetServerTime(); v.g = guild or v.g
    end
    if same then return end
    local ended = r.streak
    if ended >= 5 then r.counts.spreeEnded = c(r, "spreeEnded") + 1 end
    r.streak = 0
    multi.n = 0
    if ns.Announcer then ns.Announcer.OnDeath(ended, killer) end
    checkAch(r)
    Stats.Refresh()
end

-- Something counted: "bounty", "stealth", "spot", ...
function Stats.Count(what)
    local r = me()
    r.counts[what] = c(r, what) + 1
    checkAch(r)
end

-- How you stand against one enemy player.
function Stats.Versus(name)
    local v = name and me().vs[U.key(name)]
    return { k = v and v.k or 0, d = v and v.d or 0 }
end

function Stats.Session() return session end

---------------------------------------------------------------------------
-- The Record page
---------------------------------------------------------------------------
local function ratio(k, d) return d > 0 and ("%.2f"):format(k / d) or (k > 0 and "∞" or "0") end

function Stats.Build(page)
    ui.page = page
    local card = W.Card(page)
    card:SetPoint("TOPLEFT", 0, 0)
    card:SetPoint("RIGHT", page, "RIGHT", -4, 0)
    card:SetHeight(70)
    ui.big = {}
    local labels = { "Kills", "Deaths", "K/D", "Streak", "Best streak", "Best multikill", "This session" }
    for i, l in ipairs(labels) do
        local x = 10 + (i - 1) * 104
        local v = W.Label(card, "0", "GameFontNormalLarge")
        v:SetPoint("TOPLEFT", x, -10)
        local t = W.Label(card, C.dim .. l .. "|r", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", x, -36)
        ui.big[i] = v
    end
    local h1 = W.Header(page, "Rivals")
    h1:SetPoint("TOPLEFT", 0, -80)
    ui.rivals = W.List(page, 20, function(row)
        row.a = W.Label(row, "")
        row.a:SetPoint("LEFT", 6, 0); row.a:SetWidth(200); row.a:SetWordWrap(false)
        row.b = W.Label(row, "", "GameFontHighlightSmall")
        row.b:SetPoint("LEFT", row.a, "RIGHT", 4, 0); row.b:SetPoint("RIGHT", -4, 0); row.b:SetWordWrap(false)
    end, function(row, v)
        local col = v.k > v.d and C.good or (v.k < v.d and C.bad or C.white)
        row.a:SetText((v.c and W.ClassName and W.ClassName(v.n, v.c) or v.n) .. (v.g and (C.dim .. " <" .. v.g .. ">|r") or ""))
        row.b:SetText(("%s%d - %d|r  %s%s|r"):format(col, v.k, v.d, C.dim, v.t and W.Ago(math.max(60, GetServerTime() - v.t)) or ""))
    end)
    ui.rivals:SetEmptyText("Nobody yet. Every enemy you kill, or who kills you, shows up here.")
    ui.rivals.frame:SetPoint("TOPLEFT", 0, -100)
    ui.rivals.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOM", -12, 0)

    local h2 = W.Header(page, "Achievements")
    h2:SetPoint("TOPLEFT", page, "TOP", 6, -80)
    ui.achCount = W.Label(page, "", "GameFontHighlightSmall")
    ui.achCount:SetPoint("LEFT", h2, "RIGHT", 8, 0)
    ui.ach = W.List(page, 22, function(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 4, 0)
        row.a = W.Label(row, "")
        row.a:SetPoint("LEFT", row.icon, "RIGHT", 6, 0); row.a:SetWidth(130); row.a:SetWordWrap(false)
        row.b = W.Label(row, "", "GameFontHighlightSmall")
        row.b:SetPoint("LEFT", row.a, "RIGHT", 4, 0); row.b:SetPoint("RIGHT", -4, 0); row.b:SetWordWrap(false)
    end, function(row, a)
        local got = me().ach[a.id]
        row.icon:SetTexture(iconPath(a.icon))
        if row.icon.SetDesaturated then row.icon:SetDesaturated(not got) end
        row.icon:SetAlpha(got and 1 or 0.45)
        row.a:SetText((got and C.gold or C.dim) .. a.name .. "|r")
        row.b:SetText((got and C.white or C.dim) .. a.what .. "|r")
        row.tip = function(tip)
            tip:AddLine(a.name, 1, 0.82, 0)
            tip:AddLine(a.what, 1, 1, 1, true)
            if got then tip:AddLine("Earned " .. date("%b %d, %Y", got), 0.6, 0.6, 0.6) end
        end
    end)
    ui.ach.frame:SetPoint("TOPLEFT", page, "TOP", 6, -100)
    ui.ach.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    page:SetScript("OnShow", Stats.Refresh)
end

function Stats.Refresh()
    if not (ui.page and ui.page:IsVisible()) then return end
    local r = me()
    local vals = { r.kills, r.deaths, ratio(r.kills, r.deaths), r.streak, r.best, r.bestMulti,
                   ("%d - %d"):format(session.kills, session.deaths) }
    for i, v in ipairs(vals) do ui.big[i]:SetText(tostring(v)) end
    local rivals = {}
    for _, v in pairs(r.vs) do rivals[#rivals + 1] = v end
    table.sort(rivals, function(a, b)
        local sa, sb = a.k + a.d, b.k + b.d
        if sa ~= sb then return sa > sb end
        return (a.t or 0) > (b.t or 0)
    end)
    ui.rivals:SetItems(rivals)
    local list, got = {}, 0
    for _, a in ipairs(ACH) do if r.ach[a.id] then got = got + 1; list[#list + 1] = a end end
    for _, a in ipairs(ACH) do if not r.ach[a.id] then list[#list + 1] = a end end
    ui.achCount:SetText(C.dim .. ("%d of %d"):format(got, #ACH) .. "|r")
    ui.ach:SetItems(list)
end

function Stats.Init()
    M = ns.WF
    session.start = GetServerTime()
    for _, r in pairs(ns.db.stats) do
        if type(r) == "table" and type(r.vs) == "table" then r.vs[Stats.UNNAMED] = nil end
    end
    checkAch(me(), true)
end
