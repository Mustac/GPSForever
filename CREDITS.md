# Credits

GPS Forever is free software under the GNU General Public License v3.0 or later (see LICENSE).

- **Shortest Path Forever** by Cillian Berragan (github.com/cjber/shortest-path-forever, GPL-3.0-or-later):
  the walking map, painted roads, zone map, transports, lifts, tram, portals, flight paths and teleports that
  `tools/gen_data.py` turns into `Data/*.lua`. Its own inputs are credited in its THIRD_PARTY.md (WoW: Forever
  client tables via wago.tools, CMaNGOS classic-db, InFlight flight times, Polestar road textures and trails).
- **HereBeDragons** by Hendrik "nevcairiel" Leppkes (BSD), **LibStub** (public domain), **CallbackHandler-1.0**
  (BSD): bundled in `Libs/`.

## Sparkles [Forever] (Crogin / CGN, GPL-3.0-or-later)
How quest objects get a nameplate on this client (the `softinteract` unit, `SoftTargetNameplateInteract` switched on only
while a quest object is targeted and never in combat, the game's `UnitFrame.SoftTargetFrame` icon, secret values, and
`C_QuestLog.UnitIsRelatedToActiveQuest`) was learned from reading Sparkles' `Core/SoftTarget.lua`. No code was copied.
GPS Forever leaves that setting to Sparkles when Sparkles is running.
