#!/usr/bin/env python3
"""Сборка Mudlet-пакетов `sow`, `sowbot` и `sowui` из каталогов репозитория.

Эти каталоги — **источник истины**: правки делаются в файлах, а пакет
пересобирается и ставится в профиль (`make package` / `make install-package`).
`--package sowbot` собирает бота из bot/, `--package sowui` — UI поверх mudlet-base-ui
из sowui/ (ей .env не нужен: секретов и плейсхолдеров в ней нет).
Файл — обычный Lua с шапкой-комментарием:

    -- regex: ^...$
    -- command: перевяз
    -- name: rebind
    -- group: misc
    -- order: 25
    -- active: yes

    <тело>

Сборщик читает шапки и тело, строит XML в формате Mudlet
(<MudletPackage version="1.001"> → TriggerPackage/AliasPackage/ScriptPackage),
манифест config.lua и упаковывает всё в build/sow.mpackage.

Примеры:
    python3 tools/build_package.py            # build/sow.mpackage
    python3 tools/build_package.py --dry-run  # только разбор и проверки
    python3 tools/build_package.py --xml-only # build/sow.xml + config.lua, без zip
"""

import argparse
import html
import re
import subprocess
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
BUILD = REPO / "build"

# Пакеты репозитория. roots: тип элемента -> (каталог, шаблон поиска); first: скрипт,
# который сборщик ставит первым в документе (Mudlet выполняет скрипты в порядке
# документа, `<order>` в XML не пишется).
PACKAGES = {
    "sow": {
        "roots": {"triggers": ("triggers", "**/*.lua"),
                  "aliases": ("aliases", "**/*.lua"),
                  "scripts": ("scripts", "**/*.lua")},
        "first": "sow",
        "title": "Сфера Миров: скрипты, триггеры и алиасы",
        "description": "Зеркало профиля Mudlet из репозитория mudlet-scripts: "
                       "scripts/, triggers/, aliases/. Собирается через make package.",
    },
    "sowbot": {
        "roots": {"aliases": ("bot/aliases", "**/*.lua"),
                  "scripts": ("bot", "*.lua")},
        "first": None,
        "title": "Сфера Миров: бот автопрохождения зон",
        "description": "Бот автопрохождения зон: bot/. Собирается через make package-bot.",
    },
    "sowui": {
        "roots": {"triggers": ("sowui/triggers", "**/*.lua"),
                  "aliases": ("sowui/aliases", "*.lua"),
                  "scripts": ("sowui", "*.lua")},
        "first": None,
        "title": "Сфера Миров: UI поверх mudlet-base-ui",
        "description": "UI поверх mudlet-base-ui: доки и колонки, чат, плашки, карта и миникарта: sowui/. "
                       "Собирается через make package-ui.",
    },
}

PACKAGE = "sow"
ROOTS = PACKAGES["sow"]["roots"]
FIRST = PACKAGES["sow"]["first"]
TITLE = PACKAGES["sow"]["title"]
DESCRIPTION = PACKAGES["sow"]["description"]

# Бутстрап сохранённой таблицы: Mudlet пишет в профиль только те переменные,
# которые есть в его модели (VarUnit; наполняется из XML профиля или из редактора
# Variables). Пакет может привезти переменную сам — installPackage() читает
# <VariablePackage> и заводит корень, после чего поля sowvar.* сохраняются.
# Пустая таблица здесь безопасна только на первом заходе: импорт присваивает
# значение (lI->setValue), поэтому поверх живых данных его ставить нельзя —
# вариант с этой строкой собирается отдельным файлом (*-vars) и установщик берёт
# его, лишь когда корня в профиле ещё нет.
VARS_BOOTSTRAP = (
    "  <VariablePackage>\n"
    "    <HiddenVariables />\n"
    "    <VariableGroup>\n"
    "      <name>sowvar</name>\n"
    "      <keyType>4</keyType>\n"
    "      <value />\n"
    "      <valueType>5</valueType>\n"
    "    </VariableGroup>\n"
    "  </VariablePackage>\n"
)


def set_package(name):
    """Выбрать пакет для сборки (см. PACKAGES)."""
    global PACKAGE, ROOTS, FIRST, TITLE, DESCRIPTION
    config = PACKAGES.get(name)
    if config is None:
        raise SystemExit("неизвестный пакет: %s (есть: %s)" % (name, ", ".join(sorted(PACKAGES))))
    PACKAGE = name
    ROOTS = config["roots"]
    FIRST = config["first"]
    TITLE = config["title"]
    DESCRIPTION = config["description"]
    return config

SECRET_KEYS = ("MUD_ACCOUNT", "MUD_PASSWORD")
PLACEHOLDER_RE = re.compile(r"\$\{([A-Za-z0-9_А-Яа-яЁё]+)\}")


def read_env(path):
    """KEY=VALUE из .env; кавычки и комментарии обрабатываются как в shell."""
    values = {}
    if not path.is_file():
        return values
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        values[key.strip()] = value.strip().strip('"').strip("'")
    return values


def parse_chars(raw):
    chars = {}
    for part in (raw or "").split(","):
        name, _, role = part.partition(":")
        name, role = name.strip(), role.strip().lower()
        if name and role:
            chars[name] = role
    return chars


def char_placeholders(chars):
    """Имя персонажа -> ${MUD_CHAR_<КЛАСС>_<N>}; N растёт внутри класса.

    Один класс может быть у нескольких персонажей, поэтому номер обязателен:
    MUD_CHARS=Кэлбо:следопыт,Айк:следопыт,Барг:некромант
      -> MUD_CHAR_СЛЕДОПЫТ_1, MUD_CHAR_СЛЕДОПЫТ_2, MUD_CHAR_НЕКРОМАНТ_1
    """
    counts, out = {}, {}
    for name, role in chars.items():
        counts[role] = counts.get(role, 0) + 1
        out[name] = "MUD_CHAR_%s_%d" % (role.upper(), counts[role])
    return out


def lua_quote(text):
    """Строка для вставки в Lua-код."""
    escaped = text.replace("\\", "\\\\").replace('"', '\\"')
    return '"%s"' % escaped.replace("\n", "\\n")


def classes_literal(raw_chars):
    """MUD_CHARS -> Lua-таблица { ["Имя"] = "класс", … } для ${MUD_CLASSES}.

    Подставляется в триггер autoEnter/character: по ней выставляются флаги классов.
    Пустой MUD_CHARS даёт `{}` — сборка не ломается, все флаги просто false.
    """
    chars = parse_chars(raw_chars)
    if not chars:
        return "{}"
    pairs = ", ".join("[%s] = %s" % (lua_quote(name), lua_quote(role))
                      for name, role in chars.items())
    return "{ %s }" % pairs

# типы паттернов Mudlet: 0 substring, 1 perl regex, 2 start of line, 3 exact, 4 lua
PATTERN_KEYS = {"substring": 0, "regex": 1, "start": 2, "exact": 3, "lua": 4}

# флаги из шапки -> атрибут is... элемента Trigger
FLAG_ATTRS = {
    "multiline": "isMultiline",
    "filter": "isFilterTrigger",
    "colorizer": "isColorizerTrigger",
    "color": "isColorTrigger",
    "color-fg": "isColorTriggerFg",
    "color-bg": "isColorTriggerBg",
    "perl-slash-g": "isPerlSlashGOption",
    "sound": "isSoundTrigger",
}

KINDS = {
    "triggers": "trigger",
    "aliases": "alias",
    "scripts": "script",
}

HEADER_RE = re.compile(r"^--\s*([a-zA-Z-]+):[ ]?(.*)$")


class Entry:
    __slots__ = ("kind", "name", "group", "order", "active", "patterns",
                 "command", "flags", "body", "path")

    def __init__(self, kind, path):
        self.kind = kind
        self.name = path.stem
        self.group = []
        self.order = 0
        self.active = True
        self.patterns = []      # [(тип, паттерн)]
        self.command = ""
        self.flags = []
        self.body = ""
        self.path = path


class Group:
    def __init__(self, name):
        self.name = name
        self.items = []
        self.children = {}

    def min_order(self):
        orders = [item.order for item in self.items]
        orders += [child.min_order() for child in self.children.values()]
        return min(orders) if orders else 0


def parse_entry(path, kind, warnings):
    entry = Entry(kind, path)
    lines = path.read_text(encoding="utf-8").split("\n")
    index = 0
    while index < len(lines):
        match = HEADER_RE.match(lines[index])
        if not match:
            break
        key, value = match.group(1), match.group(2)
        if key in PATTERN_KEYS:
            entry.patterns.append((PATTERN_KEYS[key], value))
        elif key == "command":
            entry.command = value
        elif key == "name":
            entry.name = value.strip()
        elif key == "group":
            entry.group = [] if value.strip() in ("", "(root)") else value.split("/")
        elif key == "order":
            try:
                entry.order = int(value.strip() or 0)
            except ValueError:
                warnings.append("%s: битый order: %r" % (path, value))
        elif key == "active":
            entry.active = value.strip() == "yes"
        elif key == "flags":
            entry.flags = [flag.strip() for flag in value.split(",") if flag.strip()]
        else:
            break
        index += 1

    while index < len(lines) and not lines[index].strip():
        index += 1

    entry.body = "\n".join(lines[index:]).rstrip("\n")
    return entry


def substitutions(env):
    """Плейсхолдер -> реальное значение (секреты, персонажи и их классы из .env)."""
    values = {key: env.get(key, "") for key in SECRET_KEYS}
    for name, token in char_placeholders(parse_chars(env.get("MUD_CHARS", ""))).items():
        values[token] = name
    # карта «имя -> класс» для триггера autoEnter/character (не секрет, поэтому
    # генерируется всегда: пустой MUD_CHARS даёт пустую таблицу, а не ошибку сборки)
    values["MUD_CLASSES"] = classes_literal(env.get("MUD_CHARS", ""))
    return values


def substitute(text, values, missing):
    if not text:
        return text

    def replace(match):
        key = match.group(1)
        if values.get(key):
            return values[key]
        missing.add(key)
        return match.group(0)

    return PLACEHOLDER_RE.sub(replace, text)


def substitute_entry(entry, values, missing):
    entry.patterns = [(kind, substitute(pattern, values, missing))
                      for kind, pattern in entry.patterns]
    entry.command = substitute(entry.command, values, missing)
    entry.body = substitute(entry.body, values, missing)


def load_entries(kinds, warnings, values=None, missing=None):
    entries = {kind: [] for kind in kinds}
    for kind in kinds:
        folder, mask = ROOTS[kind]
        base = REPO / folder
        if not base.is_dir():
            warnings.append("нет каталога %s — пропускаю" % base)
            continue
        for path in sorted(base.glob(mask)):
            entry = parse_entry(path, kind, warnings)
            if values is not None:
                substitute_entry(entry, values, missing)
            if kind == "triggers" and not entry.patterns:
                warnings.append("%s: у триггера нет паттернов" % path.relative_to(REPO))
            if kind == "aliases" and not entry.patterns:
                warnings.append("%s: у алиаса нет паттерна" % path.relative_to(REPO))
            unknown = [flag for flag in entry.flags if flag != "stay-open"
                       and flag not in FLAG_ATTRS]
            if unknown:
                warnings.append("%s: неизвестные флаги: %s" %
                                (path.relative_to(REPO), ", ".join(unknown)))
            entries[kind].append(entry)
    return entries


def build_tree(entries):
    root = Group("")
    seen = set()
    for entry in entries:
        node = root
        for part in entry.group:
            if part == "":
                continue
            node = node.children.setdefault(part, Group(part))
        key = (entry.name, tuple(entry.group))
        if key in seen:
            raise SystemExit("дубль %s «%s» в группе %s" %
                             (entry.kind, entry.name, "/".join(entry.group) or "(root)"))
        seen.add(key)
        node.items.append(entry)
    return root


def esc(text):
    return html.escape(text or "", quote=False)


def render_list(tag, values, indent):
    if not values:
        return "%s<%s />" % (indent, tag)
    lines = ["%s<%s>" % (indent, tag)]
    lines += ["%s  <%s>%s</%s>" % (indent, item_tag, esc(value), item_tag)
              for item_tag, value in values]
    lines.append("%s</%s>" % (indent, tag))
    return "\n".join(lines)


def trigger_attrs(entry, is_group):
    flags = dict.fromkeys(FLAG_ATTRS.values(), "no")
    for flag in entry.flags:
        if flag in FLAG_ATTRS:
            flags[FLAG_ATTRS[flag]] = "yes"
    parts = [
        'isActive="%s"' % ("yes" if entry.active else "no"),
        'isFolder="%s"' % ("yes" if is_group else "no"),
        'isTempTrigger="no"',
    ]
    parts += ['%s="%s"' % (name, value) for name, value in flags.items()]
    return " ".join(parts)


def render_trigger(entry, indent, is_group=False):
    stay_open = "1" if "stay-open" in entry.flags else "0"
    patterns = [] if is_group else [("string", pattern) for _, pattern in entry.patterns]
    kinds = [] if is_group else [("integer", str(kind)) for kind, _ in entry.patterns]
    body = [
        '%s<Trigger %s>' % (indent, trigger_attrs(entry, is_group)),
        "%s  <name>%s</name>" % (indent, esc(entry.name)),
        "%s  <script>%s</script>" % (indent, esc("" if is_group else entry.body)),
        "%s  <triggerType>0</triggerType>" % indent,
        "%s  <conditonLineDelta>0</conditonLineDelta>" % indent,
        "%s  <mStayOpen>%s</mStayOpen>" % (indent, "0" if is_group else stay_open),
        "%s  <mCommand>%s</mCommand>" % (indent, esc("" if is_group else entry.command)),
        "%s  <packageName />" % indent,
        "%s  <mFgColor>#ff0000</mFgColor>" % indent,
        "%s  <mBgColor>#ffff00</mBgColor>" % indent,
        "%s  <mSoundFile />" % indent,
        "%s  <colorTriggerFgColor>#000000</colorTriggerFgColor>" % indent,
        "%s  <colorTriggerBgColor>#000000</colorTriggerBgColor>" % indent,
        render_list("regexCodeList", patterns, indent + "  "),
        render_list("regexCodePropertyList", kinds, indent + "  "),
        "%s</Trigger>" % indent,
    ]
    return "\n".join(body)


def render_alias(entry, indent, is_group=False):
    pattern = "" if is_group or not entry.patterns else entry.patterns[0][1]
    body = [
        '%s<Alias isActive="%s" isFolder="%s">' %
        (indent, "yes" if entry.active else "no", "yes" if is_group else "no"),
        "%s  <name>%s</name>" % (indent, esc(entry.name)),
        "%s  <script>%s</script>" % (indent, esc("" if is_group else entry.body)),
        "%s  <command>%s</command>" % (indent, esc("" if is_group else entry.command)),
        "%s  <packageName />" % indent,
        "%s  <regex>%s</regex>" % (indent, esc(pattern)),
        "%s</Alias>" % indent,
    ]
    return "\n".join(body)


def render_script(entry, indent, is_group=False):
    body = [
        '%s<Script isActive="%s" isFolder="%s">' %
        (indent, "yes" if entry.active else "no", "yes" if is_group else "no"),
        "%s  <name>%s</name>" % (indent, esc(entry.name)),
        "%s  <script>%s</script>" % (indent, esc("" if is_group else entry.body)),
        "%s  <packageName />" % indent,
        "%s  <eventHandlerList />" % indent,
        "%s</Script>" % indent,
    ]
    return "\n".join(body)


RENDERERS = {
    "triggers": (render_trigger, "TriggerGroup"),
    "aliases": (render_alias, "AliasGroup"),
    "scripts": (render_script, "ScriptGroup"),
}


def render_group_header(kind, name, indent):
    if kind == "triggers":
        attrs = trigger_attrs(Entry(kind, Path(name)), is_group=True)
        return "\n".join([
            "%s<TriggerGroup %s>" % (indent, attrs),
            "%s  <name>%s</name>" % (indent, esc(name)),
            "%s  <script></script>" % indent,
            "%s  <triggerType>0</triggerType>" % indent,
            "%s  <conditonLineDelta>0</conditonLineDelta>" % indent,
            "%s  <mStayOpen>0</mStayOpen>" % indent,
            "%s  <mCommand></mCommand>" % indent,
            "%s  <packageName />" % indent,
            "%s  <mFgColor>#ff0000</mFgColor>" % indent,
            "%s  <mBgColor>#ffff00</mBgColor>" % indent,
            "%s  <mSoundFile />" % indent,
            "%s  <colorTriggerFgColor>#000000</colorTriggerFgColor>" % indent,
            "%s  <colorTriggerBgColor>#000000</colorTriggerBgColor>" % indent,
            "%s  <regexCodeList />" % indent,
            "%s  <regexCodePropertyList />" % indent,
        ])
    if kind == "aliases":
        return "\n".join([
            '%s<AliasGroup isActive="yes" isFolder="yes">' % indent,
            "%s  <name>%s</name>" % (indent, esc(name)),
            "%s  <script></script>" % indent,
            "%s  <command></command>" % indent,
            "%s  <packageName />" % indent,
            "%s  <regex></regex>" % indent,
        ])
    return "\n".join([
        '%s<ScriptGroup isActive="yes" isFolder="yes">' % indent,
        "%s  <name>%s</name>" % (indent, esc(name)),
        "%s  <script></script>" % indent,
        "%s  <packageName />" % indent,
        "%s  <eventHandlerList />" % indent,
    ])


def render_group(node, kind, indent):
    renderer, group_tag = RENDERERS[kind]
    chunks = []
    items = sorted(node.items, key=lambda item: (
        0 if kind == "scripts" and not item.group and item.name == FIRST else 1,
        item.order, item.name))
    for item in items:
        chunks.append(renderer(item, indent))
    for name in sorted(node.children, key=lambda key: (node.children[key].min_order(), key)):
        chunks.append(render_group_header(kind, name, indent))
        chunks.append(render_group(node.children[name], kind, indent + "  "))
        chunks.append("%s</%s>" % (indent, group_tag))
    return "\n".join(chunk for chunk in chunks if chunk)


def package_xml(trees, kinds, with_vars=False):
    tags = {"triggers": "TriggerPackage", "aliases": "AliasPackage", "scripts": "ScriptPackage"}
    chunks = [
        '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE MudletPackage>\n',
        '<MudletPackage version="1.001">\n',
    ]
    for kind in kinds:
        chunks.append("  <%s>\n" % tags[kind])
        body = render_group(trees[kind], kind, "    ")
        if body:
            chunks.append(body + "\n")
        chunks.append("  </%s>\n" % tags[kind])
    if with_vars:
        chunks.append(VARS_BOOTSTRAP)
    chunks.append("</MudletPackage>\n")
    return "".join(chunks)


def git_version():
    try:
        result = subprocess.run(
            ["git", "-C", str(REPO), "describe", "--tags", "--always", "--dirty"],
            capture_output=True, text=True, check=False)
        return result.stdout.strip() or "0.0.0"
    except OSError:
        return "0.0.0"


def config_lua(warnings):
    version = git_version()
    if version == "0.0.0":
        warnings.append("версия пакета не определена (git describe) — пишу 0.0.0")
    created = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S+0000")
    return (
        "mpackage = [[%s]]\n" % PACKAGE +
        "author = [[mudlet-scripts]]\n"
        "title = [[%s]]\n" % TITLE +
        "description = [[%s]]\n" % DESCRIPTION +
        "version = [[%s]]\n" % version +
        "created = [[%s]]\n" % created
    )


def main(argv=None):
    parser = argparse.ArgumentParser(description="Собрать Mudlet-пакет из каталогов репозитория")
    parser.add_argument("--package", default="sow", choices=sorted(PACKAGES),
                        help="какой пакет собирать: sow (профиль), sowbot (бот) или sowui (UI)")
    parser.add_argument("--out", default=str(BUILD), help="каталог сборки (по умолчанию build/)")
    parser.add_argument("--kinds", default=None,
                        help="что включать в пакет (по умолчанию все типы пакета)")
    parser.add_argument("--dry-run", action="store_true", help="только разбор и проверки")
    parser.add_argument("--xml-only", action="store_true", help="без zip: только xml + config.lua")
    parser.add_argument("--with-vars", action="store_true",
                        help="включить бутстрап таблицы sowvar (только для пакета sow)")
    parser.add_argument("--env", default=str(REPO / ".env"),
                        help="файл секретов (.env; значения подставляются в пакет)")
    args = parser.parse_args(argv)
    set_package(args.package)
    if args.with_vars and PACKAGE != "sow":
        raise SystemExit("--with-vars есть только у пакета sow: таблица sowvar — его данные")

    kinds = [kind.strip() for kind in (args.kinds or ",".join(ROOTS)).split(",") if kind.strip()]
    unknown = [kind for kind in kinds if kind not in KINDS]
    if unknown:
        raise SystemExit("неизвестные типы: %s (есть: %s)" %
                         (", ".join(unknown), ", ".join(KINDS)))

    warnings = []
    env_path = Path(args.env).expanduser()
    env = read_env(env_path)
    missing = set()
    entries = load_entries(kinds, warnings, substitutions(env), missing)
    if missing:
        if not env:
            raise SystemExit("нет %s — скопируйте .env.example в .env и заполните: "
                             "секреты и имена персонажей подставляются при сборке" % env_path)
        raise SystemExit("в %s нет значений для: %s — пакет не собран (плейсхолдеры "
                         "попали бы в клиент)" %
                         (env_path.name, ", ".join(sorted(missing))))
    trees = {kind: build_tree(entries[kind]) for kind in kinds}
    xml = package_xml(trees, kinds, with_vars=args.with_vars)

    print("элементов: " + ", ".join("%s: %d" % (kind, len(entries[kind])) for kind in kinds))
    if args.with_vars:
        print("включён бутстрап таблицы sowvar (для профиля без неё)")
    if args.dry_run:
        for warning in warnings:
            print("предупреждение: " + warning)
        print("XML: %d байт; сборка не выполнялась (--dry-run)" % len(xml.encode("utf-8")))
        return 0

    stem = PACKAGE + ("-vars" if args.with_vars else "")
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    xml_path = out / (stem + ".xml")
    xml_path.write_text(xml, encoding="utf-8")
    config_path = out / (stem + ".config.lua")
    config_path.write_text(config_lua(warnings), encoding="utf-8")
    print("xml: %s (%d байт)" % (xml_path.relative_to(REPO), len(xml.encode("utf-8"))))

    if not args.xml_only:
        package_path = out / (stem + ".mpackage")
        with zipfile.ZipFile(package_path, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.write(config_path, "config.lua")
            archive.write(xml_path, PACKAGE + ".xml")
        print("пакет: %s (%d байт)" %
              (package_path.relative_to(REPO), package_path.stat().st_size))

    for warning in warnings:
        print("предупреждение: " + warning)
    return 0


if __name__ == "__main__":
    sys.exit(main())
