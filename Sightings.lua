-- RUIN Warfront: enemy sightings (from RUIN Muster 0.9.14, before that RUIN Intel)
-- See something, say something: one button reports an enemy group, or calls
-- for help where you stand ("Under attack"), and every RUIN member gets an
-- alert, an entry here and a pin on the world map and minimap that fades as
-- the report ages. The radar adds its own: a Kill on Sight player seen, with
-- where (Radar.lua). Enemy sightings near one of RUIN Muster's rally points
-- mark it contested. World boss, rare and buff sightings stay in Muster.
-- Older Musters (and Intel) send SPOT under their name; enemy and attack ones count.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local Sightings = {}
ns.Sightings = Sightings

local KINDS = {
    { key = "enemy",  label = "Enemy group",   color = "|cffff4040", rgb = { 1, 0.25, 0.25 }, sound = true,
      icon = "Interface\\Icons\\Ability_DualWield",                find = { "PvP", "Enemy group", 1, 1, 3 } },
    { key = "attack", label = "Under attack!", color = "|cffff2020", rgb = { 1, 0.1, 0.1 }, sound = true,
      icon = "Interface\\Icons\\Ability_Warrior_BattleShout",      find = { "PvP", "Under attack", 0, 1, 4 } },
    { key = "kos",    label = "Kill on Sight seen", color = "|cffff6020", rgb = { 1, 0.38, 0.12 }, sound = true, auto = true,
      icon = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull" },
}
local KIND = {}
for _, k in ipairs(KINDS) do KIND[k.key] = k end
Sightings.KIND = KIND

local EXPIRE = 30 * 60
local REPORT_COOLDOWN = 10
local ATTACK_COOLDOWN = 60
local PIN_OWNER = "Warfront"
local KOS_SAME = 180             -- the same Kill on Sight player seen again within this long is the same sighting

local M
local feed = {}         -- newest first
local lastReport, lastAttack = -999, -999
local ui = {}
local function db() return ns.db.sightings end
local function refresh() if ns.RefreshPage then ns.RefreshPage() end end

local function spotId(e) return tostring(e.by) .. ":" .. tostring(e.t) .. ":" .. tostring(e.kind) end

local function pinFor(e)
    if not db().pins or not e.map then return end
    local k = KIND[e.kind]
    local age = GetServerTime() - e.t
    if age > EXPIRE then
        R.Map:RemovePin(PIN_OWNER, spotId(e))
        return
    end
    R.Map:SetPin(PIN_OWNER, spotId(e), {
        map = e.map, x = e.x, y = e.y, icon = k.icon, color = k.rgb,
        title = k.label .. (e.text ~= "" and (": " .. e.text) or ""),
        text = ("%s  ·  %s  ·  %s"):format(e.where, U.short(e.by), W.Ago(age)),
        alpha = math.max(0.3, 1 - age / EXPIRE),
    })
end

function Sightings.RefreshPins()
    -- what has expired leaves the list, and the map
    for i = #feed, 1, -1 do
        if GetServerTime() - feed[i].t > EXPIRE then
            R.Map:RemovePin(PIN_OWNER, spotId(feed[i]))
            table.remove(feed, i)
        end
    end
    if not db().pins then R.Map:ClearPins(PIN_OWNER); return end
    for _, e in ipairs(feed) do pinFor(e) end
end

-- Report a sighting where you are. kos sightings come from the radar, with
-- guildOnly when the Kill on Sight entry is your guild's.
function Sightings.Report(kind, text, opts)
    opts = opts or {}
    if not KIND[kind] then kind = "enemy" end
    if not opts.auto then
        if kind == "attack" and GetTime() - lastAttack < ATTACK_COOLDOWN then
            return M:Print("You already called for help in the last minute.")
        end
        if GetTime() - lastReport < REPORT_COOLDOWN then return M:Print("Wait a few seconds between reports.") end
        lastReport = GetTime()
        if kind == "attack" then lastAttack = GetTime() end
    end
    local w, map, x, y = U.where()
    local d = { k = kind, x = (text or ""):sub(1, 80), w = w, t = GetServerTime(), n = opts.name, g = opts.guildOnly and 1 or nil }
    if map then d.m, d.px, d.py = map, math.floor(x * 10000 + 0.5), math.floor(y * 10000 + 0.5) end
    if not U.practicing() then M:Send("SPOT", d, U.scope(opts.guildOnly), nil, R.PRIORITY.ALERT) end
    Sightings.Add(d, R:GetPlayer().name, true)
    if ns.Stats and not opts.auto then ns.Stats.Count("spot") end
end

function Sightings.Add(d, sender, mine)
    if type(d) ~= "table" then return end
    local k = KIND[d.k]
    if not k or type(d.w) ~= "string" then return end
    local e = { kind = d.k, text = type(d.x) == "string" and d.x:sub(1, 80) or "", where = d.w:sub(1, 80), by = sender,
                t = U.sane(d.t) or GetServerTime(), name = type(d.n) == "string" and d.n:sub(1, 48) or nil }
    if type(d.m) == "number" and tonumber(d.px) and tonumber(d.py) then
        e.map, e.x, e.y = d.m, tonumber(d.px) / 10000, tonumber(d.py) / 10000
    end
    -- a Kill on Sight player in a busy zone is seen by several members at
    -- once: one alert and one entry, which moves to where they were seen last
    local again = false
    if e.kind == "kos" and e.name then
        for i = #feed, 1, -1 do
            local o = feed[i]
            if o.kind == "kos" and o.name and U.key(o.name) == U.key(e.name) and math.abs(e.t - o.t) < KOS_SAME then
                again = true
                R.Map:RemovePin(PIN_OWNER, spotId(o))
                table.remove(feed, i)
            end
        end
    end
    table.insert(feed, 1, e)
    while #feed > 100 do R.Map:RemovePin(PIN_OWNER, spotId(table.remove(feed))) end
    pinFor(e)
    if not mine and not again and db().alerts[d.k] ~= false then
        local extra = (e.text ~= "") and (": " .. e.text) or ""
        if d.k == "attack" then
            M:Toast(("%sUNDER ATTACK:|r %s at %s%s"):format(k.color, W.ClassName(sender), d.w, extra), { sound = true })
        elseif d.k == "kos" then
            M:Toast(("%sKill on Sight|r %s seen at %s (%s)"):format(k.color, e.text ~= "" and e.text or U.short(e.name), d.w, W.ClassName(sender)), { sound = k.sound })
        else
            M:Toast(("%s%s|r%s at %s (%s)"):format(k.color, k.label, extra, d.w, W.ClassName(sender)), { sound = k.sound })
        end
    elseif mine and not (d.k == "kos") then
        M:Print("Reported " .. k.label .. " at " .. d.w .. ".")
    end
    local sp = { kind = e.kind == "kos" and "enemy" or e.kind, text = e.text, where = e.where, by = sender, t = e.t,
                 map = e.map, x = e.x, y = e.y, mine = mine }
    -- RUIN Muster's rally points react to enemy sightings
    local Muster = R:GetModule("Muster")
    if Muster and Muster.ContestRallies then pcall(Muster.ContestRallies, Muster, sp) end
    M:Publish("SPOT", sp)
    refresh()
end

function Sightings.Active()
    local now, items = GetServerTime(), {}
    for _, e in ipairs(feed) do if now - e.t <= EXPIRE then items[#items + 1] = e end end
    return items
end

---------------------------------------------------------------------------
-- Find group (RUIN Finder)
---------------------------------------------------------------------------
function Sightings.FindGroup(kindKey, text)
    local k = KIND[kindKey]
    local Finder = R:GetModule("Finder")
    if not (k and k.find) then return end
    if not (Finder and Finder.QuickList) then
        return M:Print("Install RUIN Finder (0.3.2 or later) to start a group from a sighting.")
    end
    local activity, label, t, h, d = unpack(k.find)
    local detail = (text and text ~= "") and text or label
    Finder:QuickList(activity, detail, t, h, d)
    M:Print(("Listed in Finder: %s, %s."):format(activity, detail))
end

---------------------------------------------------------------------------
-- The Sightings page
---------------------------------------------------------------------------
function Sightings.Build(page)
    ui.page = page
    local card = W.Card(page)
    card:SetPoint("TOPLEFT", 0, 0)
    card:SetPoint("RIGHT", page, "RIGHT", -4, 0)
    card:SetHeight(86)
    local h = W.Header(card, "Report what you see")
    h:SetPoint("TOPLEFT", 8, -6)
    local where = W.Label(card, C.dim .. "Your location is added. Every RUIN member gets an alert and a map pin.|r", "GameFontHighlightSmall")
    where:SetPoint("LEFT", h, "RIGHT", 12, 0)
    local note = W.EditBox(card, 360, nil, "Optional detail, e.g. 8 Horde heading north")
    note:SetPoint("TOPLEFT", 10, -26)
    local prev
    for _, k in ipairs(KINDS) do
        if not k.auto then
            local b = W.Button(card, "|T" .. k.icon .. ":16:16|t " .. k.label, 130, function()
                Sightings.Report(k.key, note:GetText())
                note:SetText("")
            end)
            if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 8, -54) end
            prev = b
        end
    end
    local muster = W.Label(card, "", "GameFontHighlightSmall")
    muster:SetPoint("LEFT", prev, "RIGHT", 12, 0)
    muster:SetText(C.dim .. "World bosses, rares and buffs: Muster > Sightings.|r")

    local h3 = W.Header(page, "Sightings in the last 30 minutes")
    h3:SetPoint("TOPLEFT", 0, -98)
    local alertsBtn = W.Button(page, "Alerts", 80)
    alertsBtn:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -94)
    local pop = W.Popover(alertsBtn, 230, 34 + 22 * #KINDS, "Alert me for")
    for i, k in ipairs(KINDS) do
        local key = k.key
        local c = W.Check(pop, k.label, function() return db().alerts[key] ~= false end, function(v) db().alerts[key] = v end)
        c:SetPoint("TOPLEFT", 6, -24 - (i - 1) * 22)
    end
    local pins = W.Check(page, "Map pins", function() return db().pins end, function(v) db().pins = v; Sightings.RefreshPins() end)
    pins:SetPoint("RIGHT", alertsBtn, "LEFT", -80, 0)
    ui.list = W.List(page, 22, function(row)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", 4, 0)
        row.find = W.Button(row, "Find group", 80)
        row.find:SetPoint("RIGHT", -2, 0)
        if W.LinkTo then W.LinkTo(row.find, "Finder") end
        row.text = W.Label(row, "")
        row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.text:SetPoint("RIGHT", row.find, "LEFT", -4, 0)
        row.text:SetWordWrap(false)
    end, function(row, e)
        local k = KIND[e.kind]
        row.icon:SetTexture(k.icon)
        row.text:SetText(("%s%s|r  %s%s|r  %s%s  %s%s · %s|r"):format(C.dim, W.Ago(GetServerTime() - e.t),
            k.color, k.label, C.white, e.where, e.text ~= "" and (C.gold .. e.text .. "|r  ") or "", C.dim,
            W.ClassName(e.by)))
        row.find:SetShown(k.find ~= nil)
        row.find:SetScript("OnClick", function() Sightings.FindGroup(e.kind, e.text) end)
        row.tip = function(tip)
            tip:AddLine(k.label, k.rgb[1], k.rgb[2], k.rgb[3])
            if e.text ~= "" then tip:AddLine(e.text, 1, 1, 1, true) end
            tip:AddLine(e.where, 0.9, 0.9, 0.9)
            local dist, yd = nil, nil
            if e.map then dist, yd = R.Map:DistanceText(e.map, e.x, e.y) end
            if dist and yd and yd < 5 then tip:AddLine("You are here", 0.7, 0.7, 0.7)
            elseif dist then tip:AddLine(dist .. " from you", 0.7, 0.7, 0.7) end
            tip:AddLine("Reported by " .. U.short(e.by) .. ", " .. W.Ago(GetServerTime() - e.t), 0.6, 0.6, 0.6)
        end
    end)
    ui.list:SetEmptyText("All quiet. Reports from any RUIN member show up here, on your map and minimap.")
    ui.list.frame:SetPoint("TOPLEFT", 0, -122)
    ui.list.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 0)
    page:SetScript("OnShow", Sightings.Refresh)
end

function Sightings.Refresh()
    if ui.list and ui.page and ui.page:IsVisible() then ui.list:SetItems(Sightings.Active()) end
end

-- /wf spot enemy|attack [detail]
function Sightings.Slash(msg)
    local cmd, rest = (msg or ""):match("^(%S*)%s*(.*)$")
    cmd = (cmd or ""):lower()
    if cmd == "enemy" or cmd == "attack" then Sightings.Report(cmd, rest)
    elseif cmd ~= "" then Sightings.Report("enemy", msg)
    else M:Open("Sightings") end
end

local function onSpot(_, d, sender)
    if type(d) == "table" and KIND[d.k] then Sightings.Add(d, sender, false) end
end

function Sightings.Init()
    M = ns.WF
    M:Listen("SPOT", onSpot)
    -- older Musters, and the old RUIN Intel addon: their enemy and attack sightings
    M:ListenRaw("Muster:SPOT", function(_, d, sender)
        if type(d) == "table" and (d.k == "enemy" or d.k == "attack") then Sightings.Add(d, sender, false) end
    end)
    M:ListenRaw("Intel:SPOT", function(_, d, sender)
        if type(d) == "table" and (d.k == "enemy" or d.k == "attack") then Sightings.Add(d, sender, false) end
    end)
    C_Timer.NewTicker(30, function() Sightings.RefreshPins() end)
end
