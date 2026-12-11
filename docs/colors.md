# Цвета в Mudlet

Справочник по цветовым кодам для `echo`-функций. В Mudlet три «цветные» функции с разным синтаксисом — их легко перепутать.

## `cecho` — именованные цвета

```lua
cecho("<red>красный <green>зелёный <gray>серый <reset>\n")
```

- `<имя>` — имя из глобальной таблицы `color_table` (палитра CSS/SVG).
- `<fg:bg>` — текст и фон: `cecho("<white:dark_green>текст")`.
- Форматирование: `<b>…</b>`, `<i>…</i>`, `<u>…</u>`, `<s>…</s>`, `<o>…</o>`.
- Сброс: `<reset>` или `<r>`.
- Имена регистрозависимы; для составных доступны оба стиля — `snake_case` и `CamelCase`: `light_blue` / `LightBlue`, `alice_blue` / `AliceBlue`.

Примеры имён (полный список — в `color_table`):

| Категория | Имена |
|-----------|-------|
| Базовые | `black`, `white`, `red`, `green`, `blue`, `yellow`, `cyan`, `magenta`, `purple`, `maroon`, `navy`, `pink`, `orange`, `brown`, `gold`, `khaki`, `coral`, `salmon`, `violet`, `plum`, `orchid`, `turquoise`, `aquamarine`, `tan`, `sienna`, `peru`, `beige`, `ivory`, `wheat` |
| Серые | `gray`/`grey`, `light_gray`/`light_grey`, `dim_gray`/`dim_grey`, `slate_gray`/`slate_grey`, `dark_slate_gray` |
| Синие | `light_blue`, `sky_blue`, `royal_blue`, `steel_blue`, `dodger_blue`, `midnight_blue`, `navy_blue`, `powder_blue`, `cornflower_blue`, `cadet_blue`, `alice_blue`, `blue_violet` |
| Зелёные | `lime_green`, `forest_green`, `sea_green`, `spring_green`, `dark_green`, `dark_sea_green`, `olive_drab`, `yellow_green`, `lawn_green` |
| Тёплые | `firebrick`, `indian_red`, `tomato`, `hot_pink`, `deep_pink`, `rosy_brown`, `goldenrod`, `chocolate` |

В рантайме в `color_table` также добавляются ANSI-имена профиля: `ansi_red`, `ansi_light_red`, `ansi_000`…`ansi_015`.

Важно: **в `cecho` нет десятичного RGB и hex.** `<150,150,150>` и `<#ff0000>` не сработают. Также отсутствуют `silver` и `darkgray` — для серого используй `gray`/`grey`, `light_gray`, `dim_gray`, `slate_gray`.

## `decho` — десятичный RGB

```lua
decho("<255,0,0>красный <0,255,0:0,0,0>зелёный на чёрном\n")
```

- `<R,G,B>` или `<R,G,B:R,G,B>` (фон опционален), значения 0–255.
- Можно задать только фон: `<:R,G,B>`.
- Сброс: `<r>`.

## `hecho` — hex

```lua
hecho("|cff0000,00ff00красный на зелёном|r\n")
```

- `|cRRGGBB` или `|cRRGGBB,RRGGBB` (фон опционален), сброс `|r`.
- Понимает и формы с `#`: `#RRGGBB`, `#RRGGBB,RRGGBB`, `#r`.

## Как посмотреть все имена `color_table`

Вставь в Mudlet (`lua ...` или временный скрипт):

```lua
local names = {}
for k in pairs(color_table) do names[#names + 1] = k end
table.sort(names)
cecho("<yellow>color_table (" .. #names .. "):<reset>\n" .. table.concat(names, ", ") .. "\n")
```

Или `display(color_table)` — покажет имена и их RGB-компоненты.

## Быстрый выбор

- цвет по названию → `cecho`: `cecho("<orange>текст")`;
- точный оттенок цифрами → `decho`: `decho("<150,150,150>текст")`;
- точный цвет из hex → `hecho`: `hecho("|c969696текст")`.

