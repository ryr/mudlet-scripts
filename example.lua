-- пример скрипта вне профиля sow

-- не собираем зеленые субстанции с пола
sowvar.loot_ingrs = true

-- пример того, как можно задать свои заклинания для ротации
registerAnonymousEventHandler("sysLoadEvent", function()
  sowvar.spell_rotation = "1"
  local ok, err = sow.caster.set_rotation({
    { num = 1, key = "гроза", value = "гроза" },
  }, sowvar.spell_rotation)
  if not ok then cecho("<red>ротация: " .. tostring(err) .. "\n") end
end)
