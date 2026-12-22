-- RUIN Warfront: bounties (from RUIN Muster 0.9.14, before that Warfront 0.3)
-- Anyone in the org names a rival guild or player, with an optional reward;
-- a bounty lasts a week. Kill one, target the body and claim it; another RUIN
-- member nearby confirms it. Anyone bountied (or in a bountied guild) gets the
-- crimson seal over their nameplate and beside their portrait.
-- Members whose Muster is older than the move send BOUNTY, BDEL, CLAIM and
-- CONFIRM under Muster's name; those count too.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS
local U = ns.U

local Bounties = {}
ns.Bounties = Bounties

local BOUNTY_DAYS = 7
local BOUNTY_MAX_EACH = 5                 -- open bounties one member may have at once
local CLAIM_SECONDS = 5 * 60              -- witnesses have this long to confirm a kill
local WITNESS_YARDS = 200
local ICON = "Interface\\AddOns\\RUIN_Warfront\\Media\\Bounty"
Bounties.ICON = ICON

local M
local ui = { bKind = "Guild" }
local function db() return ns.db end
local function refresh() if ns.RefreshPage then ns.RefreshPage() end end
local counter = 0
local function newId()
    counter = counter + 1
    local g = (R:GetPlayerGUID() or "x"):sub(-6)
    return ("%s%d%d"):format(g, GetServerTime() % 1000000, counter)
end

-- A bounty can be taken down by whoever posted it, or an officer.
local function canRemove(b)
    if not b then return false end
    return b.practice or U.practicing() or U.amModerator() or U.same(R:GetPlayer().name, b.by)
end

function Bounties.Active()
    local list, now = {}, GetServerTime()
    for id, b in pairs(db().bounties) do
        if (b.exp or 0) < now then db().bounties[id] = nil else list[#list + 1] = b end
    end
    table.sort(list, function(a, b) return (a.t or 0) > (b.t or 0) end)
    return list
end

local function bountiesBy(name)
    local n = 0
    for _, b in ipairs(Bounties.Active()) do if U.same(b.by, name) then n = n + 1 end end
    return n
end

function Bounties.Post(target, kind, reward)
    target = R.Util.Trim(target or ""):sub(1, 40)
    if target == "" then return M:Print("Name the guild or player for the bounty.") end
    if bountiesBy(R:GetPlayer().name) >= BOUNTY_MAX_EACH then
        return M:Print(("You have %d open bounties. Remove one first."):format(BOUNTY_MAX_EACH))
    end
    local now = GetServerTime()
    local b = { id = newId(), target = target, kind = kind == "Player" and "Player" or "Guild",
                reward = R.Util.Trim(reward or ""):sub(1, 40), by = R:GetPlayer().name, t = now,
                exp = now + BOUNTY_DAYS * 86400 }
    if U.practicing() then b.practice = true end
    db().bounties[b.id] = b
    if not b.practice then M:Send("BOUNTY", b, "ORG") end
    M:Toast(("Bounty posted on %s %s%s"):format(b.kind == "Guild" and "guild" or "player", b.target,
        b.reward ~= "" and (" (" .. b.reward .. ")") or ""))
    ns.Marks.RefreshAll(); refresh()
    return b
end

-- What was taken down, until it would have ended anyway. Whoever posted it may
-- have been offline when an officer removed it, and would bring it back to the
-- whole org when they log in and share their bounties.
local function gone()
    local d = db()
    d.bountiesGone = type(d.bountiesGone) == "table" and d.bountiesGone or {}
    for id, g in pairs(d.bountiesGone) do if type(g) ~= "table" or (g.u or 0) < GetServerTime() then d.bountiesGone[id] = nil end end
    return d.bountiesGone
end
-- by whoever posted it: posting under someone else's id and removing that
-- doesn't take the real one down (an officer's removal covers any poster)
local function markGone(id, b)
    gone()[id] = { u = b and b.exp or (GetServerTime() + BOUNTY_DAYS * 86400), by = b and b.by or nil }
end
local function isGone(id, by)
    local g = gone()[id]
    return g ~= nil and (g.by == nil or U.same(g.by, by))
end

function Bounties.Remove(id)
    local b = db().bounties[id]
    if not canRemove(b) then return end
    db().bounties[id] = nil
    if not b.practice then markGone(id, b); M:Send("BDEL", { id = id }, "ORG") end
    ns.Marks.RefreshAll(); refresh()
end

local telling = {}              -- bounties an officer is about to tell their poster are gone
local function onBounty(_, d, sender)
    local b = type(d) == "table" and { id = d.id, target = d.target, kind = d.kind, reward = d.reward, t = d.t, exp = d.exp } or nil
    if not b or type(b.id) ~= "string" or #b.id > 32 or type(b.target) ~= "string" or type(b.exp) ~= "number" then return end
    if b.exp > GetServerTime() + BOUNTY_DAYS * 86400 + 3600 or b.exp <= GetServerTime() then return end
    if isGone(b.id, sender) then
        -- their copy outlived its removal: one officer tells them
        if U.amModerator() and not telling[b.id] and not U.same(sender, R:GetPlayer().name) then
            telling[b.id] = true
            C_Timer.After(2 + math.random() * 8, function()
                if telling[b.id] then telling[b.id] = nil; M:Send("BDEL", { id = b.id }, "ORG") end
            end)
        end
        return
    end
    -- anyone in the org may post (the org channel only carries members), up
    -- to a few open bounties each; a bounty stays its first poster's
    local known = db().bounties[b.id]
    if known and not U.same(known.by, sender) then return end
    if not known and bountiesBy(sender) >= BOUNTY_MAX_EACH then return end
    b.t = U.sane(b.t) or GetServerTime()
    b.by = sender
    b.target = b.target:sub(1, 40)
    b.reward = type(b.reward) == "string" and b.reward:sub(1, 40) or ""
    b.kind = b.kind == "Player" and "Player" or "Guild"
    db().bounties[b.id] = b
    if not known then
        M:Toast(("Bounty on %s %s%s, posted by %s"):format(b.kind == "Player" and "player" or "guild", b.target,
            b.reward ~= "" and (" (" .. b.reward .. ")") or "", W.ClassName(sender)))
    end
    ns.Marks.RefreshAll(); refresh()
end

local function onDelete(_, d, sender)
    if type(d) ~= "table" or type(d.id) ~= "string" or #d.id > 32 then return end
    telling[d.id] = nil                      -- someone else told them
    local b = db().bounties[d.id]
    if not (U.moderator(sender) or (b and U.same(b.by, sender))) then return end
    markGone(d.id, b)
    if b then db().bounties[d.id] = nil; ns.Marks.RefreshAll(); refresh() end
end

function Bounties.Match(name, guild)
    for _, b in ipairs(Bounties.Active()) do
        if b.kind == "Player" and name and b.target:lower() == U.short(name):lower() then return b end
        if b.kind == "Guild" and guild and b.target:lower() == guild:lower() then return b end
    end
end

-- The bounty on a unit you can see, if there is one. What the game hides in
-- a fight (a secret name or guild) is skipped.
function Bounties.On(unit)
    if not U.isEnemyPlayer(unit) then
        if not (unit and UnitExists and UnitExists(unit) and UnitIsPlayer and UnitIsPlayer(unit)) then return nil end
        if UnitIsUnit and UnitIsUnit(unit, "player") then return nil end
    end
    local name, guild = U.unitInfo(unit)
    if not name then return nil end
    return Bounties.Match(name, guild)
end

---------------------------------------------------------------------------
-- Claims and witnesses
---------------------------------------------------------------------------
-- Target the body of an enemy player you killed, then claim.
function Bounties.ClaimKill()
    if not (UnitExists and UnitExists("target") and UnitIsPlayer and UnitIsPlayer("target")) then
        return M:Print("Target the enemy player you killed (their body), then claim the bounty.")
    end
    if UnitIsFriend and UnitIsFriend("player", "target") then return M:Print("That's not an enemy player.") end
    if UnitIsDeadOrGhost and not UnitIsDeadOrGhost("target") then return M:Print("They're still alive!") end
    local name = UnitName("target")
    local guild = GetGuildInfo and GetGuildInfo("target")
    if U.secret(name) or U.secret(guild) then return M:Print("The game is hiding that player's details right now; try again out of combat.") end
    local b = Bounties.Match(name, guild)
    if not b then
        return M:Print(("No bounty on %s%s."):format(tostring(name), guild and (" <" .. guild .. ">") or ""))
    end
    local map, x, y = R.Map:PlayerPos()
    local p = R:GetPlayer()
    local c = { id = newId(), b = b.id, v = U.short(name), vg = guild, by = p.name, gu = p.guild,
                t = GetServerTime(), map = map, x = x, y = y }
    if b.practice then
        c.practice, c.confirmed = true, "practice"
        db().claims[c.id] = c
        M:Toast(("Practice bounty: you killed %s. Confirmed (practice needs no witness)."):format(c.v))
        refresh()
        return c
    end
    db().claims[c.id] = c
    M:Send("CLAIM", c, "ORG", nil, R.PRIORITY.ALERT)
    M:Toast(("Bounty claim sent: %s%s. A RUIN member who saw it must confirm."):format(c.v, guild and (" <" .. guild .. ">") or ""))
    refresh()
    return c
end

local function onClaim(_, d, sender)
    local c = type(d) == "table" and { id = d.id, b = d.b, v = d.v, vg = d.vg, gu = d.gu, t = d.t, map = d.map, x = d.x, y = d.y } or nil
    if not c or type(c.id) ~= "string" or #c.id > 32 or type(c.b) ~= "string" or type(c.v) ~= "string" then return end
    if db().claims[c.id] then return end
    c.v = c.v:sub(1, 48)
    c.vg = type(c.vg) == "string" and c.vg:sub(1, 48) or nil
    if type(c.x) ~= "number" or type(c.y) ~= "number" then c.map = nil end
    c.by = sender
    c.t = U.sane(c.t) or GetServerTime()
    db().claims[c.id] = c
    local near = type(c.map) == "number" and select(3, R.Map:Offset(c.map, c.x, c.y))
    if near and near <= WITNESS_YARDS then
        M:Toast(("Did you see %s kill %s? Confirm on Warfront > Wanted > Bounties or /wf confirm."):format(
            W.ClassName(sender), c.v), { sound = true })
    end
    refresh()
end

local function onConfirm(_, d, sender)
    local c = type(d) == "table" and type(d.c) == "string" and db().claims[d.c]
    if not c or c.confirmed or U.same(sender, c.by) then return end
    c.confirmed = sender
    M:Toast(("Bounty confirmed: %s killed %s%s, witnessed by %s."):format(W.ClassName(c.by), c.v,
        c.vg and (" <" .. c.vg .. ">") or "", W.ClassName(sender)), { sound = true })
    if U.same(c.by, R:GetPlayer().name) and ns.Stats then ns.Stats.Count("bounty") end
    refresh()
end

-- Confirm the newest open claim (or a given one) as a witness.
function Bounties.Confirm(id)
    local now, best = GetServerTime(), nil
    for cid, c in pairs(db().claims) do
        local open = not c.confirmed and now - (c.t or 0) <= CLAIM_SECONDS and not U.same(c.by, R:GetPlayer().name)
        if open and (cid == id or (not id and (not best or c.t > best.t))) then best = c end
    end
    if not best then return M:Print("No bounty claim waiting for a witness.") end
    M:Send("CONFIRM", { c = best.id }, "ORG", nil, R.PRIORITY.ALERT)
    onConfirm(nil, { c = best.id }, R:GetPlayer().name)
end

function Bounties.OpenClaims()
    local list, now = {}, GetServerTime()
    for id, c in pairs(db().claims) do
        if now - (c.t or 0) > 86400 then
            db().claims[id] = nil
        elseif now - (c.t or 0) <= CLAIM_SECONDS or c.confirmed then
            list[#list + 1] = c
        end
    end
    table.sort(list, function(a, b) return (a.t or 0) > (b.t or 0) end)
    return list
end

-- Someone connected: each member shares the bounties they posted.
function Bounties.Share()
    C_Timer.After(2 + math.random() * 8, function()
        local me = R:GetPlayer().name
        for _, b in ipairs(Bounties.Active()) do
            if not b.practice and U.same(b.by, me) then M:Send("BOUNTY", b, "ORG", nil, R.PRIORITY.BULK) end
        end
    end)
end

---------------------------------------------------------------------------
-- The Bounties page (Warfront > Wanted > Bounties)
---------------------------------------------------------------------------
function Bounties.Build(page)
    ui.page = page
    local f = W.Card(page)
    f:SetPoint("TOPLEFT", 0, 0)
    f:SetPoint("RIGHT", page, "RIGHT", -4, 0)
    f:SetHeight(58)
    local h = W.Header(f, "Post a bounty")
    h:SetPoint("TOPLEFT", 8, -6)
    local kind = W.Cycle(f, 118, { "Guild", "Player" }, function() return ui.bKind end, function(v) ui.bKind = v end, "On a: ")
    kind:SetPoint("TOPLEFT", 8, -26)
    kind.tipTitle = "Put the bounty on a whole guild or one player"
    local target = W.EditBox(f, 200, nil, "Guild or player name")
    target:SetPoint("LEFT", kind, "RIGHT", 8, 0)
    local reward = W.EditBox(f, 150, nil, "Reward (optional)")
    reward:SetPoint("LEFT", target, "RIGHT", 8, 0)
    local post = W.Button(f, "Post", 64, function()
        Bounties.Post(target:GetText(), ui.bKind, reward:GetText())
        target:SetText(""); reward:SetText("")
    end)
    post:SetPoint("LEFT", reward, "RIGHT", 8, 0)

    local bh = W.Header(page, "Open bounties")
    bh:SetPoint("TOPLEFT", 0, -68)
    ui.list = W.List(page, 24, function(row)
        row.text = W.Label(row, "")
        row.text:SetPoint("LEFT", 4, 0)
        row.text:SetPoint("RIGHT", row, "RIGHT", -70, 0)
        row.text:SetWordWrap(false)
        row.del = W.Button(row, "Remove", 66)
        row.del:SetPoint("RIGHT", 0, 0)
    end, function(row, b)
        local kills = 0
        for _, c in pairs(db().claims) do if c.b == b.id and c.confirmed then kills = kills + 1 end end
        row.text:SetText(("%s%s|r %s%s|r%s  %s· by %s · %s left|r%s%s"):format(C.dim, b.kind == "Player" and "player" or "guild",
            C.gold, b.target, (b.reward or "") ~= "" and ("  " .. C.good .. b.reward .. "|r") or "", C.dim, tostring(b.by),
            W.Duration((b.exp or 0) - GetServerTime()), kills > 0 and ("  ·  " .. kills .. " confirmed kill" .. (kills == 1 and "" or "s")) or "",
            b.practice and (C.dim .. " [practice]|r") or ""))
        row.del:SetShown(canRemove(b))
        row.del:SetScript("OnClick", function() Bounties.Remove(b.id) end)
    end)
    ui.list:SetEmptyText("No bounties posted. Anyone in the org can put a price on a rival guild or player.")
    ui.list.frame:SetPoint("TOPLEFT", 0, -88)
    ui.list.frame:SetPoint("RIGHT", page, "RIGHT", -24, 0)
    ui.list.frame:SetHeight(110)

    ui.claimBtn = W.Button(page, "Claim kill on target", 170, function() Bounties.ClaimKill() end)
    ui.claimBtn:SetPoint("TOPRIGHT", ui.list.frame, "BOTTOMRIGHT", 24, -8)
    local ch = W.Header(page, "Claims")
    ch:SetPoint("TOPLEFT", ui.list.frame, "BOTTOMLEFT", 0, -12)
    ui.claims = W.List(page, 24, function(row)
        row.text = W.Label(row, "")
        row.text:SetPoint("LEFT", 4, 0)
        row.text:SetPoint("RIGHT", row, "RIGHT", -84, 0)
        row.text:SetWordWrap(false)
        row.ok = W.Button(row, "Confirm", 80)
        row.ok:SetPoint("RIGHT", 0, 0)
    end, function(row, c)
        local state = c.confirmed and (C.good .. "confirmed by " .. U.short(c.confirmed) .. "|r")
            or (C.gold .. "needs a witness · " .. W.Duration(CLAIM_SECONDS - (GetServerTime() - (c.t or 0))) .. " left|r")
        row.text:SetText(("%s killed %s%s|r%s  %s"):format(W.ClassName(c.by), C.white, c.v,
            c.vg and (C.dim .. " <" .. c.vg .. ">|r") or "", state))
        local mine = U.same(c.by, R:GetPlayer().name)
        row.ok:SetShown(not c.confirmed and not mine)
        row.ok:SetScript("OnClick", function() Bounties.Confirm(c.id) end)
    end)
    ui.claims:SetEmptyText("Kill a bountied enemy, target the body and press Claim. Another RUIN member who saw it confirms.")
    ui.claims.frame:SetPoint("TOPLEFT", ch, "BOTTOMLEFT", 0, -10)
    ui.claims.frame:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -24, 30)

    -- The faction-wide war lives in Overlord Forever.
    ui.ovLine = W.Label(page, "", "GameFontHighlightSmall")
    ui.ovLine:SetPoint("BOTTOMLEFT", 0, 4)
    ui.ovLine:SetPoint("RIGHT", page, "RIGHT", -110, 0)
    ui.ovLine:SetWordWrap(false)
    ui.ovBtn = W.Button(page, "Open Overlord", 104, function() R:OpenOverlord() end)
    ui.ovBtn:SetPoint("BOTTOMRIGHT", 0, 0)
    page:SetScript("OnShow", Bounties.Refresh)
end

function Bounties.Refresh()
    if not (ui.page and ui.page:IsVisible()) then return end
    ui.list:SetItems(Bounties.Active())
    ui.claims:SetItems(Bounties.OpenClaims())
    local hasOv = R:HasOverlord()
    ui.ovLine:SetText(C.dim .. (hasOv and "Faction-wide campaign, keeps and captures: Overlord Forever." or
        "For the faction-wide world PvP campaign, RUIN works alongside Overlord Forever (not installed).") .. "|r")
    ui.ovBtn:SetShown(hasOv)
end

function Bounties.Init()
    M = ns.WF
    for kind, fn in pairs({ BOUNTY = onBounty, BDEL = onDelete, CLAIM = onClaim, CONFIRM = onConfirm }) do
        M:Listen(kind, fn)
        M:ListenRaw("Muster:" .. kind, fn)
    end
    ns.Marks.Add("bounty", function(name, guild)
        local b = Bounties.Match(name, guild)
        if b then
            return ICON, nil, ("%sBounty|r%s%s"):format(C.bad, (b.reward or "") ~= "" and ("  " .. C.good .. b.reward .. "|r") or "",
                b.kind == "Guild" and (" " .. C.dim .. "(on <" .. b.target .. ">)|r") or "")
        end
    end)
end
