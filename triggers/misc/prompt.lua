-- regex: ^(?<hp>\d+)H \d+M \d+V \d+\.\d+%X (?<money>\d+)C( \[(?<char>[^:]+):.+\](\-\[(?<victim>[^:]+):.+\])? \[(?<target>[^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*>
-- name: prompt
-- group: misc
-- order: 10
-- active: yes

-- in_fight/target читает бот (BotCore: Bot.fight_state): не убирайте их
-- и не меняйте формат target (пробелы заменяются точками).

sowvar.status_reached = true

if matches.target then
  sowvar.is_fighting = true
  sowvar.target = matches.target:gsub(" ", ".")
else
  sowvar.is_fighting = false
end

if sowvar.exchange_detect then
  echo(" -- БИРЖА_ОФФ")
  sowvar.exchange_detect = false
end

if sowvar.lot ~= "" then
  sowvar.lot = ""
end
if sowvar.item ~= "" then
  sowvar.item = ""
end

if sowvar.check_soul_stealer then
  sowvar.check_soul_stealer = false
end

sowvar.money = matches.money
