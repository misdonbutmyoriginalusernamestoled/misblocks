#!/usr/bin/env bash
# Первичная настройка свежего VPS MisBlocks (Ubuntu 22.04/24.04).
#
# Запускать на сервере от root:
#   scp deploy/setup-server.sh root@YOUR_SERVER_IP:/root/
#   ssh root@YOUR_SERVER_IP 'bash /root/setup-server.sh'
#
# Скрипт идемпотентен: повторный запуск ничего не ломает.
# ВАЖНО: SSH-ключ пользователя misblocks нужно добавить отдельно
# (см. вывод в конце скрипта), иначе после отключения пароля можно
# потерять доступ.

set -euo pipefail

APP_USER="${APP_USER:-misblocks}"
TIMEZONE="${TIMEZONE:-Europe/Berlin}"
SWAP_SIZE="${SWAP_SIZE:-2G}"

echo "==> Обновление системы"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y upgrade

echo "==> Базовые пакеты"
apt-get install -y \
	ufw fail2ban rsync curl git unzip htop ca-certificates \
	gnupg lsb-release unattended-upgrades apt-listchanges

echo "==> Часовой пояс: $TIMEZONE"
timedatectl set-timezone "$TIMEZONE" || true

echo "==> Пользователь $APP_USER"
if ! id "$APP_USER" >/dev/null 2>&1; then
	adduser --disabled-password --gecos "" "$APP_USER"
	usermod -aG sudo "$APP_USER"
	echo "$APP_USER ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-$APP_USER"
	chmod 440 "/etc/sudoers.d/90-$APP_USER"
fi

echo "==> Swap $SWAP_SIZE"
if ! swapon --show | grep -q '/swapfile'; then
	fallocate -l "$SWAP_SIZE" /swapfile
	chmod 600 /swapfile
	mkswap /swapfile
	swapon /swapfile
	grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
# Меньше агрессии свопа для сайта/API.
sysctl -w vm.swappiness=10 >/dev/null
grep -q '^vm.swappiness' /etc/sysctl.conf || echo 'vm.swappiness=10' >> /etc/sysctl.conf

echo "==> Фаервол"
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
ufw status verbose

echo "==> fail2ban"
systemctl enable --now fail2ban

echo "==> Автообновления безопасности"
dpkg-reconfigure -f noninteractive unattended-upgrades || true

echo "==> Каталог приложения"
install -d -o "$APP_USER" -g "$APP_USER" "/home/$APP_USER/app"

cat <<EOF

============================================================
Готово. Дальше:

1) Добавьте SSH-ключ (иначе не отключайте пароль!):
   на локальной машине:
     ssh-copy-id -i ~/.ssh/id_ed25519.pub $APP_USER@YOUR_SERVER_IP
   проверьте вход:
     ssh $APP_USER@YOUR_SERVER_IP

2) Только после успешного входа по ключу отключите пароли:
     sed -i 's/^#\\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
     systemctl restart ssh

3) Установите Caddy (HTTPS) — см. docs/deploy.md, раздел 3.

4) Скопируйте Caddyfile и systemd-юнит из deploy/:
     scp deploy/Caddyfile deploy/misblocks-api.service $APP_USER@YOUR_SERVER_IP:/tmp/
EOF
