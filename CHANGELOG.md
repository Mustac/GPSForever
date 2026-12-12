# Changelog

## Unreleased

- When a flight or boat is the next step but you go off another way (or land somewhere else), it now works out a new route from where you are. Before, it kept drawing a line back to that flight master or dock, plus the whole flight.
- Map key: choose a key in Settings → Your pin → Map key (or `/gps mapkey F`, `/gps mapkey off`). With the mouse over the world map, that key puts your pin where the mouse is, or removes it when the mouse is on your pin. The key is only taken while the mouse is over the map and never in combat, so with the mouse anywhere else (or the map closed) it does its normal job.
- Straight mode: the line runs from you straight to where the walk ends, drawn fresh as you move, so it has no corner and doesn't twitch. On the minimap it is one line from you to the goal, which sits on the minimap edge while it's further away.

## 1.4.2

- Fixed: with the world map open, keys did nothing — Esc and M didn't close the map and W/A/S/D didn't move you. The "Pin key" button on the map took the keyboard, and the chosen pin key (for example W) placed a pin instead of doing its normal job. The pin key and its button are gone; GPS Forever no longer takes any key or adds anything to the map's own clicks. Pins: middle-click (or the game's Ctrl-click).
- Following a friend whose GPS Forever runs: you are led to the exact spot their arrow points at (not your own pick of that goal's spots), and you follow along when they move on to the next spot.
- Straight mode (the default) now draws the line straight too: on the world map and the minimap each walk is one straight line to where it ends (your goal, or the dock / flight master on the way), matching the arrow. `/gps arrow road` or Settings → "Line and arrow" brings back the road route.

## 1.4.1

- Quests (Closest and Tracked): no goal is held until it is done any more. Each time GPS Forever looks again (every 2 seconds once you have moved), a goal of any quest that is 30 yd nearer takes over. It still stays while you are at a goal or in its hunting area; in Tracked a goal you clicked stays.
- Closest picks by itself: clicking a goal in the goals window does nothing in Closest (use Tracked or This quest to choose).
- You are never in the list of people to follow.
- Every 30 seconds the closest goal of all wins (if it is at least 5 yd nearer), also while you are at a goal or in a hunting area.

## 1.4.0

- The arrow points straight at your goal (or at the dock / flight master on the way); the yards shown are the straight distance. `/gps arrow road` or Settings → The arrow brings back the arrow that follows the road.
- Quests: every 30 seconds, if another goal is now 30 yd nearer than the one you are on, GPS Forever switches to it (not a goal you clicked yourself, and not while you are at a goal or in its hunting area).
- Following a friend: their quest progress (shared by their Questie) leads you on at once, without you having to move; the 30-second check works there too when their GPS doesn't say which goal they are on.
- Terrain (try it with `/gps terrain on`, off by default): cliffs, mountains and deep water read from the game's own map (both continents). A walk with a cliff in the way goes round it, the blue line bends round it, and a road round a mountain beats climbing over it.
- Route searches are faster.
- The goals window moves by dragging its header or any line (not only its border).
- Quests: taking a new quest, finishing one or handing one in picks the closest goal again (it no longer stays locked on the old goal).
- GPS Forever's own windows close on Esc without getting in the way of the world map closing (Esc / M).
- The "Pin key" button on the map sits clear of the map's own round buttons, and you can drag it anywhere (it remembers the spot).
- GPS Forever has its own pin now: middle-click, the pin key and `/gps x y` put a GPS Forever pin (its own picture) on the world map and the minimap, kept over a reload. The game's Ctrl-click pin still works; setting one replaces the other.

## 1.3.0

- Dead: once you release, GPS Forever leads your ghost to your corpse (no flights, hearthstone or teleports). Alive again, it goes back to your pin or your quests.

## 1.2.0

- Routes no longer make long detours just to use a road: a road is taken only when it is at most about 40% longer than walking straight across.
- Setting a pin while flying plans from where you land (the flight is the first step), instead of sending you back to the flight master.
- Pin key: click the small "Pin key" button on the world map and press a key. While the map is open that key puts your pin at the mouse, or removes it when the mouse is on your pin; with the map closed the key does its normal job.

## 1.1.0

- Tracked mode: the goals window lists every quest under its zone with a tick to track or untrack it; a tick on the zone tracks or untracks all its quests. Pick mode is gone (it is now part of Tracked).
- A pin near a zone border no longer sends the route into the next zone and back (the pin now also counts for the zone it stands in).

## 1.0.0

First release.

- Middle-click (or Ctrl-click) the world map to set a pin; middle-click your pin to remove it.
- Routes along roads and zone passes with your flight paths, boats, zeppelins, the tram, lifts, portals, hearthstone and mage teleports; switch any of them off.
- Blue line on the world map and minimap, 3D arrow, step list, distance and arrival time.
- Quest navigation with Questie: closest, tracked, picked quests; stays on a goal until it is done; hunting areas with spawns and patrol paths; bouncing arrows over quest mobs and objects; goals window with clickable quest item buttons.
- Follow a party member's quests, and the goal their GPS Forever is on.
- Your pin goes away by itself on arrival, after being logged off, or after an hour without moving (all adjustable).
