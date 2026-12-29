extends RefCounted
## O mundo como pasta portátil (Evron.world, aceite 12): exportar (cria Evron-<data>.world na pasta escolhida) e importar (confere a pasta
## antes, troca o banco e o relógio e recarrega a cena). Quem copia, confere e troca os arquivos é o Registry (RegistryWorldFile.cs).

const Registry = preload("res://scripts/world/Registry.cs")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")
const PlanetDialog = preload("res://scripts/ui/planet_dialog.gd")

var main  # a cena principal: o hub (banco), o caminho do banco e do relógio, o HUD onde os diálogos aparecem


func setup(main_scene) -> void:
	main = main_scene


## export = true: escolhe onde criar a pasta; false: escolhe a pasta .world a importar.
func open_dialog(export: bool) -> void:
	if not main.domains.usable or main.domains_db == ":memory:":
		return
	var files := UiKit.themed(FileDialog.new())
	files.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	files.access = FileDialog.ACCESS_FILESYSTEM
	files.use_native_dialog = true
	files.title = "Onde criar a pasta do mundo" if export else "Escolha a pasta .world a importar"
	files.dir_selected.connect(func(dir: String) -> void:
		files.queue_free()
		if export:
			export_world(dir)
		else:
			_confirm_import(dir))
	files.canceled.connect(files.queue_free)
	main.hud.add_child(files)
	files.popup_centered_ratio(0.6)


func export_world(parent: String) -> void:
	if not main.save_terrain(true):
		_message("Não deu para exportar: " + main.terrain_problem() + ".")
		return
	main.save_clock()
	if main.territories != null and not main.territories.flush():
		_message("Não deu para exportar: alterações territoriais não foram gravadas.")
		return
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "-")
	var dir := parent.path_join("Evron-%s.world" % (stamp + "-" + str(Time.get_ticks_usec())))
	var maps := EvronMaps.directory() if EvronMaps.world != "" else ""  # um planeta gerado vai com os mapas
	var why: String = main.domains.registry.ExportWorld(dir, _clock_path(), maps)
	_message("Mundo exportado para:\n" + dir if why == "" else "Não deu para exportar: " + why)


func _confirm_import(dir: String) -> void:
	var why: String = main.domains.registry.CheckWorld(dir)
	if why != "":
		_message("Essa pasta não pode ser importada: " + why)
		return
	if main.domains.registry.IsPlanetWorld(dir):  # traz o planeta: vira mais um mundo, nada é trocado
		var worlds := ProjectSettings.globalize_path(EvronMaps.WORLDS)
		DirAccess.make_dir_recursive_absolute(worlds)
		var made: Dictionary = main.domains.registry.ImportPlanet(dir, worlds)
		if made.has("folder"):
			switch_world(made.folder)
		else:
			_message(made.why)
		return
	var ask := UiKit.themed(ConfirmationDialog.new())
	ask.dialog_text = "Trocar o mundo aberto pelo de\n%s?\n\nO mundo atual fica guardado ao lado do banco como .antes-importacao." % dir
	ask.ok_button_text = "Importar"
	ask.cancel_button_text = "Cancelar"
	ask.confirmed.connect(func() -> void: import_world(dir))
	ask.canceled.connect(ask.queue_free)
	main.hud.add_child(ask)
	ask.popup_centered()


## Fecha o banco (gravando o que faltava), troca os arquivos e recarrega a cena: tudo é lido do mundo novo.
func import_world(dir: String) -> void:
	if not main.save_terrain(true):
		_message("Não deu para importar: " + main.terrain_problem() + ".")
		return
	main.save_clock()
	main.domains.close()
	var fresh := Registry.new()
	fresh.WorldBase = EvronMaps.world_id
	var why: String = fresh.ImportWorld(dir, ProjectSettings.globalize_path(main.domains_db), _clock_path())
	if why != "":
		push_error(why)
		var scene_tree := main.get_tree() as SceneTree
		scene_tree.scene_changed.connect(func() -> void:
			scene_tree.current_scene.world_files._message("Não deu para importar: " + why), CONNECT_ONE_SHOT)
	main.save_path = ""  # a cena que sai não regrava o relógio por cima do importado
	main.get_tree().reload_current_scene()


## A lista dos mundos: o Evron e os de user://mundos.
func open_world_dialog() -> void:
	if not main.domains.usable or main.domains_db == ":memory:":
		return
	var folders := [""] + EvronMaps.worlds()
	var box := UiKit.themed(ConfirmationDialog.new())
	box.title = "Abrir outro mundo"
	box.ok_button_text = "Abrir"
	box.cancel_button_text = "Cancelar"
	var list := ItemList.new()
	list.custom_minimum_size = Vector2(380, 220)
	for folder in folders:
		var label: String = "Evron" if folder == "" else EvronMaps.world_info(folder).nome
		list.add_item(label + ("  (aberto)" if folder == EvronMaps.world else ""))
	list.select(folders.find(EvronMaps.world))
	box.add_child(list)
	box.add_button("Criar planeta…", true).pressed.connect(func() -> void:
		box.queue_free()
		var dialog := PlanetDialog.new()
		dialog.created.connect(switch_world)
		main.hud.add_child(dialog)
		dialog.popup_centered())
	box.confirmed.connect(func() -> void:
		box.queue_free()
		if not list.get_selected_items().is_empty():
			switch_world(folders[list.get_selected_items()[0]]))
	box.canceled.connect(box.queue_free)
	main.hud.add_child(box)
	box.popup_centered()


## Grava tudo no mundo aberto e recarrega a cena no outro ("" = Evron).
func switch_world(folder: String) -> void:
	if folder == EvronMaps.world:
		return
	if not main.save_terrain(true):
		_message("Não deu para trocar de mundo: " + main.terrain_problem() + ".")
		return
	if main.territories != null and not main.territories.flush():
		_message("Não deu para trocar de mundo: alterações territoriais não foram gravadas.")
		return
	main.save_clock()
	main.settings.set_value("world", folder)
	main.get_tree().reload_current_scene()


func _clock_path() -> String:
	return ProjectSettings.globalize_path(main.save_path) if main.save_path != "" else ""


## Um aviso numa janela (o que aconteceu com o mundo ao abrir, exportar ou importar).
func notice(text: String) -> void:
	_message(text)


func _message(text: String) -> void:
	var box := UiKit.themed(AcceptDialog.new())
	box.dialog_text = text
	box.confirmed.connect(box.queue_free)
	box.canceled.connect(box.queue_free)
	main.hud.add_child(box)
	box.popup_centered()
