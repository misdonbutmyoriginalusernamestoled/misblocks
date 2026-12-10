#!/usr/bin/env bash
# Установка MisBlocks в домашний каталог пользователя (без sudo).
#
#   ./scripts/install_linux.sh
#
# Что делает:
#   ~/.local/share/misblocks/          сами бинарники
#   ~/.local/bin/misblocks             запуск редактора
#   ~/.local/bin/misblocks-client      запуск клиента
#   ~/.local/share/applications/*.desktop  ярлыки в меню Ubuntu
#   ~/.local/share/icons/...           иконка
#
# После установки приложения появятся в меню приложений Ubuntu.

set -euo pipefail

cd "$(dirname "$0")/.."

APP_DIR="$HOME/.local/share/misblocks"
BIN_DIR="$HOME/.local/bin"
ICON_DIR="$HOME/.local/share/icons/hicolor/256x256/apps"
DESKTOP_DIR="$HOME/.local/share/applications"

if [ ! -x build/linux/MisBlocks.x86_64 ] || [ ! -x build/linux/MisBlocksClient.x86_64 ]; then
	echo "Сначала соберите бинарники: ./scripts/export_linux.sh" >&2
	exit 1
fi

mkdir -p "$APP_DIR" "$BIN_DIR" "$ICON_DIR" "$DESKTOP_DIR"

install -m 755 build/linux/MisBlocks.bin "$APP_DIR/MisBlocks.bin"
install -m 755 build/linux/MisBlocksClient.bin "$APP_DIR/MisBlocksClient.bin"
install -m 644 misc/MisBlocksPic.png "$ICON_DIR/misblocks.png"

# Лаунчеры в самом каталоге приложения: .bin — настоящий Godot-бинарник,
# .x86_64 — обёртка, которая запускает игру на дискретной видеокарте.
# Одна и та же обёртка для редактора и клиента лежит в scripts/linux_launcher.sh.
install -m 755 scripts/linux_launcher.sh "$APP_DIR/MisBlocks.x86_64"
install -m 755 scripts/linux_launcher.sh "$APP_DIR/MisBlocksClient.x86_64"

# Обёртки в ~/.local/bin: запускают лаунчер из каталога приложения.
cat > "$BIN_DIR/misblocks" <<'EOF'
#!/usr/bin/env bash
exec "$HOME/.local/share/misblocks/MisBlocks.x86_64" "$@"
EOF

cat > "$BIN_DIR/misblocks-client" <<'EOF'
#!/usr/bin/env bash
exec "$HOME/.local/share/misblocks/MisBlocksClient.x86_64" "$@"
EOF

chmod 755 "$BIN_DIR/misblocks" "$BIN_DIR/misblocks-client"

cat > "$DESKTOP_DIR/misblocks.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=MisBlocks
Comment=Create and be inspired
Exec=$BIN_DIR/misblocks
Icon=misblocks
Terminal=false
Categories=Graphics;3DGraphics;
PrefersNonDefaultGPU=true
StartupNotify=true
EOF

cat > "$DESKTOP_DIR/misblocks-client.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=MisBlocks Client
Comment=MisBlocks game client
Exec=$BIN_DIR/misblocks-client
Icon=misblocks
Terminal=false
Categories=Game;
PrefersNonDefaultGPU=true
StartupNotify=true
EOF

chmod 644 "$DESKTOP_DIR/misblocks.desktop" "$DESKTOP_DIR/misblocks-client.desktop"

# Обновляем кэш меню, если утилита есть (не критично).
command -v update-desktop-database >/dev/null 2>&1 \
	&& update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 \
	&& gtk-update-icon-cache -q "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true

echo "Установлено:"
echo "  $BIN_DIR/misblocks"
echo "  $BIN_DIR/misblocks-client"
echo
echo "Запуск:"
echo "  misblocks"
echo "  misblocks-client --client --offline"
echo
echo "Ярлыки: меню приложений Ubuntu -> MisBlocks / MisBlocks Client."
