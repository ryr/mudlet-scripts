-- exact: Аватара Ямерта стоит тут.
-- name: depositeCoins
-- group: misc
-- order: 23
-- active: yes

local coins = sowvar.money - 100000
if coins > 0 and not sow.MudMapper.walking then
  send("влож " .. coins)
end
