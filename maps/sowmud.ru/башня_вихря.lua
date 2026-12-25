-- map-sync zone: Башня вихря (areaID 106, rooms 3)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Башня вихря",
  areaID = 106,
  rooms = {
    [7034] = { name = "[159001] По дороге к вихрю", hash = "159001", x = 0, y = 0, z = 0, exits = { north = 7035, south = 7030 } },
    [7036] = { name = "[159003] По дороге к вихрю", hash = "159003", x = 1, y = 1, z = 0, exits = { north = 7037, west = 7035 } },
    [7037] = { name = "[159004] У ворот башни", hash = "159004", x = 1, y = 2, z = 0, exits = { south = 7036 }, stubs = { 1 } },
  },
}
