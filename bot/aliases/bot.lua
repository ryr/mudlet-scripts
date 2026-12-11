-- regex: ^\.бот\s*(?<cmd>\S*)\s*(?<arg>.*)$
-- name: botCommand
-- group: (root)
-- order: 1
-- active: yes
-- =====================================================================
-- Алиас команд бота ".бот ..." — передаёт всё в Bot.command().
-- Реализация и справка: скрипт BotCore (botCore.lua).
-- =====================================================================

if not Bot then
  cecho("<red>[Bot] скрипт BotCore не загружен — алиас не работает\n")
  return
end

Bot.command(matches.cmd, matches.arg)
