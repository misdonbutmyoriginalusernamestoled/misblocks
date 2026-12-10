#!/usr/bin/env bash
# Деплой MisBlocks API на VPS через rsync + перезапуск сервиса.
#
# Использование:
#   ./deploy/deploy.sh misblocks.ru
#   ./deploy/deploy.sh 203.0.113.10
#
# Что нужно заранее:
#   - на сервере создан пользователь misblocks и каталог /home/misblocks/app;
#   - настроен вход по SSH-ключу (без пароля);
#   - установлены Caddy и systemd-юнит misblocks-api (см. docs/deploy.md).

set -euo pipefail

TARGET="${1:-}"
if [ -z "$TARGET" ]; then
	echo "Использование: $0 <user@host>" >&2
	echo "Пример:       $0 misblocks@misblocks.ru" >&2
	exit 1
fi

# Локальная папка с кодом бэкенда. Поправьте, если сервер живёт в другом месте.
SRC="${SRC:-server/}"
REMOTE_DIR="${REMOTE_DIR:-/home/misblocks/app}"
SERVICE="${SERVICE:-misblocks-api}"

echo "==> Синхронизация $SRC -> $TARGET:$REMOTE_DIR"
rsync -az --delete \
	--exclude '.env' \
	--exclude 'node_modules/' \
	--exclude '.venv/' \
	--exclude '__pycache__/' \
	--exclude '*.log' \
	"$SRC" "$TARGET:$REMOTE_DIR/"

echo "==> Установка зависимостей и перезапуск"
ssh "$TARGET" bash -s <<EOF
set -euo pipefail
cd "$REMOTE_DIR"

if [ -f package.json ]; then
	npm ci --omit=dev
elif [ -f requirements.txt ]; then
	python3 -m venv .venv 2>/dev/null || true
	.venv/bin/pip install -q -r requirements.txt
fi

sudo systemctl restart "$SERVICE"
sleep 1
sudo systemctl is-active --quiet "$SERVICE"
EOF

echo "==> Готово. Проверка:"
echo "    curl -I https://misblocks.ru"
