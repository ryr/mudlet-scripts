#!/usr/bin/env python3
"""Импорт маршрутов бота: <профиль>/bot/zones/*.lua -> <repo>/bot/zones.

Обратная сторона sync_zones.py: маршрут записывается ботом прямо в каталог профиля
(`Bot.zone_path`, т. е. `<профиль>/bot/zones/<зона>.lua`), а источник истины —
репозиторий. Скрипт забирает записанное в игре обратно:

    - файла в репозитории нет            — копирует;
    - содержимое совпадает               — пропускает (дату файла не трогает);
    - в профиле свежее (записано в игре) — копирует, старый файл репозитория уходит
                                           в bot/zones/backup/<имя>.<дата>.bak;
    - в репозитории свежее               — пропускает, чтобы не затереть правку
                                           (`--force` перезаписывает);
    - дата та же, содержимое разное      — конфликт: пропускает и просит --force.

Копия сохраняет дату файла профиля (shutil.copy2), поэтому следующий
`make sync-zones` не считает файл репозитория устаревшим. Файлы зон, которых в
профиле нет, не удаляются и не переименовываются — только перечисляются.

Примеры:
    python3 bot/tools/import_zones.py --dry-run
    python3 bot/tools/import_zones.py
    python3 bot/tools/import_zones.py --profile sowmud.ru
    python3 bot/tools/import_zones.py --force
"""
import argparse
import filecmp
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mudlet_mcp import DEFAULT_DISCOVERY  # noqa: E402
from sync_zones import ZONES, backup_name, format_time, resolve_zone_home  # noqa: E402

BACKUP = os.path.join(ZONES, "backup")


def zone_kind(name):
    return "триггеры" if name.endswith(".trigger.lua") else "зона"


def profile_zones(source_dir):
    """Имена *.lua из <профиль>/bot/zones (верхний уровень; backup/ не читается)."""
    if not os.path.isdir(source_dir):
        return []
    return sorted(
        name for name in os.listdir(source_dir)
        if name.endswith(".lua") and os.path.isfile(os.path.join(source_dir, name))
    )


def zone_plan(source_dir, force):
    """План импорта: (действие, имя, mtime профиля, mtime репозитория)."""
    plan = []
    for name in profile_zones(source_dir):
        src = os.path.join(source_dir, name)
        dst = os.path.join(ZONES, name)
        src_mtime = os.path.getmtime(src)
        if not os.path.exists(dst):
            plan.append(("copy", name, src_mtime, None))
            continue
        dst_mtime = os.path.getmtime(dst)
        if filecmp.cmp(src, dst, shallow=False):
            plan.append(("same", name, src_mtime, dst_mtime))
        elif src_mtime > dst_mtime:
            plan.append(("update", name, src_mtime, dst_mtime))
        elif dst_mtime > src_mtime:
            plan.append((("update" if force else "newer"), name, src_mtime, dst_mtime))
        else:
            plan.append((("update" if force else "conflict"), name, src_mtime, dst_mtime))
    return plan


def repo_only(source_dir):
    """Зоны, которые есть в репозитории, но которых нет в профиле (не трогаем)."""
    if not os.path.isdir(ZONES):
        return []
    return sorted(
        name for name in os.listdir(ZONES)
        if name.endswith(".lua")
        and os.path.isfile(os.path.join(ZONES, name))
        and not os.path.exists(os.path.join(source_dir, name))
    )


def print_zone_plan(source_dir, plan):
    print("  зоны    <- %s" % source_dir)
    if not plan:
        print("    в профиле нет .lua-файлов — нечего импортировать")
        return
    for action, name, src_mtime, dst_mtime in plan:
        kind = zone_kind(name)
        if action == "copy":
            print("    %-8s %-24s создать (%s)" % (kind, name, format_time(src_mtime)))
        elif action == "update":
            print("    %-8s %-24s импортировать (%s), старый -> backup/%s"
                  % (kind, name, format_time(src_mtime), backup_name(name, dst_mtime)))
        elif action == "same":
            print("    %-8s %-24s пропустить (то же содержимое)" % (kind, name))
        elif action == "newer":
            print("    %-8s %-24s пропустить (в репозитории не старее: %s)"
                  % (kind, name, format_time(dst_mtime)))
        else:
            print("    %-8s %-24s конфликт: дата та же, содержимое разное — нужен --force"
                  % (kind, name))


def print_tail(source_dir):
    extra = repo_only(source_dir)
    if extra:
        print("  в репозитории есть, в профиле нет (не тронуты): %s" % ", ".join(extra))


def print_summary(plan):
    counts = {"copy": 0, "update": 0, "same": 0, "newer": 0, "conflict": 0}
    for action, _, _, _ in plan:
        counts[action] = counts.get(action, 0) + 1
    print("Итог: новых %d, обновлено %d, пропущено %d."
          % (counts["copy"], counts["update"], counts["same"] + counts["newer"]))
    if counts["conflict"]:
        print("Конфликтов %d: содержимое разное при одинаковой дате — правьте руками "
              "или повторите с --force." % counts["conflict"])


def apply_zone_plan(source_dir, plan):
    """Копирует файлы профиля в репозиторий, заменяемые версии — в bot/zones/backup."""
    for action, name, src_mtime, dst_mtime in plan:
        src = os.path.join(source_dir, name)
        dst = os.path.join(ZONES, name)
        kind = zone_kind(name)
        if action == "copy":
            shutil.copy2(src, dst)
            print("  %-8s %-24s импортирована (%s)" % (kind, name, format_time(src_mtime)))
        elif action == "update":
            os.makedirs(BACKUP, exist_ok=True)
            backup = os.path.join(BACKUP, backup_name(name, dst_mtime))
            shutil.copy2(dst, backup)
            shutil.copy2(src, dst)
            print("  %-8s %-24s обновлена, старый -> backup/%s"
                  % (kind, name, os.path.basename(backup)))
        elif action == "same":
            print("  %-8s %-24s пропущена (то же содержимое)" % (kind, name))
        elif action == "newer":
            print("  %-8s %-24s пропущена (в репозитории не старее: %s)"
                  % (kind, name, format_time(dst_mtime)))
        else:
            print("  %-8s %-24s пропущена: конфликт дат, нужен --force" % (kind, name))


def import_zones(profile, discovery, dry_run, force):
    """Забирает зоны из <профиль>/bot/zones в bot/zones; свежие правки репозитория
    не трогает, заменяемые версии бэкапит в bot/zones/backup."""
    home = resolve_zone_home(profile, discovery, strict=False)
    if not home:
        raise SystemExit("не смог определить каталог профиля: укажите --profile "
                         "или откройте профиль в Mudlet")
    source_dir = os.path.join(home, "bot", "zones")
    if not os.path.isdir(source_dir):
        if dry_run:
            print("  зоны    : в профиле нет каталога %s" % source_dir)
            return
        raise SystemExit("в профиле нет каталога зон: %s" % source_dir)
    plan = zone_plan(source_dir, force)
    if dry_run:
        print("План: импортировать зоны бота из профиля")
        print_zone_plan(source_dir, plan)
        print_tail(source_dir)
        return
    print("Зоны <- %s" % source_dir)
    apply_zone_plan(source_dir, plan)
    print_summary(plan)
    print_tail(source_dir)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Импорт зон бота из профиля в репозиторий")
    parser.add_argument("--profile", help="имя профиля (по умолчанию активный)")
    parser.add_argument("--discovery", default=DEFAULT_DISCOVERY)
    parser.add_argument("--dry-run", action="store_true", help="только показать план")
    parser.add_argument("--force", action="store_true",
                        help="импортировать, даже если файл в репозитории свежее")
    args = parser.parse_args(argv)
    import_zones(args.profile, args.discovery, dry_run=args.dry_run, force=args.force)
    return 0


if __name__ == "__main__":
    sys.exit(main())
