-- RUIN Warfront: Kill on Sight
-- Shared lists of enemy players and guilds. Anyone in the org adds one (your
-- target, or by name), with a reason; an entry goes to the whole org, or only
-- to your guild when you tick Guild only. Its adder or an officer can take it
-- down. Anyone on the list gets a skull over their nameplate and portrait, the
-- radar calls them out, and seeing one tells the org where (Radar.lua).
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local KoS = {}
ns.KoS = KoS

local KEEP = 60 * 86400              -- an entry lasts 60 days from its last change
local MAX_EACH = 200                 -- entries one member may have
local ICON = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
KoS.ICON = ICON

local M
local ui = { kind = "Player", guildOnly = false }
local function list() return ns.db.kos.list end
local function refresh() if ns.RefreshPage then ns.RefreshPage() end end
local counter = 0
local function newId()
    counter = counter + 1
    return ("%s%d%d"):format((R:GetPlayerGUID() or "x"):sub(-6), GetServerTime() % 1000000, counter)
end
local function norm(kind, n)
    n = R.Util.Trim(tostring(n or ""))
    if kind == "P" then return U.short(n):lower() end
    return n:lower()
end

local index, indexAt, indexOf          -- KoS.Match
function KoS.Active()
    local out, now = {}, GetServerTime()
    for id, e in pairs(list()) do
        if now - (e.t or 0) > KEEP then list()[id] = nil; index = nil
        elseif not e.del then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return (a.t or 0) > (b.t or 0) end)
    return out
end
function KoS.Count() return #KoS.Active() end

-- The entry for a player you can see (their own, or their guild's). Asked for
-- every enemy in view every few seconds, so the names are kept in an index
-- that's made again when the list changes (and every 30 seconds).
function KoS.Forget() index = nil end
function KoS.Match(name, guild)
    if not index or indexOf ~= list() or GetTime() - indexAt > 30 then
        index, indexAt, indexOf = { P = {}, G = {} }, GetTime(), list()
        for _, e in pairs(indexOf) do
            local by = index[e.kind]
            if by and not e.del then by[norm(e.kind, e.n)] = e end
        end
    end
    return (name and index.P[norm("P", name)]) or (guild and index.G[norm("G", guild)]) or nil
end

local function countBy(name)
    local n = 0
    for _, e in pairs(list()) do if not e.del and U.same(e.by, name) then n = n + 1 end end
    return n
end

local function canRemove(e)
    return e and (e.practice or U.practicing() or U.amModerator() or U.same(e.by, R:GetPlayer().name))
end

function KoS.Add(name, kind, why, guildOnly)
    kind = (kind == "G" or kind == "Guild") and "G" or "P"
    name = R.Util.Trim(tostring(name or "")):gsub("|", ""):sub(1, 48)
    if name == "" then return M:Print(kind == "G" and "Name the guild for Kill on Sight." or "Target an enemy player, or name one, for Kill on Sight.") end
    local found = KoS.Match(kind == "P" and name or nil, kind == "G" and name or nil)
    if found and found.kind == kind then return M:Print(name .. " is already on Kill on Sight.") end
    local me = R:GetPlayer()
    if countBy(me.name) >= MAX_EACH then return M:Print(("You have %d Kill on Sight entries. Remove some first."):format(MAX_EACH)) end
    local e = { id = newId(), kind = kind, n = name, why = R.Util.Trim(why or ""):gsub("|", "/"):sub(1, 80),
                by = me.name, gu = me.guild, t = GetServerTime(), g = guildOnly and 1 or nil }
    if U.practicing() then e.practice = true end
    list()[e.id] = e
    index = nil
    if not e.practice then M:Send("KOS", e, U.scope(guildOnly), nil, R.PRIORITY.NORMAL) end
    M:Toast(("Kill on Sight: %s%s|r%s%s"):format(C.bad, kind == "G" and ("<" .. name .. ">") or name,
        e.why ~= "" and (" (" .. e.why .. ")") or "", guildOnly and (C.dim .. "  · your guild only|r") or ""))
    ns.Marks.RefreshAll(); refresh()
    return e
end

-- Your target, with its guild noted.
function KoS.AddTarget(why, guildOnly)
    if not U.isEnemyPlayer("target") then return M:Print("Target an enemy player first (or /wf kos <name>).") end
    local name = U.unitInfo("target")
    if not name then return M:Print("The game is hiding that player's name right now; try again out of combat.") end
    return KoS.Add(name, "P", why, guildOnly)
end

function KoS.Remove(id)
    local e = list()[id]
    if not canRemove(e) then return M:Print("Only whoever added it, or an officer, can take it off Kill on Sight.") end
    index = nil
    if e.practice then list()[id] = nil
    else
        local gone = { id = e.id, kind = e.kind, n = e.n, by = e.by, gu = e.gu, t = GetServerTime(), del = true, g = e.g }
        list()[id] = gone
        M:Send("KOS", gone, U.scope(e.g), nil, R.PRIORITY.NORMAL)
    end
    M:Print(e.n .. " is off Kill on Sight.")
    ns.Marks.RefreshAll(); refresh()
end

function KoS.RemoveByName(name)
    name = R.Util.Trim(name or "")
    if name == "" and U.isEnemyPlayer("target") then name = U.unitInfo("target") or "" end
    for _, e in ipairs(KoS.Active()) do
        if norm(e.kind, e.n) == norm(e.kind, name) then return KoS.Remove(e.id) end
    end
    M:Print("Nobody by that name is on Kill on Sight.")
end

local sharePending, lastRelay = false, -999

-- From the network: an entry, or its removal. An entry stays its adder's; a
-- removal comes from its adder or a moderator. The newest change wins.
local function onKos(_, d, sender, scope)
    if type(d) ~= "table" or type(d.id) ~= "string" or #d.id > 32 or type(d.n) ~= "string" or (d.kind ~= "P" and d.kind ~= "G") then return end
    -- passed on (r) only counts from an officer: anyone else's is their own
    local relayed = d.r and U.moderator(sender) or false
    if relayed then lastRelay = GetTime() end
    local t = U.sane(d.t)
    if not t or GetServerTime() - t > KEEP then return end
    local cur = list()[d.id]
    local adder = cur and cur.by or (relayed and d.by) or sender
    if type(adder) ~= "string" then return end
    if d.del then
        if not (U.same(adder, sender) or U.moderator(sender) or relayed) then return end
    else
        if not U.same(adder, sender) and not relayed then return end
        if not cur and countBy(adder) >= MAX_EACH then return end
    end
    if cur and (cur.t or 0) >= t then return end
    local e = { id = d.id, kind = d.kind, n = d.n:gsub("|", ""):sub(1, 48),
                why = type(d.why) == "string" and d.why:gsub("|", "/"):sub(1, 80) or "",
                by = adder:sub(1, 48), gu = type(d.gu) == "string" and d.gu:sub(1, 48) or nil, t = t,
                g = d.g and 1 or nil, del = d.del and true or nil, seen = cur and cur.seen or nil }
    list()[e.id] = e
    index = nil
    if not cur and not e.del and not relayed and GetServerTime() - t < 600 then
        M:Toast(("Kill on Sight: %s%s|r%s, added by %s"):format(C.bad, e.kind == "G" and ("<" .. e.n .. ">") or e.n,
            e.why ~= "" and (" (" .. e.why .. ")") or "", W.ClassName(adder)))
    end
    ns.Marks.RefreshAll(); refresh()
end
KoS.OnMessage = onKos

-- When the radar sees someone on the list: remember where (for the page).
function KoS.NoteSeen(e, where)
    if e then e.seen = { t = GetServerTime(), w = where } end
end

-- Someone connected: each member shares what they added (and took down) in
-- the last 60 days, soon; then one officer (whoever's turn comes first, the
-- others hear it and stay quiet) passes on everyone else's, marked passed on (r).
local function copyOf(e, relayed)
    return { id = e.id, kind = e.kind, n = e.n, why = e.why, by = e.by, gu = e.gu, t = e.t, g = e.g, del = e.del, r = relayed and 1 or nil }
end
local function newestFirst()
    local out = {}
    for _, e in pairs(list()) do out[#out + 1] = e end
    table.sort(out, function(a, b) return (a.t or 0) > (b.t or 0) end)
    return out
end
function KoS.Share()
    if sharePending then return end
    sharePending = true
    local asked = GetTime()
    local me = R:GetPlayer()
    C_Timer.After(2 + math.random() * 4, function()
        local n = 0
        for _, e in ipairs(newestFirst()) do
            if not e.practice and n < MAX_EACH and U.same(e.by, me.name) then
                M:Send("KOS", copyOf(e), U.scope(e.g), nil, R.PRIORITY.BULK)
                n = n + 1
            end
        end
    end)
    C_Timer.After(8 + math.random() * 12, function()
        sharePending = false
        if lastRelay >= asked or not U.amModerator() then return end
        local n = 0
        for _, e in ipairs(newestFirst()) do
            if not e.practice and n < 300 and not U.same(e.by, me.name) and (not e.g or e.gu == me.guild) then
                M:Send("KOS", copyOf(e, true), U.scope(e.g), nil, R.PRIORITY.BULK)
                n = n + 1
            end
        end
    end)
end

---------------------------------------------------------------------------
-- The Kill on Sight page
---------------------------------------------------------------------------
function KoS.Build(page)
    ui.page = page
    local f = W.Card(page)
    f:SetPoint("TOPLEFT", 0, 0)
    f:SetPoint("RIGHT", page, "RIGHT", -4, 0)
    f:SetHeight(86)
    local h = W.Header(f, "Add to Kill on Sight")
    h:SetPoint("TOPLEFT", 8, -6)
    local kind = W.Cycle(f, 118, { "Player", "Guild" }, function() return ui.kind end, function(v) ui.kind = v end)
    kind:SetPoint("TOPLEFT", 8, -26)
    local name = W.EditBox(f, 190, nil, "Player or guild name")
    name:SetPoint("LEFT", kind, "RIGHT", 8, 0)
    local why = W.EditBox(f, 210, nil, "Why (optional)")
    why:SetPoint("LEFT", name, "RIGHT", 8, 0)
    local add = W.Button(f, "Add", 60, function()
        KoS.Add(name:GetText(), ui.kind == "Guild" and "G" or "P", why:GetText(), ui.guildOnly)
        name:SetText(""); why:SetText("")
    end)
    add:SetPoint("LEFT", why, "RIGHT", 8, 0)
    local target = W.Button(f, "Add my target", 120, function()
        KoS.AddTarget(why:GetText(), ui.guildOnly); why:SetText("")
    end)
    target:SetPoint("TOPLEFT", 8, -54)
    local only = W.Check(f, "Guild only", function() return ui.guildOnly end, function(v) ui.guildOnly = v end)
    only:SetPoint("LEFT", target, "RIGHT", 12, 0)
    only.tip = "Share this entry with your guild only, not the whole org."
    local note = W.Label(f, C.dim .. "Seeing someone on the list tells the org where (Settings).|r", "GameFontHighlightSmall")
    note:SetPoint("LEFT", only, "RIGHT", 100, 0)

    local hl = W.Header(page, "On the list")
    hl:SetPoint("TOPLEFT", 0, -98)
    ui.list = W.List(page, 22, function(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", 4, 0)
        row.icon:SetTexture(ICON)
        row.del = W.Button(row, "Remove", 66)
        row.del:SetPoint("RIGHT", -2, 0)
        row.a = W.Label(row, "")
        row.a:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.a:SetWidth(230); row.a:SetWordWrap(false)
        row.b = W.Label(row, "", "GameFontHighlightSmall")
        row.b:SetPoint("LEFT", row.a, "RIGHT", 8, 0)
        row.b:SetPoint("RIGHT", row.del, "LEFT", -6, 0)
        row.b:SetWordWrap(false)
    end, function(row, e)
        row.a:SetText(("%s%s|r%s"):format(C.bad, e.kind == "G" and ("<" .. e.n .. ">") or e.n, e.g and (C.dim .. "  guild only|r") or ""))
        row.b:SetText(("%s%s|r%s by %s · %s%s"):format(C.white, e.why ~= "" and e.why or "", e.why ~= "" and "  " .. C.dim or C.dim,
            U.short(e.by), W.Ago(math.max(60, GetServerTime() - (e.t or 0))),
            e.seen and ("  ·  seen " .. W.Ago(math.max(60, GetServerTime() - e.seen.t)) .. (e.seen.w and (" at " .. e.seen.w) or "")) or "") .. "|r")
        row.tip = function(tip)
            tip:AddLine(e.kind == "G" and ("<" .. e.n .. ">") or e.n, 1, 0.3, 0.3)
            if e.why ~= "" then tip:AddLine(e.why, 1, 1, 1, true) end
            tip:AddLine("Added by " .. U.short(e.by) .. (e.g and ", for their guild only" or ""), 0.7, 0.7, 0.7)
            if e.seen then tip:AddLine("Seen " .. W.Ago(math.max(60, GetServerTime() - e.seen.t)) .. (e.seen.w and (" at " .. e.seen.w) or ""), 0.7, 0.7, 0.7, true) end
        end
        row.del:SetShown(canRemove(e) and true or false)
        row.del:SetScript("OnClick", function() KoS.Remove(e.id) end)
    end)
    ui.list:SetEmptyText("Nobody on Kill on Sight yet. Add an enemy who keeps camping your guild.")
    ui.list.frame:SetPoint("TOPLEFT", 0, -118)
    ui.list.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    page:SetScript("OnShow", KoS.Refresh)
end

function KoS.Refresh()
    if ui.list and ui.page and ui.page:IsVisible() then ui.list:SetItems(KoS.Active()) end
end

function KoS.Init()
    M = ns.WF
    M:Listen("KOS", onKos)
    ns.Marks.Add("kos", function(name, guild)
        local e = KoS.Match(name, guild)
        if e then
            return ICON, nil, ("%sKill on Sight|r%s%s"):format(C.bad, e.kind == "G" and (" (guild <" .. e.n .. ">)") or "",
                e.why ~= "" and (": " .. e.why) or "")
        end
    end)
end
