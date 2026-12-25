-- map-sync zone: Порт Элендора (areaID 35, rooms 3)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Порт Элендора",
  areaID = 35,
  rooms = {
    [1792] = { name = "[128061] Грязный переулочек", hash = "128061", x = -53, y = 4, z = 0, exits = { east = 1829, south = 1791, west = 1793 } },
    [1793] = { name = "[128060] Грязный переулочек", hash = "128060", x = -54, y = 4, z = 0, exits = { north = 1794, east = 1792 }, stubs = { 6 } },
    [1794] = { name = "[128016] У причалов", hash = "128016", x = -54, y = 5, z = 0, exits = { south = 1793 }, stubs = { 1, 5 } },
  },
}
