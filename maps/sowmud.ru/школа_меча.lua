-- map-sync zone: Школа Меча (areaID 2, rooms 3)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Школа Меча",
  areaID = 2,
  rooms = {
    [294] = { name = "[462006] Лесная дорога", hash = "462006", x = 0, y = -2, z = 0, exits = { east = 295, south = 293 } },
    [295] = { name = "[462007] Поляна перед замком", hash = "462007", x = 1, y = -2, z = 0, exits = { north = 296, west = 294 } },
    [296] = { name = "[462008] У ворот замка", hash = "462008", x = 1, y = -1, z = 0, exits = { south = 295 }, stubs = { 1 }, doors = { n = 2 } },
  },
}
