-- exact: Вы мертвы. R.I.P.
-- name: groupRip
-- group: sowuiGroup
-- order: 20
-- active: yes

-- После смерти (R.I.P.) обновляем таблицу группы, как в pogonyaem.
local G = sowui and sowui.group
if G and type(G.on_rip) == "function" then
  G.on_rip()
end
