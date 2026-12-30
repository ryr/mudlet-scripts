-- name: baseui_compat
-- group: (root)
-- order: 8
-- active: yes

-- =====================================================================
-- sowui/baseui_compat — слой совместимости поверх mudlet-base-ui
-- =====================================================================
-- Исходник BaseUI не меняется: мы оборачиваем его публичные функции
-- (layoutDock, dockSection, dockAll, sectionDropped, restyle, build,
-- hide/show, uninstall) и используем публичные объекты BaseUI.container,
-- BaseUI.container.Inside, BaseUI.sections. Вся раскладка sowui (доки,
-- колонки, секции, разделители) считается здесь; если будущая версия
-- BaseUI изменит эти имена, правится только этот модуль.

sowui = sowui or {}
if type(sowui.baseui) == "table" and type(sowui.baseui.reset) == "function" then
  pcall(sowui.baseui.reset)
end
local C = {}
sowui.baseui = C

local L = sowui.layout
local function px(v) return tostring(math.floor((tonumber(v) or 0) + 0.5)) .. "px" end

C.runtime = nil
C.orig = {}
C.hooks = {}
C.docks = {}
C.splitters = {}
C.splitterMeta = {}
C.drag = nil
C.attached = false

local function warn_once(msg)
  if C.warned then return end
  C.warned = true
  pcall(cecho, "\n<red>sowui: " .. tostring(msg) .. "\n")
end

local function call(obj, method, ...)
  if type(obj) == "table" and type(obj[method]) == "function" then
    return pcall(obj[method], obj, ...)
  end
  return false
end

local function delete_window(w)
  if not w then return end
  pcall(function() w:hide() end)
  pcall(function() w:delete() end)
end

local function delete_named(name)
  local w = Geyser and Geyser.windowList and Geyser.windowList[name]
  if w then delete_window(w) end
end

local function base_ready()
  return type(BaseUI) == "table" and type(BaseUI.container) == "table" and
    type(BaseUI.container.Inside) == "table"
end

local function runtime()
  return C.runtime
end

local function style_section(section, theme)
  if not section then return end
  local dockedCss = [[background-color: transparent; border: 0px; padding-left: 2px; qproperty-alignment: 'AlignLeft | AlignTop';]]
  local buttonCss = string.format(
    "QLabel{ border-color: %s; background-color: %s; } QLabel::hover{ background-color: %s; }",
    theme.border, theme.bg, theme.hover)
  local title = L.sectionTitles[section.sowuiKey] or (section.titleText or "")
  section.buttonstyle = buttonCss
  if section.exitLabel then pcall(function() section.exitLabel:setStyleSheet(buttonCss) end) end
  if section.minimizeLabel then pcall(function() section.minimizeLabel:setStyleSheet(buttonCss) end) end
  section.titleTxtColor = theme.accent
  section.titleFormat = "l8"
  pcall(function() section:setTitle("&#9776; " .. title, theme.accent, "l8") end)
  if section.headerRule then
    pcall(function() section.headerRule:setStyleSheet("background-color: " .. theme.borderSoft .. "; border: 0px;") end)
  end
  section.adjLabelstyle = dockedCss
  if section.adjLabel then pcall(function() section.adjLabel:setStyleSheet(dockedCss) end) end
end

local function style_dock(container, theme)
  if not container then return end
  local dockCss = string.format("background-color: %s; border: 1px solid %s;", theme.bg, theme.border)
  local buttonCss = string.format(
    "QLabel{ border-color: %s; background-color: %s; } QLabel::hover{ background-color: %s; }",
    theme.border, theme.bg, theme.hover)
  container.adjLabelstyle = dockCss
  pcall(function() container.adjLabel:setStyleSheet(dockCss) end)
  container.buttonstyle = buttonCss
  if container.exitLabel then pcall(function() container.exitLabel:setStyleSheet(buttonCss) end) end
  if container.minimizeLabel then pcall(function() container.minimizeLabel:setStyleSheet(buttonCss) end) end
  container.titleTxtColor = theme.text
  container.titleFormat = "l"
  pcall(function() container:setTitle() end)
end

-- ---------------------------------------------------------------- splitters

local function splitter_style(axis, passive)
  local themeName = type(BaseUI) == "table" and BaseUI.themeName or "midnight"
  local th = L.theme(themeName)
  if passive then
    -- ручка-подсказка у дока в цвете рамки BaseUI
    if axis == "v" then
      return string.format("background-color: transparent; border: 0px; border-left: 2px solid %s;", th.border)
    end
    return string.format("background-color: transparent; border: 0px; border-top: 2px solid %s;", th.border)
  end
  -- активные разделители колонок/секций — тонкая линия в цвет рамки BaseUI,
  -- при наведении подсвечивается акцентом темы
  if axis == "v" then
    return string.format(
      "QLabel { background-color: transparent; border: 0px; border-left: 1px solid %s; } QLabel::hover { background-color: %s; }",
      th.border, th.hover)
  end
  return string.format(
    "QLabel { background-color: transparent; border: 0px; border-top: 1px solid %s; } QLabel::hover { background-color: %s; }",
    th.border, th.hover)
end

local function split_click(id, event)
  if type(event) ~= "table" or event.button ~= "LeftButton" then return end
  local target = C.geom and C.geom.splitters and C.geom.splitters[id]
  if not target or type(target.start) ~= "function" then return end
  local mx, my = getMousePosition()
  C.drag = { id = id, target = target, mx = mx, my = my, state = target.start(mx, my) }
end

local function split_move(id, event)
  if not C.drag or C.drag.id ~= id then return end
  local mx, my = getMousePosition()
  local target = C.drag.target
  if type(target.move) == "function" then
    local ok, err = pcall(target.move, mx, my, C.drag.state, mx - C.drag.mx, my - C.drag.my)
    if not ok then
      C.drag = nil
      warn_once(err)
      return
    end
  end
end

local function split_release(id, event)
  if not C.drag or C.drag.id ~= id then return end
  local target = C.drag.target
  C.drag = nil
  if type(target.finish) == "function" then pcall(target.finish) end
  if runtime() and runtime().persist then pcall(runtime().persist) end
end

local function place_splitter(id, parent, x, y, w, h, axis, target, passive)
  local label = C.splitters[id]
  if not label or label.deleted or not Geyser.windowList[label.name] then
    label = Geyser.Label:new({
      name = "SowUI_split_" .. tostring(id):gsub("[^%w_%-]", "_"),
      x = px(x), y = px(y), width = px(w), height = px(h),
      fillBg = 1,
    }, parent)
    if not label then return end
    C.splitters[id] = label
    C.splitterMeta[id] = { axis = axis, passive = passive == true }
    if passive then
      pcall(function() label:enableClickthrough() end)
    else
      label:setClickCallback(function(event) split_click(id, event) end)
      label:setMoveCallback(function(event) split_move(id, event) end)
      label:setReleaseCallback(function(event) split_release(id, event) end)
      pcall(function() label:setCursor(axis == "v" and "ResizeHorizontal" or "ResizeVertical") end)
    end
  end
  if not passive then
    pcall(function() label:disableClickthrough() end)
    if tostring(id):match("^dock:") then
      label:setStyleSheet("background-color: rgba(0,0,0,0); border: 0px;")
    elseif not C.splitterMeta[id] then
      C.splitterMeta[id] = { axis = axis, passive = false }
    end
  end
  local meta = C.splitterMeta[id]
  if meta then pcall(function() label:setStyleSheet(splitter_style(meta.axis, meta.passive)) end) end
  if parent and label.container ~= parent then
    local ok = pcall(function() label:changeContainer(parent) end)
    if not ok then end
  end
  local pax = (parent and parent:get_x()) or 0
  local pay = (parent and parent:get_y()) or 0
  if math.abs(label:get_x() - (pax + x)) > 0.6 or math.abs(label:get_y() - (pay + y)) > 0.6 then
    label:move(px(x), px(y))
  end
  if math.abs(label:get_width() - w) > 0.6 or math.abs(label:get_height() - h) > 0.6 then
    label:resize(px(w), px(h))
  end
  if label.hidden then label:show() end
  if not C.splitterRaised then C.splitterRaised = true end
  pcall(function() label:raise() end)
  C.geom.splitters[id] = target
  target.visible = true
end

local function hide_and_prune_splitters()
  if not C.geom then return end
  for id, label in pairs(C.splitters) do
    local target = C.geom.splitters and C.geom.splitters[id]
    if not target then
      delete_window(label)
      C.splitters[id] = nil
      C.splitterMeta[id] = nil
    elseif not target.visible then
      label:hide()
    end
  end
end

local function delete_splitters()
  for id, label in pairs(C.splitters) do
    delete_window(label)
    C.splitters[id] = nil
  end
  C.splitterMeta = {}
  C.drag = nil
end

-- ------------------------------------------------------------ dock helpers

local function column_container(dockKey, colId)
  local dock = C.docks[dockKey]
  if not dock or not dock.inside then return nil end
  local c = dock.columns[colId]
  if not c or c.deleted or not Geyser.windowList[c.name] then
    c = Geyser.Container:new({
      name = "SowUI_col_" .. dockKey .. "_" .. tostring(colId):gsub("[^%w_%-]", "_"),
      x = 0, y = 0, width = 1, height = 1,
    }, dock.inside)
    dock.columns[colId] = c
  end
  return c
end

local function prune_columns(dockKey, keep)
  local dock = C.docks[dockKey]
  if not dock then return end
  for colId, c in pairs(dock.columns) do
    if not keep[colId] then
      -- если внутри ещё осталась секция (например, перетаскиваемая), не удаляем
      local has_child = false
      if c.windowList then
        for _ in pairs(c.windowList) do has_child = true break end
      end
      if not has_child then
        delete_window(c)
        dock.columns[colId] = nil
      end
    end
  end
end

local function ensure_left_dock(visible, widthPx, theme)
  local dock = C.docks.left
  if not dock or not dock.container or dock.container.deleted or not Geyser.windowList[dock.container.name] then
    local container = Adjustable.Container:new({
      name = "SowUILeftDock",
      x = "0px", y = "0px", width = px(widthPx or 200), height = "100%",
      attached = "left",
      titleText = "SowUI",
      titleTxtColor = theme.text,
      autoLoad = false,
      autoSave = false,
    })
    dock = { container = container, inside = container and container.Inside, columns = {} }
    C.docks.left = dock
    style_dock(container, theme)
  end
  if not dock.container then return nil end
  dock.container.raiseOnClick = false
  style_dock(dock.container, theme)
  if not visible then
    if dock.container.hidden ~= true then pcall(function() dock.container:hide() end) end
    if dock.container.attached then pcall(function() dock.container:detach() end) end
    return dock
  end
  if dock.container.hidden then dock.container:show() end
  if dock.container.minimized then
    -- свёрнутый док не растягиваем и не прикрепляем к борту: он занимает
    -- только строку заголовка, пока пользователь его не развернёт
    dock.inside = dock.container.Inside
    return dock
  end
  if math.abs(dock.container:get_width() - widthPx) > 0.6 or
     math.abs(dock.container:get_x()) > 0.6 or
     math.abs(dock.container:get_y()) > 0.6 then
    Geyser.Container.resize(dock.container, px(widthPx), "100%")
    Geyser.Container.move(dock.container, "0px", "0px")
    if dock.container.attached then
      pcall(function() dock.container:adjustBorder() end)
    end
  end
  if dock.container.attached ~= "left" then
    pcall(function() dock.container:attachToBorder("left") end)
  end
  dock.inside = dock.container.Inside
  return dock
end

-- --------------------------------------------------------------- geometry

local function fit_section_inside(section)
  if not section or not section.Inside then return end
  local ins = section.Inside
  local sx, sy = section:get_x(), section:get_y()
  local sw, sh = section:get_width(), section:get_height()
  if math.abs(ins:get_x() - sx) > 0.6 or math.abs(ins:get_y() - (sy + 20)) > 0.6 then
    pcall(function() ins:move(0, 20) end)
  end
  if math.abs(ins:get_width() - sw) > 0.6 or math.abs(ins:get_height() - math.max(1, sh - 20)) > 0.6 then
    pcall(function() ins:resize("100%", "100%-20") end)
  end
end

local function header_height(dockKey, dockCfg, insideW)
  local total = 0
  local rt = runtime()
  for _, key in ipairs(dockCfg.header) do
    local section = rt and rt.sections[key]
    if section and not section.draggedOut then
      local h = 60
      if rt.sectionHeaderHeight then
        h = rt.sectionHeaderHeight(key, insideW) or h
      end
      total = total + h + 2
    end
  end
  if total > 0 then total = total - 2 end
  return total
end

local function apply_dock(dockKey, dockCfg, settings, winW, winH, theme, geom)
  local dock = C.docks[dockKey]
  if not dock or not dock.container or not dock.inside then return nil end
  local inside = dock.inside
  local insideW = inside:get_width() or 0
  local insideH = inside:get_height() or 0
  if insideW < 10 or insideH < 10 then return nil end
  local rt = runtime()

  local hdrH = header_height(dockKey, dockCfg, insideW)
  local yCols = hdrH > 0 and (hdrH + 2) or 0
  local colH = math.max(20, insideH - yCols)
  local cols = dockCfg.columns or {}
  local widths = L.splitPixels(insideW, cols, "width", 100)

  -- шапка дока
  local hy = 0
  for _, key in ipairs(dockCfg.header) do
    local section = rt.sections[key]
    if section and not section.draggedOut then
      local h = rt.sectionHeaderHeight(key, insideW) or 60
      section.sowuiKey = key
      if section.container ~= inside then
        pcall(function() section:changeContainer(inside) end)
      end
      local ax = inside:get_x()
      local ay = inside:get_y() + hy
      if math.abs(section:get_x() - ax) > 0.6 or math.abs(section:get_y() - ay) > 0.6 then
        section:move("0px", px(hy))
      end
      if math.abs(section:get_width() - insideW) > 0.6 or math.abs(section:get_height() - h) > 0.6 then
        section:resize("100%", px(h))
      end
      if section.hidden then section:show() end
      fit_section_inside(section)
      if rt.layoutHeaderSection then
        pcall(rt.layoutHeaderSection, key, section, insideW, h)
      end
      hy = hy + h + 2
    end
  end

  -- колонки и секции
  local keep = {}
  local x = 0
  local colGeom = {}
  for ci, col in ipairs(cols) do
    local colW = widths[ci] or 0
    local cont = column_container(dockKey, col.id)
    keep[col.id] = true
    if cont then
      local cax, cay = inside:get_x() + x, inside:get_y() + yCols
      if math.abs(cont:get_x() - cax) > 0.6 or math.abs(cont:get_y() - cay) > 0.6 then
        cont:move(px(x), px(yCols))
      end
      if math.abs(cont:get_width() - colW) > 0.6 or math.abs(cont:get_height() - colH) > 0.6 then
        cont:resize(px(colW), px(colH))
      end
      if cont.hidden then cont:show() end
      local active = {}
      for _, item in ipairs(col.sections) do
        local section = rt.sections[item.key]
        if section and not section.draggedOut then
          active[#active + 1] = item
        end
      end
      local heights = L.splitPixels(colH, active, "weight", 30)
      -- встроенной миникарте нужна высота на 15 строк карты и кнопку «Карта»
      -- под ней: не даём другим секциям сжать её ниже минимума
      local hMin = rt.minimapDockMinHeight and tonumber(rt.minimapDockMinHeight()) or nil
      if hMin and hMin > 0 then
        local mi
        for i, item in ipairs(active) do
          if item.key == "minimap" then mi = i break end
        end
        if mi and (heights[mi] or 0) < hMin and colH > hMin then
          local need = hMin - heights[mi]
          local avail, spare = 0, {}
          for i = 1, #active do
            if i ~= mi then
              spare[i] = math.max(0, (heights[i] or 0) - 30)
              avail = avail + spare[i]
            end
          end
          if avail > 0 then
            local take = math.min(need, avail)
            local added = 0
            for i = 1, #active do
              if i ~= mi and spare[i] > 0 then
                local t = take * spare[i] / avail
                heights[i] = heights[i] - t
                added = added + t
              end
            end
            heights[mi] = heights[mi] + added
            for i, item in ipairs(active) do
              item.weight = (heights[i] or 0) / math.max(1, colH)
            end
          end
        end
      end
      local sy = 0
      local secBounds = {}
      for si, item in ipairs(active) do
        local section = rt.sections[item.key]
        local h = heights[si] or 0
        section.sowuiKey = item.key
        if section.container ~= cont then
          pcall(function() section:changeContainer(cont) end)
        end
        local ax, ay = cont:get_x(), cont:get_y() + sy
        if math.abs(section:get_x() - ax) > 0.6 or math.abs(section:get_y() - ay) > 0.6 then
          section:move("0px", px(sy))
        end
        if math.abs(section:get_width() - colW) > 0.6 or math.abs(section:get_height() - h) > 0.6 then
          section:resize("100%", px(h))
        end
        if section.hidden then section:show() end
        fit_section_inside(section)
        secBounds[si] = {
          key = item.key, y = sy, h = h, weight = item.weight,
          prevWeight = active[si + 1] and item.weight or nil,
        }
        if active[si + 1] then
          secBounds[si].nextWeight = active[si + 1].weight
        end
        sy = sy + h
      end
      colGeom[ci] = { x = x, w = colW, col = col, sections = active, secBounds = secBounds }
      -- сохраняем актуальные веса после возможной нормализации?
      for si, item in ipairs(active) do
        -- nothing: weights live in settings table referenced by col
      end
    end
    x = x + colW
  end
  prune_columns(dockKey, keep)

  -- разделители колонок
  for ci = 1, #cols - 1 do
    local cg = colGeom[ci]
    local nextCg = colGeom[ci + 1]
    if cg and nextCg then
      local leftId, rightId = cg.col.id, nextCg.col.id
      local splitterId = "col:" .. dockKey .. ":" .. ci
      local insideX = inside:get_x()
      place_splitter(splitterId, inside, cg.x + cg.w - 4, yCols, 8, colH, "v", {
        start = function()
          return {
            leftId = leftId, rightId = rightId,
            wLeft = cg.col.width, wRight = nextCg.col.width,
            insideW = insideW,
          }
        end,
        move = function(mx, my, st, dx)
          local colsNow = settings[dockKey].columns
          local leftCol, rightCol, li, ri
          for i, c in ipairs(colsNow) do
            if c.id == st.leftId then leftCol, li = c, i end
            if c.id == st.rightId then rightCol, ri = c, i end
          end
          if not (leftCol and rightCol) then return end
          local minW = math.min(0.08, (st.wLeft + st.wRight) / 3)
          local delta = dx / math.max(1, st.insideW)
          local newLeft = math.max(minW, math.min(st.wLeft + st.wRight - minW, st.wLeft + delta))
          leftCol.width = newLeft
          rightCol.width = st.wLeft + st.wRight - newLeft
          if runtime().applyLayout then runtime().applyLayout() end
        end,
      })
    end
  end

  -- горизонтальные разделители секций внутри колонок
  for ci, cg in ipairs(colGeom) do
    local bounds = cg.secBounds
    for si = 1, #bounds - 1 do
      local b, nb = bounds[si], bounds[si + 1]
      local keyB, keyN = b.key, nb.key
      local colId = cg.col.id
      local splitterId = "sec:" .. dockKey .. ":" .. colId .. ":" .. si
      local cont = C.docks[dockKey].columns[colId]
      place_splitter(splitterId, cont, 0, b.y + b.h - 4, cg.w, 8, "h", {
        start = function()
          return { keyA = keyB, keyB = keyN, wA = b.weight, wB = nb.weight, colH = colH }
        end,
        move = function(mx, my, st, dx, dy)
          local dockSettings = settings[dockKey]
          local col
          for _, c in ipairs(dockSettings.columns) do
            if c.id == colId then col = c break end
          end
          if not col then return end
          local a, bItem, ai, bi
          for i, item in ipairs(col.sections) do
            if item.key == st.keyA then a, ai = item, i end
            if item.key == st.keyB then bItem, bi = item, i end
          end
          if not (a and bItem) then return end
          local total = st.wA + st.wB
          local minW = math.min(0.05, total / 3)
          local delta = dy / math.max(1, st.colH)
          local newA = math.max(minW, math.min(total - minW, st.wA + delta))
          a.weight = newA
          bItem.weight = total - newA
          if runtime().applyLayout then runtime().applyLayout() end
        end,
      })
    end
  end

  return {
    x = dock.container:get_x(), w = dock.container:get_width(),
    insideX = inside:get_x(), insideW = insideW, insideH = insideH,
  }
end

function C.layout()
  if not C.attached or not base_ready() then return end
  local rt = runtime()
  if not rt then return end
  local settings = (rt.getSettings and rt.getSettings()) or rt.settings
  local winW, winH = getMainWindowSize()
  winW, winH = tonumber(winW) or 0, tonumber(winH) or 0
  local theme = L.theme(BaseUI.themeName or "midnight")
  if not C.geom then C.geom = { splitters = {} } end
  C.geom.splitters = {}

  if BaseUI.dormant() then
    local left = C.docks.left
    if left and left.container then
      left.container:hide()
      if left.container.attached then pcall(function() left.container:detach() end) end
    end
    if rt.hideFloating then rt.hideFloating() end
    for _, key in ipairs(L.sectionKeys) do
      local section = rt.sections[key]
      if section and section.draggedOut then pcall(function() section:hide() end) end
    end
    hide_and_prune_splitters()
    return
  end

  -- правый док — штатный контейнер BaseUI
  local right = C.docks.right
  if not right or not right.container or right.container.deleted then
    right = { container = BaseUI.container, inside = BaseUI.container.Inside, columns = {} }
    C.docks.right = right
  end
  right.inside = right.container.Inside
  right.container.raiseOnClick = false
  -- x-кнопка Adjustable скрывает контейнер, не запоминая это в BaseUI.settings;
  -- при живом UI док всегда должен быть виден, иначе остаётся только миникарта
  if right.container.hidden or right.container.auto_hidden then
    right.container:show()
    rt.needRaise = true
  end
  local rightMin = right.container.minimized == true
  if not rightMin and right.container.exitLabel and C.closeBoundTo ~= right.container then
    C.closeBoundTo = right.container
    pcall(function()
      right.container.exitLabel:setClickCallback(function()
        if type(BaseUI) == "table" and BaseUI.alias then
          BaseUI.alias("hide")
        end
      end)
    end)
  end
  local rightPx = math.max(160, math.floor(winW * settings.right_width + 0.5))
  if rightPx > winW - 160 then rightPx = math.max(160, winW - 160) end
  local wantX = winW - rightPx
  if not rightMin then
    if math.abs(right.container:get_width() - rightPx) > 0.6 or
       math.abs(right.container:get_x() - wantX) > 0.6 then
      -- двигаем и меняем размер без промежуточного adjustBorder (иначе на
      -- каждый шаг мыши border пересчитывается дважды и main мигает)
      Geyser.Container.resize(right.container, px(rightPx), "100%")
      Geyser.Container.move(right.container, "-" .. px(rightPx), "0px")
      if right.container.attached then
        pcall(function() right.container:adjustBorder() end)
      end
    end
    if right.container.attached ~= "right" then
      pcall(function() right.container:attachToBorder("right") end)
    end
  end
  right.inside = right.container.Inside

  local leftCfg = settings.left
  local leftHas = #leftCfg.header > 0 or #leftCfg.columns > 0
  local leftDock
  if leftHas then
    leftDock = ensure_left_dock(true, math.floor(winW * settings.left_width + 0.5), theme)
  else
    leftDock = C.docks.left
    if leftDock and leftDock.container and not leftDock.container.deleted then
      pcall(function() leftDock.container:hide() end)
      if leftDock.container.attached then pcall(function() leftDock.container:detach() end) end
    end
  end
  local leftPx = 0
  local leftMin = leftHas and leftDock and leftDock.container
    and leftDock.container.minimized == true

  -- раскладываем правый док (свёрнутый не трогаем: он не занимает борт)
  local rightGeom = nil
  if not rightMin then
    rightGeom = apply_dock("right", settings.right, settings, winW, winH, theme, C.geom)
  end
  -- левый док (если в нём есть что показывать)
  if leftHas and leftDock and leftDock.container and not leftMin then
    leftPx = leftDock.container:get_width() or 0
    apply_dock("left", settings.left, settings, winW, winH, theme, C.geom)
    -- как и у правого дока, фон-заголовок Adjustable лежит поверх всей
    -- площади контейнера: поднимаем содержимое над ним, иначе секция GROUP
    -- остаётся невидимой под adjLabel
    local lc = leftDock.container
    if lc.adjLabel then pcall(function() lc.adjLabel:raise() end) end
    if lc.exitLabel then pcall(function() lc.exitLabel:raise() end) end
    if lc.minimizeLabel then pcall(function() lc.minimizeLabel:raise() end) end
    if lc.Inside and type(lc.Inside.raiseAll) == "function" then
      pcall(function() lc.Inside:raiseAll() end)
    end
  end

  if rt.needRaise and rt.raiseContent then
    rt.needRaise = false
    pcall(rt.raiseContent)
  end

  -- разделители ширины доков (у бортов окна)
  if rightGeom and rightGeom.w and rightGeom.w > 0 then
    local startW = rightGeom.w
    -- только визуальная click-through полоска; ширину дока меняет штатная
    -- рамка Adjustable.Container у BaseUI (левые 10px заголовка)
    place_splitter("dockhint:right", nil, winW - startW, 0, 4, winH, "v", { visible = true }, true)
  end
  if leftHas and leftDock and leftDock.container and not leftMin then
    local startW = leftDock.container:get_width()
    place_splitter("dockhint:left", nil, startW - 4, 0, 4, winH, "v", { visible = true }, true)
  end

  hide_and_prune_splitters()

  if rt.syncFloatingMinimap then
    local rightOccupied = 0
    if not rightMin then rightOccupied = rightGeom and rightGeom.w or rightPx end
    rt.syncFloatingMinimap(winW, winH, rightOccupied, leftPx)
  end
  if rt.syncMainWrap then pcall(rt.syncMainWrap) end
end

-- ------------------------------------------------------------ BaseUI hooks

local function save_orig(name)
  C.orig[name] = BaseUI[name]
end

local function restore_orig(name)
  if C.orig[name] and type(BaseUI) == "table" then
    BaseUI[name] = C.orig[name]
    C.orig[name] = nil
  end
end

local function hook()
  if type(BaseUI) ~= "table" then return false end
  if C.hooked then return true end
  C.hooked = true

  save_orig("layoutDock")
  BaseUI.layoutDock = function() C.layout() end

  save_orig("dockSection")
  BaseUI.dockSection = function(key)
    local rt = runtime()
    local section = rt and rt.sections[key]
    if not section or not section.draggedOut then return false end
    if section.attached then pcall(function() section:detach() end) end
    local target = rt.columnForSection and rt.columnForSection(key)
    if not target then return false end
    pcall(function() section:changeContainer(target) end)
    if section.draggedOut then return false end
    C.layout()
    if section.autoSave and type(section.save) == "function" then pcall(function() section:save() end) end
    if rt.persist then pcall(rt.persist) end
    return true
  end

  save_orig("dockAll")
  BaseUI.dockAll = function()
    local rt = runtime()
    local docked, stuck = 0, 0
    for _, key in ipairs(L.sectionKeys) do
      local section = rt and rt.sections[key]
      if section and section.draggedOut then
        if BaseUI.dockSection(key) then docked = docked + 1 else stuck = stuck + 1 end
      end
    end
    return docked, stuck
  end

  save_orig("sectionDropped")
  BaseUI.sectionDropped = function(_, name)
    local rt = runtime()
    if not rt then return end
    local section = rt.sections and rt.sectionsByWindow and rt.sectionsByWindow[name]
    if not section then
      for _, sec in pairs(rt.sections or {}) do
        if sec.name == name then section = sec break end
      end
    end
    if not section then return end
    C.layout()
    if section.autoSave and type(section.save) == "function" then pcall(function() section:save() end) end
    if rt.persist then pcall(rt.persist) end
  end

  save_orig("restyle")
  BaseUI.restyle = function()
    local result = C.orig.restyle and C.orig.restyle() or nil
    local rt = runtime()
    if rt and rt.styleAll then pcall(rt.styleAll) end
    return result
  end

  save_orig("build")
  BaseUI.build = function()
    local had = type(BaseUI.container) == "table" and not BaseUI.container.deleted
    local result = C.orig.build and C.orig.build() or nil
    if not had and type(BaseUI.container) == "table" and not BaseUI.container.deleted then
      local rt = runtime()
      if rt and rt.afterBuild then pcall(rt.afterBuild) end
      C.attached = true
      C.layout()
    end
    return result
  end

  -- BaseUI меняет фон основного вывода под тему только если считает его
  -- «своим» (по умолчанию чёрный или сохранённый consoleTint). В профиле с
  -- собственным фоном тема меняла только док; при смене темы усыновляем
  -- текущий цвет как наш, чтобы «change the look» менял и основной блок.
  -- Adjustable.Container:lockContainer/unlockContainer меняют Inside (поля
  -- padding) у секции; возвращаем геометрию Inside к секции, иначе badges
  -- съезжает вправо после лока
  if Adjustable and Adjustable.Container then
    local A = Adjustable.Container
    if not C.origAdj then C.origAdj = {} end
    for _, method in ipairs({"lockContainer", "unlockContainer"}) do
      local original = A[method]
      if type(original) == "function" and not C.origAdj[method] then
        C.origAdj[method] = original
        A[method] = function(self, ...)
          local result = original(self, ...)
          local rt = runtime()
          if rt and rt.refitSection and rt.refitSection(self) then
            fit_section_inside(self)
          end
          return result
        end
      end
    end
    -- сворачивание/разворачивание доков: Adjustable при minimize снимает
    -- бронь борта, а restore сам её обратно не возвращает (attached уже
    -- false) — после обоих методов пересобираем раскладку, чтобы основной
    -- вывод правильно перестраивался и не оказывался под панелью
    for _, method in ipairs({"minimize", "restore"}) do
      local original = A[method]
      if type(original) == "function" and not C.origAdj[method] then
        C.origAdj[method] = original
        A[method] = function(self, ...)
          local result = original(self, ...)
          local isDock = (type(BaseUI) == "table" and self == BaseUI.container)
            or (C.docks and C.docks.left and self == C.docks.left.container)
          if isDock and C.attached and base_ready() then
            pcall(C.layout)
          end
          return result
        end
      end
    end
  end

  save_orig("setTheme")
  BaseUI.setTheme = function(name, quiet)
    local function adopt()
      if type(BaseUI.settings) == "table" and type(BaseUI.consoleTintIsOurs) == "function"
         and not BaseUI.consoleTintIsOurs() then
        local r, g, b, a = getBackgroundColor("main")
        BaseUI.settings.consoleTint = { r or 0, g or 0, b or 0, a or 255 }
      end
    end
    adopt()
    return C.orig.setTheme and C.orig.setTheme(name, quiet) or nil
  end

  save_orig("show")
  BaseUI.show = function()
    local rt = runtime()
    if rt then rt.needRaise = true end
    return C.orig.show and C.orig.show() or nil
  end

  save_orig("uninstall")
  BaseUI.uninstall = function()
    local original = C.orig.uninstall
    local rt = runtime()
    if rt and rt.beforeUninstall then pcall(rt.beforeUninstall) end
    C.unhook(true)
    local result = original and original() or nil
    return result
  end

  -- Встроенный чат BaseUI отключаем: чат ведёт sowui.chat, строки приходят
  -- только из наших триггеров. Триггерное дерево чата BaseUI — тоже.
  save_orig("armChatTriggers")
  BaseUI.armChatTriggers = function()
    if C.orig.armChatTriggers then pcall(C.orig.armChatTriggers) end
    pcall(disableTrigger, "Mudlet base UI chat capture")
  end
  save_orig("disarmChatTriggers")
  BaseUI.disarmChatTriggers = function()
    if C.orig.disarmChatTriggers then pcall(C.orig.disarmChatTriggers) end
    pcall(disableTrigger, "Mudlet base UI chat capture")
  end
  save_orig("routeChatLine")
  BaseUI.routeChatLine = function() end
  save_orig("addChatMessage")
  BaseUI.addChatMessage = function() end
  pcall(disableTrigger, "Mudlet base UI chat capture")

  return true
end

function C.unhook(silent)
  if not C.hooked then return end
  C.hooked = false
  delete_splitters()
  -- вернуть секции map/chat из наших колонок в контейнер BaseUI до удаления колонок
  local rt = runtime()
  if type(BaseUI) == "table" and base_ready() then
    if rt and rt.sections then
      for _, key in ipairs({"map", "chat"}) do
        local section = rt.sections[key]
        if section and not section.deleted and section.container ~= BaseUI.container.Inside then
          pcall(function() section:changeContainer(BaseUI.container.Inside) end)
        end
      end
    end
    for _, name in ipairs({"layoutDock", "dockSection", "dockAll", "sectionDropped", "restyle", "build", "setTheme", "show", "uninstall", "armChatTriggers", "disarmChatTriggers", "routeChatLine", "addChatMessage"}) do
      restore_orig(name)
    end
  end
  if C.origAdj and Adjustable and Adjustable.Container then
    for method, original in pairs(C.origAdj) do
      Adjustable.Container[method] = original
    end
  end
  C.origAdj = nil
  for _, dockKey in ipairs({"right", "left"}) do
    local dock = C.docks[dockKey]
    if dock then
      for _, c in pairs(dock.columns or {}) do
        if c and not c.deleted then
          local has_child = false
          if c.windowList then
            for _ in pairs(c.windowList) do has_child = true break end
          end
          if not has_child then delete_window(c) end
        end
      end
      if dockKey == "left" and dock.container then
        delete_window(dock.container)
      end
    end
  end
  C.docks = {}
  C.attached = false
  C.geom = nil
  C.runtime = nil
  if not silent then C.warned = false end
end

function C.restyleSplitters()
  for id, label in pairs(C.splitters or {}) do
    local meta = C.splitterMeta and C.splitterMeta[id]
    if label and not label.deleted and meta then
      pcall(function() label:setStyleSheet(splitter_style(meta.axis, meta.passive)) end)
    end
  end
end

C.styleSection = style_section
C.styleDock = style_dock
C.deleteWindow = delete_window

function C.columnTarget(dockKey, colId)
  return column_container(dockKey, colId)
end

function C.dockInside(dockKey)
  local dock = C.docks[dockKey]
  return dock and dock.inside or nil
end

-- Установить слой поверх BaseUI. runtime — таблица из uiLayout.lua.
function C.install(rt)
  if type(BaseUI) ~= "table" then return false end
  C.runtime = rt
  if not C.hooked then hook() end
  if BaseUI.container then
    if rt.beforeAttach then pcall(rt.beforeAttach) end
    C.attached = true
    if rt.afterBuild then pcall(rt.afterBuild) end
    C.layout()
  end
  return true
end

-- Почистить объекты прошлой загрузки скрипта (вызывается из uiLayout до install).
function C.reset()
  C.unhook(true)
  C.warned = false
  C.geom = nil
  C.drag = nil
end

return C
