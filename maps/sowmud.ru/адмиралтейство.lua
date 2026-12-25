-- map-sync zone: Адмиралтейство (areaID 92, rooms 2)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Адмиралтейство",
  areaID = 92,
  rooms = {
    [5614] = { name = "[458082] На широком мосту", hash = "458082", x = 0, y = 1, z = 0, exits = { north = 5615, south = 5613 }, stubs = { 4 } },
    [5615] = { name = "[458001] Парадный вход", hash = "458001", x = 0, y = 2, z = 0, exits = { south = 5614 }, stubs = { 1 }, doors = { n = 2 } },
  },
}
