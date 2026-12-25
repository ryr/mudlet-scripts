-- map-sync zone: Конюшни (areaID 75, rooms 6)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Конюшни",
  areaID = 75,
  rooms = {
    [4125] = { name = "[181001] Перед воротами конюшен", hash = "181001", x = 0, y = 0, z = 0, exits = { east = 4124, west = 4126 } },
    [4126] = { name = "[181003] Двор конюшни", hash = "181003", x = -1, y = 0, z = 0, exits = { north = 4127, east = 4125, south = 4128, west = 4129 } },
    [4127] = { name = "[181028] Навозная куча", hash = "181028", x = -1, y = 1, z = 0, exits = { south = 4126 } },
    [4128] = { name = "[181029] Кузница", hash = "181029", x = -1, y = -1, z = 0, exits = { north = 4126 } },
    [4130] = { name = "[181014] Двор конюшни", hash = "181014", x = -3, y = 0, z = 0, exits = { north = 4131, east = 4129 }, stubs = { 5 } },
    [4131] = { name = "[181012] Восточные стойла", hash = "181012", x = -3, y = 1, z = 0, exits = { south = 4130 }, stubs = { 1, 4, 5 }, doors = { e = 2, w = 2 } },
  },
}
