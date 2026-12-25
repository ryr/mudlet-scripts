-- regex: ^(?<name>[А-ЯЁа-яё]+) ослеп(ла|ли)?!$
-- regex: ^Раскаленное пламя обожгло (?<name>ваши) глаза!$
-- regex: ^Раскаленное пламя обожгло глаза (?<inst_name>[А-ЯЁа-яё]+)!$
-- name: blind
-- group: affects
-- order: 6
-- active: yes

echo(" -------------- [ СЛЕПА ]")

if matches.name == "Вы" or matches.name == "ваши" then
  sow.sendWithClear("к слово.св")
 sow.disableClear()
 return
end

if sowvar.auto_assist then
  return
end

if matches.name then
  for k, v in pairs(sowvar.assist_who) do
    if matches.name == v then
      sow.sendWithClear("к слово.св", "пом")
      return
    end
  end
end

if matches.inst_name then
  if sow.isAssister(matches.inst_name) then
    sow.sendWithClear("к слово.св", "пом")
  end
end
