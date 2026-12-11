-- regex: ^петов (?<count>\d+)$
-- name: petCount
-- group: pet
-- order: 5
-- active: yes

sowvar.pet_count = matches.count

cecho("<cyan>Установлено кол-во петов: " .. sowvar.pet_count .. ", целы обновлены:" .. sow.getTargets())
send("")
