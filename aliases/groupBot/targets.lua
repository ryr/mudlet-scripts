-- regex: ^ц\s+(?<targets>.+)$
-- name: targets
-- group: groupBot
-- order: 6
-- active: yes

sowvar.target_table = {}

sow.setTargets(matches.targets)

cecho("<cyan>Целы обновлены:" .. sow.getTargets() .. "\n\n")
