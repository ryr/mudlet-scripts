-- regex: ^(Заклинание|Умение): (?<value>.+), может изучить: (?<key>[А-ЯЁа-яё ]+)$
-- regex: ^Цвет: (?<key>.+), сила: (?<value>[0-9%]+)$
-- regex: ^(?<key>Реагенты): (?<value>.+)$
-- name: marketMatching
-- group: misc
-- order: 17
-- active: yes

if sowvar.lot_table[sowvar.lot_params] and sowvar.lot ~= "" then
	sowvar.lot_table[sowvar.lot_params][sowvar.lot] = "[ " .. matches.key .. " | " .. matches.value .. " ]"
end
