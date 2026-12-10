#!/usr/bin/env bash
# Настройка веб-части на сервере MisBlocks:
#   - выключает предустановленный провайдером стек Django (nginx + uwsgi + mysql);
#   - ставит Caddy;
#   - настраивает HTTPS для misblocks.ru с проксированием на 127.0.0.1:3000.
#
# Запуск НА СЕРВЕРЕ от root:
#   bash /root/bootstrap-web.sh

set -euo pipefail

DOMAIN="${DOMAIN:-misblocks.ru}"

echo "==> Отключаем предустановленный стек (данные не удаляются)"
for svc in uwsgi nginx mysql; do
	systemctl disable --now "$svc" 2>/dev/null || true
done
# uwsgi в образе F3 запускается как SysV-сервис — гасим и процессы.
pkill -f 'uwsgi' 2>/dev/null || true
sleep 1

echo "==> Ставим Caddy"
export DEBIAN_FRONTEND=noninteractive
apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl
# --batch --yes: без tty (скрипт приходит по ssh на stdin) gpg иначе
# пытается открыть /dev/tty и падает на вопросе «перезаписать файл?».
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
	| gpg --batch --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
	> /etc/apt/sources.list.d/caddy-stable.list
apt-get update
apt-get install -y caddy

echo "==> Конфиг Caddy"
# Логи пишем в journald (journalctl -u caddy), отдельный файл не нужен:
# в юните Debian у caddy нет прав на /var/log/caddy.
cat > /etc/caddy/Caddyfile <<EOF
${DOMAIN}, www.${DOMAIN} {
	encode zstd gzip
	reverse_proxy 127.0.0.1:3000

	header {
		X-Content-Type-Options nosniff
		Referrer-Policy strict-origin-when-cross-origin
		-Server
	}
}
EOF

caddy validate --config /etc/caddy/Caddyfile
systemctl enable caddy
systemctl restart caddy
sleep 2
systemctl --no-pager status caddy | head -12 || true
if ! systemctl is-active --quiet caddy; then
	echo "!!! Caddy не запустился. Логи:" >&2
	journalctl -u caddy -n 40 --no-pager >&2
	exit 1
fi

echo "==> Порты"
ss -ltnp

echo "==> Готово. Проверка снаружи: https://${DOMAIN}"
