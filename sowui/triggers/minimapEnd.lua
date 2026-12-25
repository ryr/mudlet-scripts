-- regex: ^(?! {29}$)(?!(?=.*[+|:])[ +|:~/@mMGRO%=$\"#?_!\].>v^-]{29}$).*$
-- name: minimapEnd
-- group: minimap
-- order: 20
-- active: yes

-- Любая строка, не входящая в блок миникарты, сразу закрывает накопленный
-- блок (без ожидания таймера). Иначе при быстром беге несколько карт
-- подряд склеивались в один скрытый буфер и показывалась только последняя.
local MM = sowui and sowui.minimap
if MM and type(MM.finish) == "function" and (MM.block_len or 0) > 0 then
  MM.finish()
end
