#!/usr/bin/env python3
"""Синхронизация маршрутов бота: <repo>/bot/zones/*.lua -> <профиль>/bot/zones.

Сам бот ставится пакетом `sowbot` (`make package-bot` + `make install-package`),
а зоны — данные профиля, к коду они не относятся. Поэтому их копирует этот скрипт:

    - если цели нет или файл репозитория свежее — копирует;
    - старый файл профиля бэкапит в bot/zones/backup/<имя>.<дата>.bak;
    - если файл в профиле свежее (перезаписан в игре) — не трогает.

Примеры:
    python3 bot/tools/sync_zones.py --dry-run
    python3 bot/tools/sync_zones.py
    python3 bot/tools/sync_zones.py --profile sowmud.ru
"""
import argparse
import os
import shutil
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mudlet_mcp import DEFAULT_DISCOVERY, call_lua  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ZONES = os.path.join(REPO, "zones")


def zone_home(profile, discovery):
    """Каталог профиля по версии самого Mudlet (getMudletHomeDir) — тот же, что у бота."""
    text, payload = call_lua("return getMudletHomeDir()", profile, discovery)
    if "error" in payload:
        raise SystemExit("не смог определить каталог профиля: %s" % text)
    path = text.strip()
    if not path:
        raise SystemExit("Mudlet вернул пустой getMudletHomeDir()")
    return path


def fallback_home(profile):
    """Запасной путь для --dry-run без запущенного Mudlet: ~/.config/mudlet/profiles/<профиль>."""
    if not profile:
        return None
    candidate = os.path.join(os.path.expanduser("~/.config/mudlet/profiles"), profile)
    return candidate if os.path.isdir(candidate) else None


def resolve_zone_home(profile, discovery, strict):
    try:
        return zone_home(profile, discovery)
    except SystemExit:
        if strict:
            raise
    return fallback_home(profile)


def local_zones():
    """Имена *.lua из репозитория bot/zones (маршруты и companion-триггеры)."""
    if not os.path.isdir(ZONES):
        return []
    return sorted(
        name for name in os.listdir(ZONES)
        if name.endswith(".lua") and os.path.isfile(os.path.join(ZONES, name))
    )


def zone_plan(target_dir):
    """План синхронизации: (действие, имя, mtime источника, mtime цели)."""
    plan = []
    for name in local_zones():
        src_mtime = os.path.getmtime(os.path.join(ZONES, name))
        dst = os.path.join(target_dir, name)
        if not os.path.exists(dst):
            plan.append(("copy", name, src_mtime, None))
        else:
            dst_mtime = os.path.getmtime(dst)
            action = "update" if src_mtime > dst_mtime else "skip"
            plan.append((action, name, src_mtime, dst_mtime))
    return plan


def format_time(timestamp):
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(timestamp))


def backup_name(name, timestamp):
    stamp = time.strftime("%Y-%m-%d-%H-%M-%S", time.localtime(timestamp))
    return "%s.%s.bak" % (name, stamp)


def print_zone_plan(target_dir):
    print("  зоны    -> %s" % target_dir)
    plan = zone_plan(target_dir)
    if not plan:
        print("    в bot/zones/ нет .lua-файлов — нечего ставить")
        return
    for action, name, src_mtime, dst_mtime in plan:
        kind = "триггеры" if name.endswith(".trigger.lua") else "зона"
        if action == "copy":
            print("    %-8s %-24s создать (%s)" % (kind, name, format_time(src_mtime)))
        elif action == "update":
            print("    %-8s %-24s обновить (%s), старый -> backup/%s"
                  % (kind, name, format_time(src_mtime), backup_name(name, dst_mtime)))
        else:
            print("    %-8s %-24s пропустить (в профиле не старее: %s)"
                  % (kind, name, format_time(dst_mtime)))


def apply_zone_plan(target_dir, plan):
    """Копирует свежие зоны, старые файлы профиля бэкапит в backup/<имя>.<дата>.bak."""
    backup_dir = os.path.join(target_dir, "backup")
    for action, name, src_mtime, dst_mtime in plan:
        src = os.path.join(ZONES, name)
        dst = os.path.join(target_dir, name)
        kind = "триггеры" if name.endswith(".trigger.lua") else "зона"
        if action == "copy":
            shutil.copy2(src, dst)
            print("  %-8s %-24s создана (%s)" % (kind, name, format_time(src_mtime)))
        elif action == "update":
            os.makedirs(backup_dir, exist_ok=True)
            backup = os.path.join(backup_dir, backup_name(name, dst_mtime))
            shutil.copy2(dst, backup)
            shutil.copy2(src, dst)
            print("  %-8s %-24s обновлена, старый -> backup/%s"
                  % (kind, name, os.path.basename(backup)))
        else:
            print("  %-8s %-24s пропущена (в профиле не старее: %s)"
                  % (kind, name, format_time(dst_mtime)))


def sync_zones(profile, discovery, dry_run):
    """Ставит свежие зоны из repo bot/zones в <профиль>/bot/zones; старые бэкапит."""
    home = resolve_zone_home(profile, discovery, strict=not dry_run)
    if not home:
        if dry_run:
            print("  зоны    : каталог профиля не определён (Mudlet не запущен?)")
            return
        raise SystemExit("не смог определить каталог профиля для зон")
    target = os.path.join(home, "bot", "zones")
    if dry_run:
        print("План: синхронизировать зоны бота")
        print_zone_plan(target)
        return
    os.makedirs(target, exist_ok=True)
    print("Зоны -> %s" % target)
    apply_zone_plan(target, zone_plan(target))


def main(argv=None):
    parser = argparse.ArgumentParser(description="Синхронизация зон бота в профиль")
    parser.add_argument("--profile", help="имя профиля (по умолчанию активный)")
    parser.add_argument("--discovery", default=DEFAULT_DISCOVERY)
    parser.add_argument("--dry-run", action="store_true", help="только показать план")
    args = parser.parse_args(argv)
    sync_zones(args.profile, args.discovery, dry_run=args.dry_run)
    return 0


if __name__ == "__main__":
    sys.exit(main())
