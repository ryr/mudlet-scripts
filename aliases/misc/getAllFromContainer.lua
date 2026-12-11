-- regex: ^оов (?<c>.+)$
-- name: getAllFromContainer
-- group: misc
-- order: 4
-- active: yes

local c = matches.c
sendAll(
  "отпер " .. c,
  "откр " .. c,
  "взя все " .. c
)
