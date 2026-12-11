-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?Отлично! Вы прошли проверку на ботинг\.$
-- name: success
-- group: antiBot
-- order: 2
-- active: yes

send("гг Ойтлично! Вы прошли проверку на ботинг.")
demonnic.chat:append("OOC")
sowvar.antiBotLastSent = 0
