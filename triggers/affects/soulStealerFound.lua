-- regex: ^\s{2,3}(?<name>[А-ЯЁа-яё]+)\s{1,25}Д\s{4}Д
-- name: soulStealerFound
-- group: affects
-- order: 2
-- active: yes

if sowvar.check_soul_stealer and matches.name == sowvar.char_name then
  sowvar.check_soul_stealer = false
  sow.sendUnique("осуш освобождения")
end