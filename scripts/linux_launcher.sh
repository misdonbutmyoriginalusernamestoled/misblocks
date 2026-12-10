#!/usr/bin/env bash
# Обёртка MisBlocks для Linux: запускает игру на дискретной видеокарте.
#
# Рядом должен лежать настоящий Godot-бинарник <имя>.bin (MisBlocks.x86_64 ->
# MisBlocks.bin). Если его нет, скрипт запускает сам себя — так работает и
# старая раскладка, где .x86_64 был самим бинарником.
#
# Переключатели GPU (те же, что выставляет switcheroo-control):
#   __NV_PRIME_RENDER_OFFLOAD=1       — рендер на дискретной NVIDIA;
#   __GLX_VENDOR_LIBRARY_NAME=nvidia  — OpenGL через NVIDIA;
#   __VK_LAYER_NV_optimus=NVIDIA_only — Vulkan через NVIDIA;
#   VK_LOADER_DRIVERS_SELECT=*nvidia* — только NVIDIA ICD (новый загрузчик);
#   DRI_PRIME=1                       — дискретная карта для Mesa (AMD/Intel).
#
# Уже заданные пользователем переменные не переопределяются.

set -euo pipefail

SELF_PATH="$(readlink -f -- "$0" 2>/dev/null || printf '%s' "$0")"
DIR="$(cd "$(dirname "$SELF_PATH")" && pwd)"
SELF="$(basename "$SELF_PATH")"

BIN="${SELF%.x86_64}.bin"
if [ ! -x "$DIR/$BIN" ]; then
	# .bin рядом нет — значит, запускать нечего: .x86_64 теперь обёртка,
	# а не сам бинарник. Показываем ошибку, чтобы двойной клик не «молчал».
	msg="Не найден файл $DIR/$BIN. Соберите игру: ./scripts/export_linux.sh"
	if command -v zenity >/dev/null 2>&1; then
		zenity --error --title="MisBlocks" --text="$msg" 2>/dev/null || true
	else
		echo "$msg" >&2
	fi
	exit 1
fi
BIN="$DIR/$BIN"

# Если выбор GPU уже сделан снаружи — не трогаем окружение.
if [ -z "${DRI_PRIME:-}" ] && [ -z "${__NV_PRIME_RENDER_OFFLOAD:-}" ] \
	&& [ -z "${VK_LOADER_DRIVERS_SELECT:-}" ]; then
	if command -v nvidia-smi >/dev/null 2>&1 \
		&& nvidia-smi -L >/dev/null 2>&1; then
		export __NV_PRIME_RENDER_OFFLOAD=1
		export __GLX_VENDOR_LIBRARY_NAME=nvidia
		export __VK_LAYER_NV_optimus=NVIDIA_only
		# Заставляем Vulkan-загрузчик взять NVIDIA. Файла может не быть в
		# нестандартных установках — тогда не ломаем выбор устройств.
		if [ -f /usr/share/vulkan/icd.d/nvidia_icd.json ]; then
			export VK_LOADER_DRIVERS_SELECT='*nvidia*'
		fi
	elif [ -d /dev/dri ] \
		&& [ "$(find /dev/dri -maxdepth 1 -name 'renderD*' 2>/dev/null | wc -l)" -gt 1 ]; then
		# Mesa: вторая карта в списке — дискретная (AMD/Intel Arc).
		export DRI_PRIME=1
	fi
fi

# ---- драйвер окна ----
# ПО УМОЛЧАНИЮ — нативный Wayland для ОБОИХ приложений (редактора и клиента).
# Под X11/XWayland тот же самый 4K-редактор держит ~130 FPS, хотя GPU загружен
# на 20%: кадр идёт через XWayland-композитор и копирование с дискретной
# карты. Под Wayland та же сцена и то же разрешение дают 179–180 FPS.
# Раньше редактор принудительно запускался на X11 ради «физических пикселей»,
# из-за этого и был разрыв «в плейтесте 180, в собранном приложении 130».
# X11 остаётся доступен как явный выбор: MISBLOCKS_DISPLAY_DRIVER=x11
# или --display-driver x11 (например, если композитор криво масштабирует).
# Переопределяется через MISBLOCKS_DISPLAY_DRIVER=x11|wayland или явным
# --display-driver в аргументах.
DRIVER="${MISBLOCKS_DISPLAY_DRIVER:-}"
if [ -z "$DRIVER" ]; then
	for arg in "$@"; do
		case "$arg" in
			--display-driver|--display-driver=*)
				DRIVER="__keep__"
				;;
		esac
	done
fi
if [ -z "$DRIVER" ]; then
	DRIVER="wayland"
fi

# Клиент регистрирует обработчик misblocks:// по пути запущенного файла.
# Без этой переменной обработчик указывал бы на .bin и Play! запускал игру
# без --display-driver wayland (медленный X11). Передаём путь обёртки.
export MISBLOCKS_LAUNCHER="$SELF_PATH"
export MISBLOCKS_IN_LAUNCHER=1
export MISBLOCKS_B27_LAUNCHER=1

# Wayland определяется не только WAYLAND_DISPLAY: при запуске из Play-ссылки
# или .desktop переменная иногда отсутствует, но XDG_SESSION_TYPE остаётся.
if [ "$DRIVER" != "__keep__" ] && { [ -n "${WAYLAND_DISPLAY:-}" ] || [ "${XDG_SESSION_TYPE:-}" = "wayland" ]; }; then
	exec "$BIN" --display-driver "$DRIVER" "$@"
fi
exec "$BIN" "$@"
