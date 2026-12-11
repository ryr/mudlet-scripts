-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?Вы не можете произнести ни слова\.
-- name: silence
-- group: affects
-- order: 1
-- active: yes

echo(" ------------------- [ МОЛЧАНКА ]")

sow.sendWithClear("вст", "пере", "пом")
sow.disableClear()
