#!/usr/bin/env bash
# Запуск собранных Linux-версий.
#
#   ./scripts/run_linux.sh editor
#   ./scripts/run_linux.sh client --client --offline
#   ./scripts/run_linux.sh client --client --host --port=4242
#
# Лаунчер сам выбирает драйвер окна: редактор — X11 (физические пиксели,
# самый чёткий UI при дробном масштабе), клиент игры — нативный Wayland
# (под X11 композитор режет vsync и портит равномерность кадров).

set -euo pipefail

cd "$(dirname "$0")/.."

MODE="${1:-editor}"
if [ "$#" -gt 0 ]; then
	shift
fi

case "$MODE" in
	editor|game)
		BIN="build/linux/MisBlocks.x86_64"
		;;
	client)
		BIN="build/linux/MisBlocksClient.x86_64"
		;;
	*)
		echo "Использование: $0 [editor|client] [аргументы...]" >&2
		exit 1
		;;
esac

if [ ! -x "$BIN" ]; then
	echo "Нет файла $BIN. Сначала соберите: ./scripts/export_linux.sh" >&2
	exit 1
fi

# Лаунчер рядом с .bin включает дискретную видеокарту (NVIDIA PRIME/DRI_PRIME).
exec "$BIN" "$@"
