-- regex: ^Вы (?<gain_exp>получили|потеряли) (?<exp>\d+) единиц(ы|у)? опыта\.
-- regex: ^Вы можете использовать (?<exp>\d+) опыта для тренировки умений и заклинаний\.
-- regex: ^Вам надо набрать (?<exp>\d+) опыта, чтобы достичь следующего уровня\.$
-- regex: ^Вы набрали (?<exp>\d+) опыта и имеете (?<gold>\d+)\((?<allgold>\d+)\) монет(у|ы)?\.$
-- regex: ^Кол-во потерянного опыта: (?<exp>\d+)$
-- regex: ^Вам необходимо (?<exp>\d+) опыта
-- name: exp
-- group: misc
-- order: 6
-- active: yes

selectString(matches.exp, 1)
creplace("<white>" .. sow.digit_fmt(matches.exp))

if matches.gold then
  selectString(matches.gold, 1)
  creplace("<yellow>" .. sow.digit_fmt(matches.gold))
  selectString(matches.allgold, 1)
  creplace("<yellow>" .. sow.digit_fmt(matches.allgold))
end

if matches.gain_exp then
  demonnic.chat:append("Local")
end
				
