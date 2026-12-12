# Changelog

All notable changes to this addon are documented here.

## 0.14.1 - 2026-12-12
- New: the experience bar's mouseover text can now also show your rested XP percentage, at its left edge. Toggle it in Options > Action Bars.
- Fixed Lua warnings and a rare crash that could occur when the objective tracker's zone-grouping option was turned on.

## 0.14.0 - 2026-12-06
- New: a crowd control indicator right of each member's raid-style party frame, so a stun, polymorph or other crowd control effect on them is never missed (shows in groups of 5 or fewer). Toggle it and tweak its size/position/max count in Options > Raid & Party Frames.
- Fixed a duplicated debuff preview showing on raid-style party frames while Edit Mode is open.
- New: the default objective tracker can now group tracked quests under a zone header row instead of one flat list. Turn it on in Options > QoL > Quests.

## 0.13.2 - 2026-12-02
- Fixed the "What's New" and Options windows' close button doing nothing while in combat.

## 0.13.1 - 2026-12-02
- The aggro tint (Experimental) now colors nameplates correctly in more cases, including threat-reducing abilities and secondary targets picking up aggro.

## 0.13.0 - 2026-11-29
- New (Experimental): an aggro tint for hostile nameplates - turn it on in Options > Nameplates > "Aggro tint (Experimental)".

## 0.12.3 - 2026-11-29
- Fixed a shared chat tab sometimes staying empty of messages until you reloaded, even though it looked correctly set up.
- RestedXP's SmuveUI theme does now change the header and footer text so that it use your chosen font too.
- RestedXP's flight-timer bar now uses your chosen font and bar texture.

## 0.12.2 - 2026-11-27
- Fixed "Name only" mode not applying to neutral units that can't be attacked (like training dummies) - they now get the same simplified nameplate as a friendly NPC instead of showing the name inside the health bar.

## 0.12.1 - 2026-11-27
- Fixed the square minimap still showing the round day/night indicator at night.

## 0.12.0 - 2026-11-26
- New: a "Square minimap" option (Map & Minimap) that squares off the map's own terrain, with a thin border and the zone name, clock, tracking and calendar buttons neatly arranged around it - each piece can be hidden individually too.
- New: a "Tooltip" section under QoL lets you hide individual pieces of a unit's tooltip - guild name, level/race, class, faction, threat percentage, "Recent Allies", and elite/rare/boss tags.
- Enemy nameplates' "remaining buffs" row (the buffs shown above your debuffs) can now be turned off on its own.
- Fixed a shared chat tab sometimes coming back completely empty (no message types checked) on a different character.

## 0.11.6 - 2026-11-23
- Shared chat tabs now work instantly - no more reload needed, and no more reload pop-up every login.
- Closing a chat tab now syncs to your other characters too, just like adding one already did.
- Tagged enemies now properly gray out on your target/focus frame, just like they already do on nameplates.

## 0.11.5 - 2026-11-20
- Fixed the Options panel not actually opening once combat ended, even though it said it would.
- Fixed the Options panel sometimes opening immediately during combat instead of waiting, if it had already been opened at least once before.
- Fixed an error that could appear when changing a setting after fighting something with debuffs visible on its nameplate.

## 0.11.4 - 2026-11-19
- Fixed the pet's scrolling combat text floating well to the right of its portrait instead of centered on it.
- Moved the player frame's PvP faction icon out from behind the level badge, where it was mostly hidden - matching the earlier fix for the target and focus frames.

## 0.11.3 - 2026-11-18
- Fixed the pet frame's mana/power percent and value text not lining up with the health bar's text.
- Fixed the dark mode tooltip border not darkening for buff/debuff tooltips on the target, party and raid frames.
- Dark mode now also darkens the pet action bar's button border art.
- Moved the target/focus frame's PvP faction icon out from behind the level badge, where it was mostly hidden.
- Fixed debuffs on the target and focus frames showing below buffs instead of above them.
- "Color debuff borders by type" is now a separate toggle for the target/focus frames, nameplates and raid frames, each under its own Options page, instead of one combined switch. Nameplates and the target/focus frames default to off.

## 0.11.2 - 2026-11-17
- Fixed buffs and debuffs sometimes showing twice on party and raid frames.

## 0.11.1 - 2026-11-17
- The white flash on your own mana or resource bar whenever you spend or gain some is now hidden, for a calmer bar. The preview of what a spell will cost stays. If you liked the flash, untick "Hide resource bar flash" under Options -> Unit Frames.

## 0.11.0 - 2026-11-16
- New: your Battle.net friends list now shows which game mode a friend is playing on - [PvP], [Normal], [RP] or [RP-PvP] - right after their zone. Shown for friends currently in WoW Forever; can be turned off under Options -> Chat & Social -> Social.
- New: four darker bar textures (SmuveUI Dark Flat, Dark Smooth, Dark Satin and Dark Ribbed) for a more muted look on health and resource bars.
- The bundled bar textures are now named "SmuveUI Flat", "SmuveUI Smooth", "SmuveUI Satin" and "SmuveUI Ribbed", so they no longer clash with other addons' textures of the same name. Your current choice is carried over automatically; if you had picked one of them inside another addon, select it again there under its new name.
- Fixed a custom bar texture covering the rounded border of nameplate health bars.

## 0.10.0 - 2026-11-16
- New: a "Dark" style for your own buffs and debuffs. It keeps the game's default buff and debuff display - position, size and Edit Mode included - and gives each icon a thin dark border with a subtle inner shadow, outlined texts and a white timer. Weapon imbues get a purple border (green for a rogue's poisons).
- The Dark style is now the default for everyone. If you prefer the previous SmuveUI aura bars, choose "Smuve" under Options -> Unit Frames -> Player -> Style; your saved bar positions and sizes are kept.
- Fixed dark mode tinting the parchment of the petition/charter window.

## 0.9.5 - 2026-11-15
- Fixed Edit Mode's "Buffs on Top" setting having no effect on the target and focus frames' buffs and debuffs.

## 0.9.4 - 2026-11-15
- Debuff icon borders colored by dispel type (Magic, Curse, Disease, Poison) are a little darker now, and can be turned off from Options -> Unit Frames if you'd rather keep a plain border.
- Reworked the enemy nameplate cast bar: fixed the spell icon staying too small when the bar was made taller, and fixed the bar overlapping the health bar above it when grown.
- Fixed a friendly NPC's name sitting off-center in "name only" mode.
- Fixed the "What's New" popup sometimes showing an outdated release's notes instead of the current one's changes.
- Fixed the minimap button list in Options stacking on one spot instead of forming two columns.
- Fixed some addons showing doubled icons in the minimap button box.
- Fixed an error that could occur while changing the custom font setting.

## 0.9.3 - 2026-11-14
- New: in "name only" mode, a friendly NPC's tooltip description (e.g. "<General Goods Vendor>") now shows below its name on its nameplate.
- Fixed the target and focus frame occasionally showing a level number and the "too high to tell" skull icon overlapping on the same spot.

## 0.9.2 - 2026-11-14
- New: party and raid frame member names can now be outlined (Options -> Raid Frames), on by default.
- Battle.net whisper conversations are no longer kept in chat history across a reload or relog - doing so could show old messages under the wrong friend's name once you logged back in.

## 0.9.1 - 2026-11-14
- Fixed the player and target frame's resource bar showing the wrong color, or an unusually dark one, for non-Mana classes when using the default bar texture.
- Fixed the enemy nameplate cast bar's spell icon sometimes rendering smaller than it should.
- Fixed the enemy nameplate cast bar occasionally losing its custom look (height, border, spell icon) entirely.
- Fixed a curated debuff icon (such as Weakened Soul) disappearing as soon as combat started, if an unrelated debuff on the same unit happened to become unreadable at the same time.
- New: arrow keys now move the text cursor and cycle through previously sent chat lines without needing to hold Alt (Options -> Chat & Social -> Chat), on by default.

## 0.9.0 - 2026-11-13
- New: a "what's new" popup shows once after SmuveUI updates, listing what changed since you last saw it. Can be turned off from its own checkbox, or from a new control at the bottom of the Options window (not tucked under any category).
- The Options window's title now shows the installed version number next to "SmuveUI".

## 0.8.0 - 2026-11-12
- New: Auto-open clams. Opens any clam sitting in your bags on its own, the moment it shows up, without touching anything else in your bags. Off by default (Options -> QoL -> Loot & Vendors).
- New: your debuffs bar can now be moved independently of your buffs bar, with its own "Reset position" button. Buffs and debuffs no longer have to stay anchored to each other.
- New: the custom player buffs/debuffs display can be turned off entirely from Options -> Appearance -> Player, reverting to the default client display (needs a reload).
- Fixed: a weapon imbue icon wasn't resizing with the "Buffs scale" slider, and could block dragging the buffs bar while repositioning it.
- Weapon imbue borders are now color-coded: green for a Rogue's poison, purple for every other imbue.

## 0.7.2 - 2026-11-12
- Fixed the player and target frame's rage/energy/other power bar sometimes rendering in Mana's blue color instead of the correct color, when using the default bar texture.
- Fixed sharing chat window layout between characters sometimes silently failing to apply on the receiving character.
- Dark Mode now also covers the escape menu's red action buttons (Continue, Options, Logout, Exit Game, ...), which previously stayed bright and undarkened.

## 0.7.1 - 2026-11-11
- Dark Mode now also covers windows that previously stayed in their default, undarkened look: the Legacy Tree, the Friends/Guild/Who window, NPC dialogue and quest windows, the combined bags window, the character sheet's equipment slots, and the party/raid control window.
- Fixed the enemy nameplate cast bar resetting to its default height every time a new cast started, and enlarged its spell icon.
- Fixed class coloring not applying to the target-of-target frame, a friendly nameplate's name, or a raid frame member in one specific situation: when the chain of targets passed through an NPC rather than another player.
- Fixed unit frame health bars (most noticeable on the target-of-target frame) briefly flashing back to their default color before the correct class/reaction color reasserted itself.

## 0.7.0 - 2026-11-10
- New: Raid/party frame buffs, debuffs, and defensive cooldowns, shown directly on each party/raid member's frame.
- New: a global Bar Texture picker (Options -> Appearance -> Bar Texture) for health and resource bars on the player, target, party, raid, and nameplate frames, plus the personal resource display. Comes with four bundled textures, shared with other addons that support LibSharedMedia.
- New: options to grow the cast bar's height and increase its spell-name/timer text size on enemy nameplates (Options -> Nameplates -> Cast Bar).
- New: the enemy nameplate cast bar's spell icon now has the same black border as every other icon, including a "can't be interrupted" shield badge.
- New: the personal resource display's health bar (the bar above your own character) is now class colored, matching the player and target frames.
- Fixed the target-of-target health bar never getting class colored.
- Fixed the target/focus frame's mana value text occasionally landing in the wrong position during combat.
- Fixed custom bar textures turning solid black on bars that use the client's own atlas art (e.g. the personal resource display), not showing the correct color on resource bars, and the target frame falling out of sync with the chosen texture after a reload.
- Consolidated the QoL options page into sub-categories to fit the settings sidebar.

## 0.6.0 - 2026-11-09
- New: Easy Fishing. With a fishing rod in your main hand, assign one key (Options -> QoL -> Fishing) to cast your line and reel in the catch once it's ready - no need to click the bobber, and the game's own bobber-ready icon shows automatically. The bite splash also plays louder while your line is out, with an adjustable boost slider (up to 5x). Off by default.

## 0.5.0 - 2026-11-06
- New: Battle.net friends in your friends list are now tinted blue for Alliance or red for Horde, based on the faction of the character they're currently playing. Toggle in Options -> QoL -> Social.
- New: SmuveUI's bundled Rajdhani font is now shared with other addons that support LibSharedMedia (WeakAuras, ForeverAuras, and similar), so it shows up as a pickable font there too.
- Fixed friendly players' names on nameplates sometimes staying plain white instead of their class color, when "Class colored" friendly nameplate names is enabled.
- Fixed the "Hide pets/totems" friendly nameplate option (added in 0.4.2) not actually hiding anything. It now also hides friendly guardians and minions (e.g. a mage's Mirror Image, a druid's treant), not just pets and totems.

## 0.4.2 - 2026-11-05
- New: an optional nameplate setting to hide friendly players' pets and totems (Options -> Nameplates -> Friendly Nameplates -> "Hide pets/totems").
- Fixed your own debuffs bar not lining up with the right edge of your buffs bar.
- Removed the custom buff display on the default party frames. Recent changes to how this client resolves party members' aura data made it unreliable (missing icon borders, duplicated icons), so it's been removed rather than left half-working - party frames now show just health and name, same as before this feature existed.

## 0.4.1 - 2026-11-05
- Fixed the default quest tracker briefly flashing back into view every time a tracked objective updated while "hide the default quest tracker" was enabled, instead of staying hidden.

## 0.4.0 - 2026-11-05
- New: a reskin for RestedXP (RXPGuides) that matches SmuveUI's own dark look and font. Enable it from inside RestedXP itself: Settings -> Appearance -> Theme -> "SmuveUI".
- New: Dark Mode can now tint the UI with your class color instead of gray/black. Options -> Appearance -> Color mode, with its own separate intensity slider.

## 0.3.2 - 2026-11-05
- "Name only mode" on nameplates now also applies to friendly NPCs (not just friendly players): their health bar, cast bar, buffs/debuffs and level badge hide correctly, and their name is colored the same way the health bar already was instead of staying plain white.
- Fixed a rare case where a nameplate's health bar could get stuck permanently invisible, most noticeably right as combat started.
- Fixed enemy nameplates occasionally showing both the custom and the game's own default buff/debuff icons at the same time.
- Fixed your own buffs staying visible on the party frame after leaving a party, or after opening and closing Edit Mode, even though the party frame itself was gone.
- Restored Dark Mode styling on the main action bar's own frame art and its gryphon end caps, and fixed it not applying to the target/focus frame's portrait ring on regular (non-elite) targets.
- Fixed a rare issue where the target and focus frame's buffs/debuffs could trigger "secret value" errors.
- Fixed the focus frame's in-combat glow rendering on the target frame instead of the focus frame when both a target and a focus were set.

## 0.3.1 - 2026-11-05
- Fixed a group of rare "secret value"/"action blocked" errors that could interrupt Edit Mode, action bar layout, or party frames, caused by several of the addon's own update hooks running too deep inside the game's own protected UI code.
- Removed the Pet Bar's custom show/hide/mouseover option, since Blizzard's own native pet-bar behavior was the direct cause of one recurring version of the error above; the game's own default behavior (hidden with no pet) now applies to it instead.

## 0.3.0 - 2026-10-25
- New: an optional QoL setting to always show the glowing loot sparkle on quest items, instead of
  only with the right graphics option or the interact key held (Options -> QoL -> Quests).

## 0.2.5 - 2026-10-23
- New: an optional sound when you receive a whisper (Options -> QoL -> Chat), off by default,
  with a choice of several built-in sounds plus a bundled custom one.
- Fixed the options dropdown control running past its column's edge on pages with two columns.

## 0.2.4 - 2026-10-23
- Fixed nameplates: the level badge's own target-selection border now darkens along with the
  health bar's, instead of staying at full brightness.

## 0.2.3 - 2026-10-23
- New: an optional QoL setting to skip typing "DELETE" when destroying a rare quality item or
  better - a plain click on Confirm is enough.
- Dark mode now also darkens the border on confirmation popups (item deletion, ready checks,
  resurrect prompts, and similar), which it was missing before.
- Fixed nameplates: the level badge next to the health bar, including the skull icon for a target
  far above your level, no longer turns gray in dark mode.
- Fixed the equipped item level note briefly showing on empty bag slots for a second or two after
  a reload or login.

## 0.2.2 - 2026-10-23
- New: an optional +COMBAT/-COMBAT flash in the center of the screen when you enter or leave
  combat (Options -> QoL -> Combat).
- Fixed the elite/boss portrait wreath on the target and focus frame turning gray in dark mode.
- The loot roll window can now be repositioned even while no roll is active.
- Need/Greed/Pass buttons now visibly gray out once you've voted on a roll.
- "Keep the roll window open until everyone's chosen" is now its own toggle, separate from the
  roll tracker.

## 0.2.1 - 2026-10-22
- Weapon imbues (shaman imbues, rogue poisons/whetstones) now show on your buffs bar, the same
  way the default UI shows them.
- Your debuffs now keep a minimum distance below your buffs, so a handful of buffs no longer
  leaves debuffs crowded right underneath them.

## 0.2.0 - 2026-10-22
- Vendors: optional auto repair and auto sell junk, each with a chat message reporting the cost
  or revenue.
- Friendly nameplates: new "Name only" (hides the health bar, cast bar and auras) and
  "Class colored" options for player names.
- Nameplates: the health bar of a target tapped by someone else, dead, or offline is correctly
  gray again, instead of being overridden by class/reaction color.
- Your own buffs/debuffs rebuilt from scratch: correctly formatted remaining time, borders
  colored by dispel type, and tooltips. Both bars can now be moved freely (their own unlock
  option) and scaled and resized (icons per row) independently; the debuff bar always stays
  anchored below the buff bar, even when it wraps to another row.
- The experience/reputation bar is resizable again and, like the action
  bars, can be shown on mouseover.
- Dark mode: spell icons on cast bars no longer show their baked-in light border, and the
  target/focus cast bar's background and non-interruptible shield are darkened too.
- Fixed a bug where a buff from the curated list of important spells (e.g. Blessing of
  Protection) could also match its own natural category and render twice on party frames and
  enemy nameplates.
- Fixed a bug where repositioning the target-of-target frame during a mid-combat target change
  could throw an error.
- Raised the default debuff icon size above the health bar on nameplates from 22 to 24.
