-- regex: ^дт\s+(?<dir>.+)$
-- name: dtAdd
-- group: mudMapper
-- order: 1
-- active: yes

-- ^дт\s+(?<dir>.+)$

-- дт восток / дт в — пометить комнату в указанном направлении как death trap:
-- создаёт комнату (если её ещё нет на карте), блокирует (lockRoom) и вешает фичу "#".
sow.MudMapper.mark_dt_dir(matches.dir)
