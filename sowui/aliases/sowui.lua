-- regex: ^sowui(?:\s+(\w+)(?:\s+(.*))?)?$
-- name: sowui
-- group: (root)
-- order: 1
-- active: yes

-- Управление раскладкой sowui поверх BaseUI (sowui для справки).
if sowui and sowui.ui and sowui.ui.command then
  sowui.ui.command(matches[2], matches[3])
end
