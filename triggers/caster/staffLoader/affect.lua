-- regex: ^   магический посох: (?<element>[а-яё]+)  (?<time>.+)$
-- name: affect
-- group: caster/staffLoader
-- order: 4
-- active: yes

if sowvar.is_staff_loading and not sowvar.auto_assist then
  send("гг посох: " .. matches.element .. " " .. matches.time)
  sowvar.is_staff_loading = false
end
