extends RefCounted

# ==================== ClientProtocol.gd ====================
# Регистрация ссылки misblocks://play?id=… в Windows и Linux.
#
# Зачем: кнопка Play! на сайте — обычная ссылка, а запустить нативное
# приложение из браузера можно только через зарегистрированный обработчик
# URL-схемы. ОС передаёт клиенту саму ссылку аргументом, ClientSession
# разбирает её (см. _parse_play_link).
#
# Windows: пишем только в HKCU\Software\Classes — свои настройки
# пользователя, без прав администратора и без чужих ассоциаций. Ровно тот же
# приём, что у регистрации .mbproj в ProjectManager (reg.exe с полным путём
# к System32).
#
# Linux: кладём .desktop-файл в ~/.local/share/applications и выбираем его
# обработчиком схемы через xdg-mime. Это обычный freedesktop-механизм, его
# понимают Firefox, Chromium и другие браузеры.
#
# В dev-режиме (запуск из редактора Godot) exe — это godot.exe, поэтому в
# команду добавляется --path на папку проекта: иначе Windows запустит
# редактор без проекта.

const SCHEME := "misblocks"
const PROG_ID := "MisBlocks.Play"
const SCHEME_DESCRIPTION := "URL:MisBlocks Game Link"
const PROG_DESCRIPTION := "MisBlocks game link"

# Зарегистрирована ли схема (быстрая проверка через reg query / .desktop).
static func is_registered() -> bool:
	# macOS: схема прописана в Info.plist самого .app-бандла.
	if OS.get_name() == "macOS":
		return true
	if OS.get_name() == "Linux":
		return FileAccess.file_exists(_linux_desktop_path())
	if OS.get_name() != "Windows":
		return false
	var reg_exe := _reg_exe_path()
	if reg_exe.is_empty():
		return false
	var out := []
	var code := OS.execute(reg_exe,
			["query", "HKCU\\Software\\Classes\\" + SCHEME], out, true)
	return code == 0

# Совпадает ли записанная команда с текущим путём клиента.
#
# Нужно, чтобы Play! не ломался после переноса/переустановки клиента: путь в
# реестре остаётся старым, и ссылка запускает несуществующий exe.
static func is_current() -> bool:
	if not is_registered():
		return false
	if OS.get_name() == "macOS":
		return true
	if OS.get_name() == "Linux":
		var text := FileAccess.get_file_as_string(_linux_desktop_path())
		return text.find("--play-link=%u") != -1 \
				and text.find(_linux_exe_path()) != -1
	var reg_exe := _reg_exe_path()
	if reg_exe.is_empty():
		return false
	var out := []
	var code := OS.execute(reg_exe, ["query",
			"HKCU\\Software\\Classes\\" + SCHEME + "\\shell\\open\\command", "/ve"], out, true)
	if code != 0:
		return false
	return _normalize("\n".join(out)).find(_normalize(_open_command())) != -1

# Сравнение команд: кавычки, регистр и вид слэшей не важны — Windows хранит
# одно и то же значение в разных видах.
static func _normalize(text: String) -> String:
	return text.replace("\"", "").replace("/", "\\").to_lower()

# Регистрирует схему. true — ключи записаны.
#
# Пишем через .reg-файл и `reg import`, а не через `reg add /d …`.
# Причина найдена на живом реестре: Godot при сборке командной строки съедает
# внутренние кавычки аргумента, и в реестр попадало
#   C:/path/app.exe --path C:/proj --play-link=%1
# без кавычек вокруг пути. Пока в пути нет пробелов, это случайно работало, а
# на «C:\Program Files\…» или в пути с кириллицей ломается. .reg-файл хранит
# строку байт в байт, поэтому кавычки, обратные слэши и пробелы сохраняются.
static func register() -> bool:
	if OS.get_name() == "macOS":
		# Регистрация задаётся в Info.plist при экспорте.
		return true
	if OS.get_name() == "Linux":
		return _register_linux()
	if OS.get_name() != "Windows":
		return false
	var reg_exe := _reg_exe_path()
	if reg_exe.is_empty():
		return false

	var path := _reg_file_path()
	if not _write_reg_file(path):
		return false

	var out := []
	var code := OS.execute(reg_exe, ["import", path], out, true)
	DirAccess.remove_absolute(path)
	if code != 0:
		print("🔗 reg import failed (", code, "): ", out)
		return false

	return true

# ------------------------------------------------------------- Linux ------

static func _linux_data_home() -> String:
	var home := OS.get_environment("XDG_DATA_HOME")
	if home.is_empty():
		home = OS.get_environment("HOME").path_join(".local/share")
	return home

static func _linux_desktop_path() -> String:
	return _linux_data_home().path_join("applications/misblocks-play.desktop")

# В dev-режиме запущен godot, а не собранный клиент: добавляем --path, иначе
# ОС откроет пустой проект. Для собранного exe достаточно его самого.
#
# Linux-сборка поставляется как обёртка <name>.x86_64 + бинарник <name>.bin:
# обёртка включает нативный Wayland (иначе XWayland даёт ~130 FPS и мыло).
# Handler ОБЯЗАН указывать на обёртку, иначе Play! запустит .bin напрямую и
# потеряет --display-driver wayland.
static func _linux_exe_path() -> String:
	var launcher := OS.get_environment("MISBLOCKS_LAUNCHER")
	if not launcher.is_empty() and FileAccess.file_exists(launcher):
		return _desktop_quote(launcher) + " --play-link=%u"
	var exe := OS.get_executable_path()
	if exe.ends_with(".bin"):
		var wrapper := exe.get_basename() + ".x86_64"
		if FileAccess.file_exists(wrapper):
			exe = wrapper
	var cmd := _desktop_quote(exe)
	if exe.get_file().to_lower().begins_with("godot"):
		var proj_dir := ProjectSettings.globalize_path("res://").trim_suffix("/")
		cmd += " --path " + _desktop_quote(proj_dir)
	return cmd + " --play-link=%u"

# Внутри кавычек .desktop-файла экранируются \\, \", ` и $.
static func _desktop_quote(value: String) -> String:
	var escaped := value.replace("\\", "\\\\")
	escaped = escaped.replace("\"", "\\\"")
	escaped = escaped.replace("`", "\\`")
	escaped = escaped.replace("$", "\\$")
	return "\"" + escaped + "\""

static func _register_linux() -> bool:
	var dir := _linux_data_home().path_join("applications")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := _linux_desktop_path()
	var text := "\n".join(PackedStringArray([
		"[Desktop Entry]",
		"Type=Application",
		"Name=MisBlocks",
		"Comment=Open MisBlocks game links",
		"Exec=" + _linux_exe_path(),
		"Terminal=false",
		"NoDisplay=true",
		"StartupNotify=false",
		"MimeType=x-scheme-handler/" + SCHEME + ";",
		"Categories=Game;",
		"",
	]))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()

	var out := []
	var code := OS.execute("xdg-mime", ["default", path.get_file(), "x-scheme-handler/" + SCHEME], out, true)
	OS.execute("update-desktop-database", [dir], out, true)
	if code != 0:
		return false
	return true

# Путь временного .reg: рядом с настройками клиента, чтобы точно был доступен
# на запись.
static func _reg_file_path() -> String:
	var dir := OS.get_user_data_dir()
	return dir.path_join("play-link.reg")

# .reg требует UTF-16LE с BOM; FileAccess пишет только байты, поэтому кодируем
# вручную (2 байта на символ, little-endian).
static func _write_reg_file(path: String) -> bool:
	var text := _reg_file_text()
	var bytes := PackedByteArray()
	bytes.append(0xFF)
	bytes.append(0xFE)                      # BOM UTF-16LE
	for i in text.length():
		var code := text.unicode_at(i)
		bytes.append(code & 0xFF)
		bytes.append((code >> 8) & 0xFF)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true

static func _reg_file_text() -> String:
	var command := _reg_file_text_escape(_open_command())
	var icon := _reg_file_text_escape(_icon_spec())
	var lines := PackedStringArray([
		"Windows Registry Editor Version 5.00",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + SCHEME + "]",
		"@=\"" + SCHEME_DESCRIPTION + "\"",
		"\"URL Protocol\"=\"\"",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + SCHEME + "\\DefaultIcon]",
		"@=\"" + icon + "\"",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + SCHEME + "\\shell\\open\\command]",
		"@=\"" + command + "\"",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + PROG_ID + "]",
		"@=\"" + PROG_DESCRIPTION + "\"",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + PROG_ID + "\\DefaultIcon]",
		"@=\"" + icon + "\"",
		"",
		"[HKEY_CURRENT_USER\\Software\\Classes\\" + PROG_ID + "\\shell\\open\\command]",
		"@=\"" + command + "\"",
		"",
	])
	# reg.exe ждёт CRLF; с одними LF импорт может молча не сработать.
	return "\r\n".join(lines)

# В .reg обратный слэш и кавычка внутри строки экранируются.
static func _reg_file_text_escape(text: String) -> String:
	return text.replace("\\", "\\\\").replace("\"", "\\\"")

# "%1" — сама ссылка от Windows.
#
# ВАЖНО: ссылка передаётся НЕ голым аргументом, а значением флага
# --play-link="%1".
#   1) Godot считает каждый позиционный аргумент сценой/ресурсом для запуска:
#      голый misblocks://… в аргументах вообще не давал проекту запуститься
#      (процесс молча выходил, даже после разделителя "--").
#   2) Флаг начинается с дефиса, поэтому для Godot он «неизвестный аргумент»
#      (движок его игнорирует), а кавычки снимает разбор командной строки
#      Windows — до клиента доходит --play-link=misblocks://play?id=…
static func _open_command() -> String:
	# Обратные слэши: реестр и CreateProcess ожидают именно их. Кавычки вокруг
	# пути обязательны — иначе «C:\Program Files\…» развалится на аргументы.
	var exe := OS.get_executable_path().replace("/", "\\")
	var cmd := '"' + exe + '"'
	if exe.get_file().to_lower().begins_with("godot"):
		# Запуск из редактора: нужен --path, иначе Godot откроет свой менеджер.
		var proj_dir := ProjectSettings.globalize_path("res://").trim_suffix("/").replace("/", "\\")
		cmd += ' --path "' + proj_dir + '"'
	return cmd + ' --play-link="%1"'

static func _icon_spec() -> String:
	var exe := OS.get_executable_path().replace("/", "\\")
	var ico_path := ProjectSettings.globalize_path("res://misc/MisBlocksPic.ico").replace("/", "\\")
	if FileAccess.file_exists(ico_path):
		return '"' + ico_path + '",0'
	return '"' + exe + '",0'

static func _reg_exe_path() -> String:
	for p in ["C:/Windows/System32/reg.exe", "C:/Windows/SysWOW64/reg.exe"]:
		if FileAccess.file_exists(p):
			return p
	return ""

static func _reg_run(reg_exe: String, args: Array) -> bool:
	var out := []
	var code := OS.execute(reg_exe, args, out, true)
	if code != 0:
		print("🔗 reg failed (", code, "): ", args, " -> ", out)
		return false
	return true
