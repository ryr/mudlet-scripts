-- regex: ^Пользователь: \[(?<account>.+)\], активный персонаж: \[(?<name>.+)\]
-- command: 1
-- name: character
-- group: autoEnter
-- order: 3
-- active: yes

-- имя -> класс, подставляется при сборке пакета из .env (MUD_CHARS=Имя:класс,…)
local CLASSES = ${MUD_CLASSES}

sowvar.char_name = matches.name
sowvar.char_class = CLASSES[sowvar.char_name] or ""

sowvar.is_warrior     = sowvar.char_class == "воин"
sowvar.is_barbarian   = sowvar.char_class == "варвар"
sowvar.is_ranger      = sowvar.char_class == "следопыт"
sowvar.is_thief       = sowvar.char_class == "вор"
sowvar.is_paladin     = sowvar.char_class == "паладин"
sowvar.is_dk          = sowvar.char_class == "дк"
sowvar.is_mage        = sowvar.char_class == "маг"
sowvar.is_druid       = sowvar.char_class == "друид"
sowvar.is_healer      = sowvar.char_class == "лекарь"
sowvar.is_necromancer = sowvar.char_class == "некромант"
