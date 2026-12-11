-- regex: ^Вес: \d+, Таймер: (?<timer>\d+), Материал: .+$
-- name: timer
-- group: equip
-- order: 4
-- active: yes

if sowvar.item ~= "" or sowvar.item ~= "-" then
  sowvar.set_timer_table[sowvar.item] = matches.timer
end
