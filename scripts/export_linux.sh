#!/usr/bin/env bash
# Сборка Linux-версий MisBlocks: редактор и игровой клиент.
#
# Требуется установленный Godot 4.7.2 и export templates для него
# (Editor -> Manage Export Templates -> Download and Install).
#
# Запуск: ./scripts/export_linux.sh
# Результат:
#   build/linux/MisBlocks.bin          настоящий бинарник (с .pck внутри)
#   build/linux/MisBlocks.x86_64       лаунчер: включает дискретную видеокарту
#   build/linux/MisBlocksClient.bin
#   build/linux/MisBlocksClient.x86_64

set -euo pipefail

cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot-4}"
OUT="build/linux"

if ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "Не найден Godot: $GODOT" >&2
	echo "Укажите путь: GODOT=/path/to/godot ./scripts/export_linux.sh" >&2
	exit 1
fi

mkdir -p "$OUT"

echo "==> MisBlocks (редактор)"
"$GODOT" --headless --path . \
	--export-release "MisBlocks Linux" "$OUT/MisBlocks.bin"

echo "==> MisBlocks Client (игра)"
"$GODOT" --headless --path . \
	--export-release "MisBlocks Client Linux" "$OUT/MisBlocksClient.bin"

# Лаунчер рядом с .bin: сам выбирает дискретную видеокарту (NVIDIA PRIME,
# Vulkan/OpenGL, либо DRI_PRIME для Mesa). Даже прямой запуск .x86_64
# использует дискретную карту. Логика — в scripts/linux_launcher.sh.
install -m 755 scripts/linux_launcher.sh "$OUT/MisBlocks.x86_64"
install -m 755 scripts/linux_launcher.sh "$OUT/MisBlocksClient.x86_64"
chmod +x "$OUT/MisBlocks.bin" "$OUT/MisBlocksClient.bin"

echo
echo "Готово:"
ls -lh "$OUT"
