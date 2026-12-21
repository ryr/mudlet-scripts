#!/usr/bin/env python3
"""Установка/удаление Mudlet-пакета через Mudlet MCP.

Пакеты собираются в build/ (tools/build_package.py):
    sow     — профиль (scripts/, triggers/, aliases/), цель `make package`
    sowbot  — бот (bot/), цель `make package-bot`

Примеры:
    python3 tools/install_package.py                    # build/sow.mpackage
    python3 tools/install_package.py --package sowbot    # пакет бота
    python3 tools/install_package.py --package sowui     # пакет правой колонки UI
    python3 tools/install_package.py --package sowbot --uninstall
    python3 tools/install_package.py --dry-run           # только проверить сборку
    python3 tools/install_package.py --profile sowmud.ru
"""

import argparse
import re
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
BUILD = REPO / "build"
PACKAGE = "sow"      # переопределяется --package
ROOT_VAR = "sowvar"  # сохранённая таблица данных профиля (пакет sow)

sys.path.insert(0, str(REPO / "bot" / "tools"))
from mudlet_mcp import call_lua  # noqa: E402


def lua_path(path):
    return str(path).replace("\\", "/").replace("]]", "] ]")


def stored_root(profile, name=ROOT_VAR):
    """Есть ли в профиле сохранённая переменная `name`: True / False / None.

    Mudlet пишет в профиль только переменные из своей модели (VarUnit), поэтому
    наличие корня — единственный способ понять, будут ли сохраняться его поля.
    Смотрим самый свежий XML профиля: его и загрузит клиент при старте
    (Host::loadProfileSave сортирует файлы по времени).

    Берутся только прямые дети `<VariablePackage>`: вложенная таблица с тем же
    именем корнем не является. Если проверить не удалось — None (вызывающий
    выбирает безопасный вариант, без бутстрапа).
    """
    try:
        text, payload = call_lua("return getMudletHomeDir()", profile)
    except SystemExit:
        return None
    if "error" in payload:
        return None
    home = Path(text.strip()) if text.strip() else None
    if home is None:
        return None
    current = home / "current"
    files = sorted(current.glob("*.xml"), key=lambda path: path.stat().st_mtime) if current.is_dir() else []
    if not files:
        return None
    xml = files[-1].read_text(encoding="utf-8", errors="replace")
    start = xml.find("<VariablePackage>")
    if start < 0:
        return False

    depth, roots = 0, []
    for match in re.finditer(r"<(/?)(VariableGroup|Variable)(\s*/?)>|<name>(.*?)</name>", xml[start:]):
        closing, tag, selfclose, var_name = match.groups()
        if var_name is not None:
            if depth == 1:
                roots.append(var_name)
            continue
        if selfclose:
            continue
        depth += -1 if closing else 1
    return name in roots


def pick_package(plain, profile):
    """Вариант пакета: с бутстрапом `sowvar`, если корня в профиле ещё нет.

    Импорт переменной присваивает значение (LuaInterface::setValue), то есть
    поверх живых данных пустую таблицу ставить нельзя — поэтому вариант
    `*-vars.mpackage` идёт только в профиль, где корня нет.
    """
    vars_package = plain.with_name(plain.stem + "-vars" + plain.suffix)
    present = stored_root(profile)
    if present is True:
        print("таблица %s в профиле есть — обычный пакет" % ROOT_VAR)
        return plain
    if present is False:
        if vars_package.is_file():
            print("таблицы %s в профиле нет — ставлю вариант с бутстрапом: %s"
                  % (ROOT_VAR, vars_package.name))
            return vars_package
        print("предупреждение: таблицы %s в профиле нет, а %s не собран — "
              "поля %s.* не будут сохраняться (соберите `make package-vars`)"
              % (ROOT_VAR, vars_package.name, ROOT_VAR))
        return plain
    print("наличие таблицы %s проверить не удалось (клиент недоступен?) — обычный пакет" % ROOT_VAR)
    return plain


def main(argv=None):
    global PACKAGE

    parser = argparse.ArgumentParser(description="Установить/удалить Mudlet-пакет в профиле")
    parser.add_argument("--profile", help="имя профиля (по умолчанию активный)")
    parser.add_argument("--package", default="sow", help="имя пакета: sow | sowbot | sowui")
    parser.add_argument("--file", help="путь к .mpackage (по умолчанию build/<пакет>.mpackage)")
    parser.add_argument("--uninstall", action="store_true", help="удалить пакет из профиля")
    parser.add_argument("--dry-run", action="store_true", help="ничего не делать в клиенте")
    args = parser.parse_args(argv)

    PACKAGE = args.package

    if args.uninstall:
        code = ('local ok, msg = uninstallPackage([[%s]])\n'
                'print("uninstallPackage: " .. tostring(ok) .. " " .. tostring(msg))' % PACKAGE)
        if args.dry_run:
            print("[dry] uninstallPackage(%s)" % PACKAGE)
            return 0
        text, payload = call_lua(code, args.profile)
        print(text)
        return 0 if "error" not in payload else 1

    if args.file:
        package = Path(args.file).expanduser().resolve()
    else:
        package = BUILD / (PACKAGE + ".mpackage")
        if PACKAGE == "sow":
            package = pick_package(package, args.profile)
    if not package.is_file():
        raise SystemExit("нет файла %s — сначала `make package` (sow), `make package-bot` "
                         "(sowbot) или `make package-ui` (sowui)" % package)
    print("пакет: %s (%d байт)" % (package, package.stat().st_size))

    code = ('local ok, msg = installPackage([[%s]])\n'
            'print("installPackage: " .. tostring(ok) .. " " .. tostring(msg))\n'
            'local info = getPackageInfo and getPackageInfo([[%s]])\n'
            'if info then\n'
            '  for _, key in ipairs({"mpackage", "version", "author", "title"}) do\n'
            '    if info[key] then print(key .. ": " .. tostring(info[key])) end\n'
            '  end\n'
            'end' % (lua_path(package), PACKAGE))
    if args.dry_run:
        print("[dry] installPackage(%s)" % package)
        return 0

    # переустановка: Mudlet откажется ставить пакет поверх такого же
    probe, _ = call_lua('print(type(getPackageInfo) == "function" and '
                        'getPackageInfo([[%s]]) and "installed" or "absent")' % PACKAGE,
                        args.profile)
    if "installed" in probe:
        print("пакет %s уже установлен — удаляю перед переустановкой" % PACKAGE)
        text, payload = call_lua(
            'local ok, msg = uninstallPackage([[%s]])\n'
            'print("uninstallPackage: " .. tostring(ok) .. " " .. tostring(msg))' % PACKAGE,
            args.profile)
        print(text)
        if "error" in payload:
            return 1
        time.sleep(1)

    text, payload = call_lua(code, args.profile)
    print(text)
    return 0 if "error" not in payload else 1


if __name__ == "__main__":
    sys.exit(main())
