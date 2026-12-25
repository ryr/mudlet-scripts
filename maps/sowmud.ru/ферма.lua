-- map-sync zone: Ферма (areaID 65, rooms 3)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Ферма",
  areaID = 65,
  rooms = {
    [3399] = { name = "[150001] Дорога на ферму", hash = "150001", x = 6, y = -3, z = 0, exits = { east = 829, west = 3400 } },
    [3400] = { name = "[150043] Дорога на ферму", hash = "150043", x = 5, y = -3, z = 0, exits = { east = 3399, west = 3401 } },
    [3402] = { name = "[150003] У ворот на ферму", hash = "150003", x = 3, y = -3, z = 0, exits = { east = 3401 }, stubs = { 1, 5, 6 }, doors = { w = 2 } },
  },
}
