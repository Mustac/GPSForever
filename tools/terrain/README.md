# Terrain: where you can walk

`Data/Terrain.lua` is read from the game's own ground, on a PC with WoW Forever installed. Read only; nothing in
the game folder is changed.

1. `extract.py <WoW>/Data <build config> Azeroth 775971 <out>` and the same with `Kalimdor 782779`.
   The build config is the file under `Data/config` whose `build-uid` is `wowf` (1.60.1: `666c7832…`).
   `casc.py` is a small read-only reader for the game's file store. Each continent takes under a minute.
   Out: `<name>.npz` with, per 4.17 yd cell, how many of its ground triangles are steeper than 50°, holes,
   water (and how deep), the liquid's height, and each 33 yd chunk's area id.
2. `bake.py ../../Data/Terrain.lua` (run beside the two `.npz`): 16.67 yd cells, open / water / too steep /
   deep water. Cells along the roads in `Data/Roads.lua` are kept walkable (towns on platforms, passes).
   `view.py` draws an area for checking by eye.

Not yet read: buildings, walls, rocks and trees placed on the ground (WMO and M2 models).
