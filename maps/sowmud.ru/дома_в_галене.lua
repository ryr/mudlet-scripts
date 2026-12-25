-- map-sync zone: Дома в Галене (areaID 10, rooms 5)
-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.
return {
  name = "Дома в Галене",
  areaID = 10,
  rooms = {
    [538] = { name = "[455127] Прихожая", hash = "455127", x = -12, y = -1, z = 0, exits = { east = 537 }, stubs = { 5 }, doors = { w = 2 } },
    [567] = { name = "[455012] Улочка в укрепленном центре", hash = "455012", x = -13, y = 4, z = 0, exits = { west = 566 }, stubs = { 4 }, doors = { e = 2 } },
    [569] = { name = "[455055] Возле ратуши", hash = "455055", x = -18, y = 10, z = 0, exits = { north = 570, south = 568 } },
    [570] = { name = "[455063] Двор ратуши", hash = "455063", x = -18, y = 11, z = 0, exits = { north = 571, south = 569 }, stubs = { 4, 5 } },
    [571] = { name = "[455086] Главный холл ратуши", hash = "455086", x = -18, y = 12, z = 0, exits = { south = 570 }, stubs = { 1, 4, 5 } },
  },
}
