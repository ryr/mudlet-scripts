-- map-sync zone: Рыцарский рубеж (areaID 109, rooms 2)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Рыцарский рубеж",
  areaID = 109,
  rooms = {
    [7110] = { name = "[380094] Перед северным трактом", hash = "380094", x = 0, y = 0, z = 0, exits = { east = 7109, west = 7111 } },
    [7112] = { name = "[380021] На мосту", hash = "380021", x = -2, y = 0, z = 0, exits = { east = 7111 }, stubs = { 1 } },
  },
}
