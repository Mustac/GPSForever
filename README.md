# GPS Forever

**A GPS for Azeroth, made for WoW Forever.** Set a pin and it leads you there the way a real GPS would: along the roads, with the flight paths you have, boats, zeppelins and the tram. A blue line on the world map and minimap, a 3D arrow in front of you, and every step in a list.

## Set a pin, get a route

- **Middle-click the world map** to put **GPS Forever's own pin** there (on the world map and the minimap). **Middle-click your pin** to take it away. (Ctrl-click, the game's own pin, works too; setting one replaces the other.) Or type `/gps 45 60` for a spot in the zone you're in.
- **A map key, if you want one:** Settings → Your pin → Map key, click and press a key (or `/gps mapkey F`). With the mouse over the world map, that key puts your pin there. Anywhere else it does its normal job.
- The route walks you along the **roads** and through the real passes between zones. It never sends you over a mountain.
- It only uses **flight paths you have**, plus boats, zeppelins, the Deeprun Tram, lifts, portals, your **hearthstone** when it's ready, and **mage teleports** if you know them.
- Don't like boats or flying? Switch any of them off under **Travel by** and the route goes another way.
- Walk off the route and it plans again from where you are. After a flight, boat or hearthstone it picks up from where you land.
- It learns the roads you ride, so routes in your usual places get better over time.
- **Dead?** Once you release, it leads your ghost back to your corpse, then picks up your pin or quests again.

## What you see

- A **blue line** on the world map and the minimap that starts at your character and moves with you, smoothly. Flights are drawn dashed, boats dotted.
- A **3D arrow** with the next step: "Take the boat to Auberdine", "Fly to Ironforge", "Go to your pin".
- The **GPS Forever window**: where you're going, distance, arrival time, progress, every step of the route with its time, and the travel switches.
- Pick the line's colour, width and style (solid, dashed, dotted) for the map and minimap separately.

## Quests (with Questie)

With **Questie** installed, GPS Forever can lead you through your quests. Pick in the **Lead me to** list:

- **Closest**: the nearest unfinished quest goal. **Tracked**: only quests you track. The goals window lists all your quests by zone, with a tick on each quest and on each zone to track or untrack them in one click. Or right-click a quest in Questie's tracker → "GPS Forever: lead me there".
- It **stays on one goal until it's done**. No jumping to another quest because you walked past it.
- At the mobs you need, you're **in the hunting area**: the map shows where they spawn and their patrol paths, instead of an arrow spinning from one spawn to the next.
- A **bouncing arrow** sits over the mobs, quest objects and vendors you still need, and over the quest giver when you're done.
- A **goals window** lists what to kill, loot, click, buy or hand in. Click a line to go there. Quest items you have to use get a **button** you can click, in the list and next to the arrow.

## Play together

- **Follow a friend**: pick a party member in the Lead me to list and GPS Forever leads you to *their* quests (from Questie's party sharing).
- If your friend runs GPS Forever too, you go **to the goal their GPS is on right now**, and switch when they do.

## Your pin cleans up after itself

Your pin goes away by itself when you **arrive**, when you were **logged off** longer than 30 minutes, or after **1 hour** without moving. Change or switch off each one in the settings.

## Commands

- `/gps`: open the window
- `/gps 45 60`: pin in the zone you're in
- `/gps clear`: stop navigation
- `/gps avoid flight|boat|tram|hearth|teleport`
- `/gps quest closest|tracked|friend|off`
- `/gps pin arrive on|off`, `/gps pin offline <minutes>`, `/gps pin idle <minutes>` (0 = never)
- `/gps options`, `/gps flights`, `/gps road on|off`, `/gps forget`, `/gps debug`

## Notes

- For the **WoW Forever** client only (interface 16001).
- Questie is optional. Without it, everything except quest navigation works.
- Open a flight master's map once on each continent so GPS Forever knows exactly which flight paths you have.

## Credits

GPS Forever is free software under the **GNU General Public License v3.0 or later** (see LICENSE).

- The travel data (walking map, roads, zone crossings, transports, flight paths and teleports) comes from **Shortest Path Forever** by Cillian Berragan (GPL-3.0-or-later).
- **HereBeDragons**, **LibStub** and **CallbackHandler-1.0** are bundled.
- How quest objects get a nameplate on this client was learned from **Sparkles [Forever]** by Crogin (no code copied).

See CREDITS.md for the details.
