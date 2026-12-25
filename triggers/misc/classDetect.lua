-- regex: ^Вы .+, (?<class>[А-ЯЁа-яё ]+) \d+ уровня\.
-- name: classDetect
-- group: misc
-- order: 28
-- active: yes

local class = matches.class
class = utf8.lower(class)
sowvar.char_class = class
sowvar.is_mage        = (class == "маг")
sowvar.is_dk          = (class == "рыцарь смерти")
sowvar.is_necromancer = (class == "некромант")
sowvar.is_ranger      = (class == "следопыт")
sowvar.is_thief       = (class == "вор")
sowvar.is_warrior     = (class == "воин")
sowvar.is_barbarian   = (class == "варвар")
sowvar.is_paladin     = (class == "паладин")
sowvar.is_druid       = (class == "друид")
sowvar.is_healer      = (class == "лекарь")
cecho(" --- <green>[<reset>" .. class .. "<green>]<reset>")
