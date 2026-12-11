-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?([^:" ]+) поделил(а|и)? \d+ монет(у|ы)? между (?<count>\d+) членами группы, каждый получил \d+ монет(ы|у)?\.$
-- name: count
-- group: group
-- order: 1
-- active: yes

echo(" ---- [" .. matches.count .. "]")

sowvar.group_count = matches.count
				
