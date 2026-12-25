-- map-sync zone: Закрытая шахта Фелонада (areaID 33, rooms 2)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Закрытая шахта Фелонада",
  areaID = 33,
  rooms = {
    [1660] = { name = "[213002] По дороге", hash = "213002", x = 56, y = 7, z = 0, exits = { north = 1661, south = 1659 } },
    [1661] = { name = "[213003] Приближаясь к горам", hash = "213003", x = 56, y = 8, z = 0, exits = { south = 1660 }, stubs = { 1 } },
  },
}
