-- map-sync zone: Горная цепь (areaID 30, rooms 5)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Горная цепь",
  areaID = 30,
  rooms = {
    [1647] = { name = "[444001] Горная тропа", hash = "444001", x = 18, y = 8, z = 0, exits = { north = 1648, south = 713 } },
    [1649] = { name = "[444003] Горная тропа", hash = "444003", x = 18, y = 10, z = 0, exits = { south = 1648, west = 1650 } },
    [1650] = { name = "[444004] Горная тропа", hash = "444004", x = 17, y = 10, z = 0, exits = { north = 1651, east = 1649 } },
    [1651] = { name = "[444005] Горная тропа", hash = "444005", x = 17, y = 11, z = 0, exits = { north = 1652, south = 1650 } },
    [1652] = { name = "[444006] Перед деревней", hash = "444006", x = 17, y = 12, z = 0, exits = { south = 1651 }, stubs = { 1 } },
  },
}
