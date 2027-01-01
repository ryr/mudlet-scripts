-- regex: ^Вы не можете сейчас призвать (?<name>.+)\.$
-- name: summonFail
-- group: groupBot
-- order: 10
-- active: yes
-- =====================================================================
-- Сервер сообщил, что игрока нельзя призвать прямо сейчас: запоминаем
-- его в sow.GroupSummon, чтобы не повторять призыв бесконечно.
-- =====================================================================

if sow and sow.GroupSummon and type(sow.GroupSummon.on_fail) == "function" then
  sow.GroupSummon.on_fail(matches and matches.name or "")
end
