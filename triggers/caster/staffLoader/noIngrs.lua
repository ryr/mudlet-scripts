-- regex: ^Внутри .* нет '(?<item>.+)'\.$
-- name: noIngrs
-- group: caster/staffLoader
-- order: 1
-- active: yes

if sowvar.is_staff_loading and matches.item == sowvar.staff_ingr then
  sowvar.is_staff_loading = false
  send("гг посох: ингредиенты закончились! нужно закупить '" .. sowvar.staff_ingr .. "'")
end
