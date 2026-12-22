# RUIN Warfront changelog

Versioning: the third number counts the meaningful changes made since the second number last went up.

## 0.3.4

- **Removed bounties stay removed.** A bounty an officer took down came back when whoever posted it logged in.
- **One alert for one enemy.** When several members see the same Kill on Sight player, it's one entry, one pin and one alert, moved to where they were seen last.
- **Marks no longer cover your windows.** The icons over nameplates were drawn on top of open bags and windows.
- You can't witness your own bounty claim (on WoW Forever, you could).
- A loading screen no longer sets off "vanished near you" alerts.
- Kills the game counts without naming anyone still count, two in a row included, but aren't one rival, and don't earn Nemesis.
- Lighter: the radar ignores creatures' nameplates and rests when nobody is around, and Kill on Sight looks names up in an index.
- Shorter achievement texts, so they fit their column.

## 0.3.3

**RUIN Warfront is back**, as RUIN's home for world PvP.

1. **Moved from RUIN Muster:** Most Wanted, bounties with claims and witnesses, and enemy-group and under-attack sightings. Wanted has four tabs: Most Wanted, Slayers, Recent and Bounties. Your Most Wanted history, bounties, claims and sighting settings come over from Muster the first time Warfront loads. Members still on an older Muster are heard as before.
2. **Radar:** enemy players you can see, as far as the game shows nameplates, up to 60 yards, in a movable window, closest first. Alerts for every enemy, or only Kill on Sight, Most Wanted and bountied ones.
3. **Stealth alerts** when an enemy near you goes into stealth.
4. **Enemy healers** seen healing are marked on their nameplate and shared with the org; `/wf healer` marks one by hand.
5. **Kill on Sight:** shared lists of enemy players and guilds, org-wide or guild-only, with a skull over their nameplate; seeing one tells the org where.
6. **Record:** kills, deaths, streaks, best multikill, each rival's score against you, and over 45 achievements.
7. **Kill announcer:** sprees and multikills big on your screen with the game's own sounds, and the org's sprees in your chat.
8. Marks over enemy nameplates and beside their portrait (Kill on Sight, Most Wanted, bounty, healer), with your record against them in their tooltip.
9. Retired features (objectives, captures, Call to Arms, the war record) are gone; their saved data is set aside.

## 0.3.2 — 2026-10-18

2 changes since 0.3.0. **RUIN Warfront is retired.** RUIN's world PvP runs on Overlord Forever; the features Overlord has no match for (bounties confirmed by a witness, and officer-set meeting points, now called rally points) moved to RUIN Muster 0.3.3.

1. Picks up the new RUIN look from RUIN Core 0.3.7, and the TOC lists Retail's interface number next to WoW Forever's. The radar under the war HUD uses the new navy frame.
2. A one-line notice after login says Warfront is retired and where its features went.

## 0.3.0 — 2026-10-18

- Suite release: every RUIN addon moves to 0.3.0 together, bringing everything from the 0.2.x entries below. No further code changes.
- Needs RUIN Core 0.3.0.
- From now on a RUIN addon's 0.3.x number counts its own changes since this release.

## 0.2.5 — 2026-10-18

5 changes since 0.2.0:

Needs RUIN Core 0.2.6 or later.

1. Objectives and calls for help are pinned on the world map and minimap (`/wf pins`).
2. Contested objectives: a RUIN Intel enemy sighting within about 300 yards marks an objective CONTESTED for ten minutes on the HUD, list and map. Intel "under attack" calls point your HUD at that member.
3. Bounties: officers post a bounty on a rival guild or player. A kill is claimed by targeting the body (`/wf claim`) and counts once another RUIN member confirms it (`/wf confirm`).
4. Weekly war record: captures and confirmed bounties score points per guild and per player, with a leaderboard for this week and last week. Captures now credit the players who were in the circle.
5. The page is split into Objectives, Bounties and War record, and the HUD uses the Warfront colours and follows couch mode.

## 0.2.0 — 2026-10-18

- Suite milestone: every RUIN addon moves to 0.2.0 together. No code changes since the last 0.1 release.
- With RUIN Core 0.2.0, this module's page opens in the new RUIN window with its own themed header: crossed swords over drifting embers.

## 0.1.3 — 2026-10-18

- The HUD has an arrow that points to the objective (or to whoever called for help) and turns as you turn. It is green when you're inside the circle.
- New radar under the HUD as you get close: a top-down view of the objective's circle around you, forward at the top, drawn as a slowly spinning ring that turns green when you're inside, with the distance to the edge.

## 0.1.2 — 2026-10-18

- Fixed: "Binding header RUIN was attempted to be loaded more than once". Each module now has its own section under Key Bindings, and all of its bindings load.
- Practice mode: while not connected to RUIN, anyone can mark objectives and capture them alone. Practice objectives stay on your own screen.
- Practice mode switch: a "Practice mode" checkbox on the Warfront page and /wf practice. Practice objectives are never sent to anyone, a capture needs only you, and switching practice off clears them.

## 0.1.0 — 2026-10-18

First proof of concept.
