extends Node

# ==================== ClientUpdater.gd ====================
# Автообновление игрового клиента.
#
# При старте клиент спрашивает у сайта последнюю версию. Если она новее
# текущей, скачивает архив, распаковывает его и запускает маленький
# внешний скрипт: тот ждёт закрытия текущего окна, заменяет файлы и снова
# открывает клиент с теми же аргументами (например, ссылкой Play!).
#
# В редакторе и в dev-запуске обновление отключено. Его также можно
# выключить флагом --no-update или MISBLOCKS_NO_UPDATE=1.

const UPDATE_DIR := "user://update"
const ZIP_NAME := "client.zip"
const STAGE_DIR := "stage"
const HTTP_TIMEOUT := 15.0
const DOWNLOAD_TIMEOUT := 900.0

var _session: Node = null
var _http: HTTPRequest = null
var _layer: CanvasLayer = null
var _status: Label = null
var _detail: Label = null
var _bar: ProgressBar = null
var _skip: Button = null
var _downloading := false
var _total_bytes := 0
var _zip_path := ""
var _stage_path := ""
var _remote_version := ""
var _cancelled := false

func _log(text: String) -> void:
	if _session != null and _session.has_method("write_log"):
		_session.write_log("[update] " + text + "\n")

func _ready() -> void:
	_session = get_node_or_null("/root/ClientSession")
	if _session != null and bool(_session.client_mode) and _relaunch_through_linux_wrapper():
		return
	var args := _all_args()
	if "--no-update" in args or OS.get_environment("MISBLOCKS_NO_UPDATE") == "1":
		return
	if _session == null or not bool(_session.client_mode):
		return
	if _session.has_method("is_forwarding") and bool(_session.is_forwarding()):
		return
	# В запуске из редактора exe — это Godot, а не установленный клиент.
	var exe := OS.get_executable_path().get_file().to_lower()
	if exe.begins_with("godot"):
		return
	set_process(false)
	call_deferred("_check_version")

# ---------------------------------------------------------------- проверка

# Старый апдейтер (b26) перезапускал .bin напрямую. Из-за этого терялись
# Wayland/GPU-настройки обёртки, картинка мылилась, а интерфейс был крупным.
# Если нас запустили как .bin и рядом есть .x86_64 — один раз перезапускаемся
# через обёртку. Флаг MISBLOCKS_IN_LAUNCHER защищает от бесконечного цикла.
func _relaunch_through_linux_wrapper() -> bool:
	if OS.get_name() != "Linux":
		return false
	# Уникальный флаг именно этой версии: старый апдейтер его не передаёт,
	# а обёртка b27+ выставляет перед запуском .bin. Так нет бесконечного
	# цикла и не мешает унаследованный MISBLOCKS_IN_LAUNCHER.
	if OS.get_environment("MISBLOCKS_B27_LAUNCHER") == "1":
		return false
	if "--mb-wrapper=1" in _all_args():
		return false
	var exe := OS.get_executable_path()
	if not exe.ends_with(".bin"):
		return false
	var wrapper := exe.trim_suffix(".bin") + ".x86_64"
	if not FileAccess.file_exists(wrapper):
		return false
	# b26-апдейтер не выставлял chmod для обёртки.
	OS.execute("/bin/chmod", ["+x", wrapper])
	var launch_args := _forward_args()
	launch_args.append("--mb-wrapper=1")
	var pid := OS.create_process(wrapper, launch_args)
	if pid <= 0:
		return false
	print("🎮 Relaunching through the Linux wrapper: ", wrapper)
	get_tree().quit()
	return true

func _check_version() -> void:
	if _session == null:
		return
	var site := str(_session.site_url).strip_edges().trim_suffix("/")
	var platform := _platform_key()
	if platform.is_empty():
		return
	_request_version(site + "/api/client/latest?platform=" + platform)

func _request_version(url: String) -> void:
	_log("check " + url + " current=" + _local_version())
	_http = HTTPRequest.new()
	_http.timeout = HTTP_TIMEOUT
	add_child(_http)
	_http.request_completed.connect(_on_version_response.bind(url))
	var err := _http.request(url, PackedStringArray(["Accept: application/json"]), HTTPClient.METHOD_GET, "")
	if err != OK:
		_log("request error " + str(err))
		_cleanup_http()

func _on_version_response(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray, url: String = "") -> void:
	_cleanup_http()
	_log("version response result=" + str(result) + " code=" + str(code))
	if (result != HTTPRequest.RESULT_SUCCESS or code != 200) and url.contains("/latest?"):
		_request_version(url.replace("/latest?", "/version?"))
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return
	var remote := str(data.get("version", "")).strip_edges()
	_log("remote=" + remote + " local=" + _local_version())
	if remote.is_empty() or not _is_newer(remote, _local_version()):
		return
	if _windows_msi_install():
		_start_update(site_url_path("/downloads/MisBlocksSetup.msi"), remote)
		return
	var files = data.get("files", {})
	if typeof(files) != TYPE_DICTIONARY:
		return
	var info = files.get(_platform_key(), {})
	if typeof(info) != TYPE_DICTIONARY:
		return
	var rel := str(info.get("url", "")).strip_edges()
	if rel.is_empty():
		return
	if rel.begins_with("http://") or rel.begins_with("https://"):
		_start_update(rel, remote)
	else:
		_start_update(site_url_path(rel), remote)

func site_url_path(rel: String) -> String:
	var site := str(_session.site_url).strip_edges().trim_suffix("/")
	return site + "/" + rel.trim_prefix("/")

func _local_version() -> String:
	return str(_session.CLIENT_BUILD) if _session != null else ""

func _platform_key() -> String:
	match OS.get_name():
		"Windows":
			return "windows"
		"Linux":
			return "linux"
		"macOS":
			return "macos"
	return ""

func _windows_msi_install() -> bool:
	if OS.get_name() != "Windows":
		return false
	var dir := OS.get_executable_path().get_base_dir().to_lower()
	return dir.find("program files") >= 0

func _build_number(version: String) -> int:
	var rx := RegEx.new()
	if rx.compile("b(\\d+)") != OK:
		return -1
	var match = rx.search(version)
	return int(match.get_string(1)) if match != null else -1

func _is_newer(remote: String, local: String) -> bool:
	var rn := _build_number(remote)
	var ln := _build_number(local)
	if rn >= 0 and ln >= 0:
		return rn > ln
	return remote != local

# ---------------------------------------------------------------- обновление

func _start_update(url: String, remote_version: String) -> void:
	_remote_version = remote_version
	_log("download " + url + " -> " + remote_version)
	_zip_path = ProjectSettings.globalize_path(UPDATE_DIR).path_join(ZIP_NAME)
	_stage_path = ProjectSettings.globalize_path(UPDATE_DIR).path_join(STAGE_DIR)
	DirAccess.make_dir_recursive_absolute(_zip_path.get_base_dir())
	_remove_dir(_stage_path)
	if FileAccess.file_exists(_zip_path):
		DirAccess.remove_absolute(_zip_path)
	_show_ui()
	_set_status("Downloading update " + remote_version + "…", "Starting…")
	_http = HTTPRequest.new()
	_http.timeout = DOWNLOAD_TIMEOUT
	_http.download_file = _zip_path
	_http.download_chunk_size = 65536
	_http.max_redirects = 5
	add_child(_http)
	_http.request_completed.connect(_on_download_response)
	var err := _http.request(url, PackedStringArray(["Accept: application/zip"]),
			HTTPClient.METHOD_GET, "")
	if err != OK:
		_update_failed("Could not start the download (error " + str(err) + ").")
		return
	_downloading = true
	_total_bytes = -1
	set_process(true)

func _process(_delta: float) -> void:
	if not _downloading or _http == null or _bar == null:
		return
	var got := int(_http.get_downloaded_bytes())
	var total := int(_http.get_body_size())
	if total > 0:
		_total_bytes = total
		var pct := clampf(float(got) / float(total) * 100.0, 0.0, 100.0)
		_bar.value = pct
		_detail.text = "%d / %d MB" % [got / (1024 * 1024), total / (1024 * 1024)]
	else:
		_detail.text = "%d MB" % (got / (1024 * 1024))

func _on_download_response(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	_downloading = false
	set_process(false)
	_cleanup_http()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_update_failed("The update download failed (HTTP " + str(code) + ").")
		return
	if not FileAccess.file_exists(_zip_path) or FileAccess.get_file_as_bytes(_zip_path).size() < 1024:
		_update_failed("The downloaded update archive is empty.")
		return
	_bar.value = 100
	if _windows_msi_install():
		_set_status("Installing update…", "Windows may ask for permission")
		await get_tree().process_frame
		if not _launch_updater():
			_update_failed("Could not start the MSI installer. Install MisBlocksSetup.msi manually.")
			return
		get_tree().quit()
		return
	_set_status("Unpacking update…", "")
	await get_tree().process_frame
	if not _extract_zip():
		return
	_set_status("Restarting with the new version…", "")
	await get_tree().process_frame
	if not _launch_updater():
		_update_failed("Could not start the update helper. Close the client and run it again.")
		return
	# Внешний скрипт ждёт завершения этого процесса.
	get_tree().quit()

func _extract_zip() -> bool:
	var zip := ZIPReader.new()
	if zip.open(_zip_path) != OK:
		_update_failed("Could not open the update archive.")
		return false
	DirAccess.make_dir_recursive_absolute(_stage_path)
	for name in zip.get_files():
		var rel := str(name).replace("\\", "/")
		if rel.ends_with("/"):
			continue
		if rel.begins_with("/") or rel.find("..") >= 0:
			continue
		var out_path := _stage_path.path_join(rel)
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var bytes := zip.read_file(name)
		var file := FileAccess.open(out_path, FileAccess.WRITE)
		if file == null:
			zip.close()
			_update_failed("Could not write the unpacked update.")
			return false
		file.store_buffer(bytes)
		file.close()
	zip.close()
	return true

# ---------------------------------------------------------------- установка

func _launch_updater() -> bool:
	var install_dir := OS.get_executable_path().get_base_dir()
	var is_mac := OS.get_name() == "macOS"
	if is_mac and _macos_stage_app().is_empty():
		return false
	var script_name := "apply_update.ps1" if OS.get_name() == "Windows" else "apply_update.sh"
	var script_path := ProjectSettings.globalize_path(UPDATE_DIR).path_join(script_name)
	var text := ""
	if OS.get_name() == "Windows":
		text = _powershell_script(install_dir, _windows_msi_install())
	elif is_mac:
		text = _macos_script()
	else:
		text = _shell_script(install_dir)
	var file := FileAccess.open(script_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	if OS.get_name() == "Windows":
		return OS.create_process("powershell.exe", [
			"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script_path]) > 0
	return OS.create_process("/bin/sh", [script_path]) > 0

func _macos_stage_app() -> String:
	var dirs := DirAccess.get_directories_at(_stage_path)
	for name in dirs:
		if name.ends_with(".app"):
			return _stage_path.path_join(name)
	return ""

func _macos_script() -> String:
	# .app лежит на три уровня выше исполняемого файла:
	# App.app/Contents/MacOS/App -> App.app
	var exe := OS.get_executable_path()
	var app := exe.get_base_dir().get_base_dir().get_base_dir()
	var stage_app := _macos_stage_app()
	var log_path := ProjectSettings.globalize_path(UPDATE_DIR).path_join("update.log")
	var args := ""
	for arg in _forward_args():
		args += " " + _shell_quote(arg)
	var lines := PackedStringArray([
		"#!/bin/sh",
		"exec >> " + _shell_quote(log_path) + " 2>&1",
		"echo \"=== client update $(date) ===\"",
		"while kill -0 " + str(OS.get_process_id()) + " 2>/dev/null; do sleep 0.2; done",
		"sleep 0.5",
		"rm -rf " + _shell_quote(app),
		"ditto " + _shell_quote(stage_app) + " " + _shell_quote(app) + " || cp -R " +
				_shell_quote(stage_app) + " " + _shell_quote(app),
		"xattr -dr com.apple.quarantine " + _shell_quote(app) + " 2>/dev/null || true",
		"chmod +x " + _shell_quote(app) + "/Contents/MacOS/* 2>/dev/null || true",
		"rm -rf " + _shell_quote(_stage_path) + " " + _shell_quote(_zip_path),
		"open -n " + _shell_quote(app) + " --args" + args,
		"",
	])
	return "\n".join(lines)

func _shell_script(install_dir: String) -> String:
	var target := _linux_target(install_dir)
	var log_path := ProjectSettings.globalize_path(UPDATE_DIR).path_join("update.log")
	var args := ""
	for arg in _forward_args():
		args += " " + _shell_quote(arg)
	var lines := PackedStringArray([
		"#!/bin/sh",
		"exec >> " + _shell_quote(log_path) + " 2>&1",
		"echo \"=== client update $(date) ===\"",
		"while kill -0 " + str(OS.get_process_id()) + " 2>/dev/null; do sleep 0.2; done",
		"sleep 0.3",
		"cp -a " + _shell_quote(_stage_path) + "/. " + _shell_quote(install_dir) + "/",
		# После распаковки ZIP права executable теряются. Даём их и обёртке,
		# и настоящему .bin — иначе .x86_64 запускается, но не находит
		# исполняемый .bin (или запускается .bin напрямую без Wayland).
		"chmod +x " + _shell_quote(install_dir) + "/*.bin " +
				_shell_quote(install_dir) + "/*.x86_64 2>/dev/null || true",
		"rm -rf " + _shell_quote(_stage_path) + " " + _shell_quote(_zip_path),
		"cd " + _shell_quote(install_dir),
		"exec " + _shell_quote(target) + args,
		"",
	])
	return "\n".join(lines)

func _powershell_script(install_dir: String, use_msi: bool) -> String:
	if use_msi:
		return _powershell_msi_script(install_dir)
	var target := _windows_target(install_dir)
	var log_path := ProjectSettings.globalize_path(UPDATE_DIR).path_join("update.log")
	var arg_items := PackedStringArray()
	for arg in _forward_args():
		arg_items.append("'" + arg.replace("'", "''") + "'")
	var arg_suffix := ""
	if not arg_items.is_empty():
		arg_suffix = " -ArgumentList @(" + ", ".join(arg_items) + ")"
	var lines := PackedStringArray([
		"$ErrorActionPreference = 'Stop'",
		"Start-Transcript -Path '" + log_path.replace("'", "''") + "' -Append | Out-Null",
		"try {",
		"  Wait-Process -Id " + str(OS.get_process_id()) + " -ErrorAction SilentlyContinue",
		"  Start-Sleep -Milliseconds 400",
		"  Copy-Item -Path '" + (_stage_path.path_join("*")).replace("'", "''") + "' -Destination '" +
				install_dir.replace("'", "''") + "' -Recurse -Force",
		"  Remove-Item -LiteralPath '" + _stage_path.replace("'", "''") + "' -Recurse -Force -ErrorAction SilentlyContinue",
		"  Remove-Item -LiteralPath '" + _zip_path.replace("'", "''") + "' -Force -ErrorAction SilentlyContinue",
		"  Start-Process -FilePath '" + target.replace("'", "''") + "' -WorkingDirectory '" +
				install_dir.replace("'", "''") + "'" + arg_suffix,
		"} finally {",
		"  Stop-Transcript | Out-Null",
		"  Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue",
		"}",
		"",
	])
	return "\r\n".join(lines)

func _powershell_msi_script(install_dir: String) -> String:
	var target := _windows_target(install_dir)
	var log_path := ProjectSettings.globalize_path(UPDATE_DIR).path_join("update.log")
	var msi_log := ProjectSettings.globalize_path(UPDATE_DIR).path_join("msi-install.log")
	var arg_items := PackedStringArray()
	for arg in _forward_args():
		arg_items.append("'" + arg.replace("'", "''") + "'")
	var arg_suffix := ""
	if not arg_items.is_empty():
		arg_suffix = " -ArgumentList @(" + ", ".join(arg_items) + ")"
	var lines := PackedStringArray([
		"$ErrorActionPreference = 'Stop'",
		"Start-Transcript -Path '" + log_path.replace("'", "''") + "' -Append | Out-Null",
		"try {",
		"  Wait-Process -Id " + str(OS.get_process_id()) + " -ErrorAction SilentlyContinue",
		"  Start-Sleep -Milliseconds 400",
		"  $srcMsi = '" + _zip_path.replace("'", "''") + "'",
		"  $msiLog = '" + msi_log.replace("'", "''") + "'",
		"  $msiPath = Join-Path $env:TEMP 'misblocks-client-update.msi'",
		"  Copy-Item -LiteralPath $srcMsi -Destination $msiPath -Force",
		"  $msiArgs = '/i \"' + $msiPath + '\" /quiet /norestart /L*V \"' + $msiLog + '\"'",
		"  $installer = Start-Process -FilePath 'msiexec.exe' -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru",
		"  Write-Output (\"msiexec exit: \" + $installer.ExitCode)",
		"  Remove-Item -LiteralPath $msiPath -Force -ErrorAction SilentlyContinue",
		"  Remove-Item -LiteralPath $srcMsi -Force -ErrorAction SilentlyContinue",
		"  if ($installer.ExitCode -ne 0 -and $installer.ExitCode -ne 3010) { throw (\"msiexec failed: \" + $installer.ExitCode) }",
		"  Start-Process -FilePath '" + target.replace("'", "''") + "' -WorkingDirectory '" +
				install_dir.replace("'", "''") + "'" + arg_suffix,
		"} catch {",
		"  Write-Warning ($_.Exception.Message)",
		"  Start-Process -FilePath '" + target.replace("'", "''") + "' -WorkingDirectory '" +
				install_dir.replace("'", "''") + "'" + arg_suffix,
		"} finally {",
		"  Stop-Transcript | Out-Null",
		"  Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue",
		"}",
		"",
	])
	return "\r\n".join(lines)

# Выбираем файл, который надо запустить после замены. Новый архив Linux
# содержит .bin + .x86_64-обёртку, Windows — MisBlocksClient.exe.
func _linux_target(install_dir: String) -> String:
	var current := OS.get_executable_path()
	var current_name := current.get_file()
	# Обёртка .x86_64 обязательна: она выставляет Wayland и путь лаунчера.
	# Если процесс запущен через .bin, всё равно возвращаем обёртку, иначе
	# после обновления получим XWayland, мыло и неправильный масштаб UI.
	var candidates := PackedStringArray()
	if current_name.ends_with(".bin"):
		candidates.append(current_name.trim_suffix(".bin") + ".x86_64")
	candidates.append("MisBlocks-Client.x86_64")
	candidates.append("MisBlocksClient.x86_64")
	for name in candidates:
		if FileAccess.file_exists(_stage_path.path_join(name)):
			return install_dir.path_join(name)
	if current_name.ends_with(".x86_64"):
		return current
	for name in candidates:
		if FileAccess.file_exists(install_dir.path_join(name)):
			return install_dir.path_join(name)
	return current

func _windows_target(install_dir: String) -> String:
	var exe := install_dir.path_join("MisBlocksClient.exe")
	if FileAccess.file_exists(exe):
		return exe
	return OS.get_executable_path()

# ---------------------------------------------------------------- прочее

func _all_args() -> Array:
	var out: Array = []
	for arg in OS.get_cmdline_args():
		if not out.has(arg):
			out.append(arg)
	for arg in OS.get_cmdline_user_args():
		if not out.has(arg):
			out.append(arg)
	return out

# Не передаём новому клиенту служебные флаги обновления.
func _forward_args() -> Array:
	var out: Array = []
	for arg in _all_args():
		if arg == "--no-update":
			continue
		out.append(arg)
	return out

func _shell_quote(value: String) -> String:
	return "'" + value.replace("'", "'\\''") + "'"

func _remove_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_dir(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)

func _cleanup_http() -> void:
	if _http != null and is_instance_valid(_http):
		_http.queue_free()
	_http = null

# ---------------------------------------------------------------- UI

func _show_ui() -> void:
	if _layer != null and is_instance_valid(_layer):
		return
	_layer = CanvasLayer.new()
	_layer.layer = 1000
	add_child(_layer)
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.06, 0.035)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 10)
	center.add_child(box)
	var title := Label.new()
	title.text = "MisBlocks Client update"
	title.add_theme_font_size_override("font_size", 20)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)
	_bar = ProgressBar.new()
	_bar.min_value = 0
	_bar.max_value = 100
	_bar.value = 0
	_bar.custom_minimum_size = Vector2(420, 18)
	box.add_child(_bar)
	_detail = Label.new()
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail.add_theme_font_size_override("font_size", 11)
	_detail.modulate = Color(0.8, 0.8, 0.8)
	box.add_child(_detail)
	_skip = Button.new()
	_skip.text = "Skip update"
	_skip.focus_mode = Control.FOCUS_NONE
	_skip.pressed.connect(_on_skip)
	box.add_child(_skip)

func _set_status(text: String, detail: String) -> void:
	if _status != null:
		_status.text = text
	if _detail != null:
		_detail.text = detail

func _on_skip() -> void:
	if _downloading:
		_cancelled = true
		_cleanup_http()
		_downloading = false
		set_process(false)
	_update_failed("Update skipped. The old client will be used.")

func _update_failed(message: String) -> void:
	_log("failed: " + message)
	_downloading = false
	set_process(false)
	if _status != null:
		_status.text = message
	if _bar != null:
		_bar.value = 0
	if _skip != null:
		_skip.text = "Continue without updating"
		_skip.visible = true
		if _skip.pressed.is_connected(_on_skip):
			_skip.pressed.disconnect(_on_skip)
		if not _skip.pressed.is_connected(_hide_ui):
			_skip.pressed.connect(_hide_ui)

func _hide_ui() -> void:
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
		_layer = null
