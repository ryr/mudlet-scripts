# Makefile — mudlet-scripts
# Обёртки над инструментами репозитория (python3 tools/*, python3 bot/tools/*):
# установка двух Mudlet-пакетов, синхронизация зон и проверки без клиента.

# Установка (нужен открытый профиль Mudlet с AI-доступом/MCP + заполненный .env):
#   make install                   # оба пакета и зоны — в активный профиль
#   make install PROFILE=sowmud.ru # в конкретный профиль
#   make install-package           # только пакет sow (scripts/, triggers/, aliases/)
#   make install-bot               # только пакет sowbot (bot/) + зоны bot/zones/
#   make sync-zones                # только маршруты зон в профиль
#   make import-zones              # зоны, записанные в игре: профиль -> bot/zones/
#   make uninstall-package         # снять пакет sow
#   make uninstall-bot             # снять пакет sowbot
#   make dry-run                   # план: что будет собрано, синхронизировано и импортировано
#
# Сборка (без Mudlet):
#   make package                   # build/sow.mpackage
#   make package-vars              # он же + бутстрап таблицы sowvar (профиль без неё)
#   make package-bot               # build/sowbot.mpackage
#
# Проверка:
#   make test                      # стенды botHarness / reconnectHarness / rebindHarness
#   make check                     # test + сборка всех вариантов пакетов в --dry-run
#   make lua CMD='print(getProfileName())'   # Lua в живом профиле (MCP)
#   make list                      # что входит в пакеты
#   make zones                     # список зон в bot/zones/
#
# Источник истины — файлы репозитория: scripts/, triggers/, aliases/ (пакет sow) и
# bot/ (пакет sowbot). Правки в редакторе Mudlet при следующей установке перезаписываются.

PROFILE ?=

SYNC_ZONES   := python3 bot/tools/sync_zones.py
IMPORT_ZONES := python3 bot/tools/import_zones.py
MCP          := python3 bot/tools/mudlet_mcp.py

PROFILE_ARG = $(if $(PROFILE),--profile $(PROFILE),)

.DEFAULT_GOAL := help

.PHONY: help install install-bot dry-run test check lua list zones sync-zones import-zones package package-bot package-vars install-package uninstall-package uninstall-bot

help:
	@echo "mudlet-scripts — цели:"
	@echo ""
	@echo "  Установка (профиль Mudlet открыт, AI-доступ/MCP включён, .env заполнен):"
	@echo "  make install [PROFILE=<имя>]   оба пакета и зоны (= install-bot + install-package)"
	@echo "  make install-package           пакет sow: собрать и поставить в профиль"
	@echo "  make install-bot               пакет sowbot: собрать, поставить, синхронизировать зоны"
	@echo "  make sync-zones                только маршруты bot/zones/ → профиль (по дате изменения)"
	@echo "  make import-zones              зоны, записанные в игре: профиль → bot/zones/"
	@echo "  make uninstall-package         удалить пакет sow из профиля"
	@echo "  make uninstall-bot             удалить пакет sowbot из профиля"
	@echo "  make dry-run                   план: что будет собрано, синхронизировано и импортировано"
	@echo ""
	@echo "  Сборка (Mudlet не нужен):"
	@echo "  make package                   build/sow.mpackage — scripts/, triggers/, aliases/"
	@echo "  make package-vars              то же + бутстрап таблицы sowvar (для профиля без неё)"
	@echo "  make package-bot               build/sowbot.mpackage — bot/, bot/aliases/"
	@echo ""
	@echo "  Проверка и диагностика:"
	@echo "  make test                      стенды botHarness, reconnectHarness, rebindHarness (Lua, без Mudlet)"
	@echo "  make check                     test + сборка всех вариантов пакетов в --dry-run"
	@echo "  make lua CMD='<код>'           выполнить Lua в живом профиле (MCP)"
	@echo "  make list                      что входит в пакеты (файлы и счётчики)"
	@echo "  make zones                     список зон в bot/zones/"
	@echo ""
	@echo "  make help                      эта справка"
	@echo ""
	@echo "Профиль: PROFILE=$(PROFILE) (пусто = активный; пример: PROFILE=sowmud.ru)"

install: install-bot install-package

# бот ставится пакетом; зоны (данные профиля) синхронизируются отдельно
install-bot: package-bot
	python3 tools/install_package.py --package sowbot $(PROFILE_ARG)
	$(SYNC_ZONES) $(PROFILE_ARG)

dry-run:
	python3 tools/build_package.py --dry-run
	python3 tools/build_package.py --with-vars --dry-run
	python3 tools/build_package.py --package sowbot --dry-run
	$(SYNC_ZONES) --dry-run $(PROFILE_ARG)
	$(IMPORT_ZONES) --dry-run $(PROFILE_ARG)

sync-zones:
	$(SYNC_ZONES) $(PROFILE_ARG)

# обратная сторона sync-zones: забрать записанные в игре зоны из профиля
import-zones:
	$(IMPORT_ZONES) $(PROFILE_ARG)

uninstall-bot:
	python3 tools/install_package.py --package sowbot --uninstall $(PROFILE_ARG)

test:
	lua bot/tests/botHarness.lua
	lua tests/reconnectHarness.lua
	lua tests/rebindHarness.lua

# Всё, что можно проверить без Mudlet: логика бота и шапки обоих пакетов.
check: test
	python3 tools/build_package.py --dry-run
	python3 tools/build_package.py --with-vars --dry-run
	python3 tools/build_package.py --package sowbot --dry-run

lua:
	$(MCP) $(PROFILE_ARG) $(CMD)

zones:
	@ls -1 bot/zones/

package:
	python3 tools/build_package.py

package-bot:
	python3 tools/build_package.py --package sowbot

package-vars:
	python3 tools/build_package.py --with-vars

install-package: package package-vars
	python3 tools/install_package.py $(PROFILE_ARG)

uninstall-package:
	python3 tools/install_package.py --uninstall $(PROFILE_ARG)

list:
	@echo "Бот (пакет sowbot, make install-bot):"
	@ls -1 bot/botCore.lua bot/botWalk.lua bot/botCombat.lua bot/botPanel.lua bot/mapperEchoFix.lua bot/aliases/*.lua bot/zones/*.lua
	@echo ""
	@echo "Скрипты, триггеры и алиасы (источник истины, ставятся пакетом):"
	@echo "  scripts/   $(shell find scripts -name '*.lua' | wc -l | tr -d ' ') файлов"
	@echo "  triggers/  $(shell find triggers -name '*.lua' | wc -l | tr -d ' ') файлов"
	@echo "  aliases/   $(shell find aliases -name '*.lua' | wc -l | tr -d ' ') файлов"
	@echo "  пакет:     build/sow.mpackage (make package / make install-package)"
