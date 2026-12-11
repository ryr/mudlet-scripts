-- regex: ^\[ Exits: (?<exits>[NESWUD\(\)\s]+) \]$
-- regex: ^\[ Exits: (?<exits>None!) \]$
-- name: roomExitsCatch
-- group: mudMapper
-- order: 1
-- active: yes

sow.MudMapper.update_room(matches.exits)
