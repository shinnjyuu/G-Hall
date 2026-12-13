extends "res://library/content_provider.gd"

var root: String
var error := ""


func _init(directory := "user://projects"):
	root = directory


func entries() -> Array:
	var projects := scan(root,"project","local")
	projects.reverse()
	return projects


func read_import(path: String) -> Dictionary:
	error = ""
	var folder := DirAccess.dir_exists_absolute(path)
	var entry := manifest(path,"project") if folder else {}
	if folder and entry.is_empty():
		error = "未找到有效的工程清单与 project.ghall"
		return {}
	if not folder and path.get_extension().to_lower() != "ghall":
		error = "请选择 .ghall 文件或工程目录"
		return {}
	var source := bytes(path.path_join("project.ghall") if folder else path, SCORE_LIMIT)
	if source.is_empty() or source.has(0):
		error = "工程源码为空、超出 1 MiB 或包含 NUL"
		return {}
	if source.slice(0,3) == PackedByteArray([239,187,191]):
		source = source.slice(3)
	var text := source.get_string_from_utf8()
	if text.to_utf8_buffer() != source:
		error = "请使用 UTF-8 编码"
		return {}
	var cover := bytes(path.path_join("cover.jpg"),COVER_LIMIT) if folder else PackedByteArray()
	return {"title":entry.get("title",path.get_file().get_basename()),"text":text,
		"track":entry.get("track",""), "dependencies":entry.get("dependencies",[]),"cover":cover}


static func _write(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file:
		return false
	var ok := file.store_buffer(data)
	file.flush()
	return ok and file.get_error() == OK


static func _clean(path: String) -> void:
	# Only private transaction folders created here, never recursive cleanup.
	for file in PROJECT_FILES:
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)


func store(info: Dictionary, text: String, cover: PackedByteArray, replace := "", export_dir := "") -> Dictionary:
	error = ""
	var exporting := not export_dir.is_empty()
	var parent := export_dir if exporting else root
	if exporting:
		var selected := ProjectSettings.globalize_path(export_dir).replace("\\","/").simplify_path().to_lower()
		for protected_root in ["res://content",root]:
			var base := ProjectSettings.globalize_path(protected_root).replace("\\","/").simplify_path().to_lower()
			if selected == base or selected.begins_with(base+"/"):
				error = "请在工程库外选择导出目录"
				return {}
	var id := replace
	if exporting or id.is_empty():
		id = "project_%d_%s" % [int(Time.get_unix_time_from_system()*1000),Crypto.new().generate_random_bytes(4).hex_encode()]
	if not valid_id(id) or text.is_empty() or text.to_utf8_buffer().size() > SCORE_LIMIT or cover.is_empty() or cover.size() > COVER_LIMIT:
		error = "工程、封面或标识无效"
		return {}
	if DirAccess.make_dir_recursive_absolute(parent) != OK:
		error = "无法创建工程目录"
		return {}
	var target := parent.path_join(id)
	var temp := parent.path_join(".write_" + id)
	var backup := parent.path_join(".old_" + id)
	var replacing := not replace.is_empty() and not exporting
	if replacing:
		var dir := DirAccess.open(target)
		if not dir or DirAccess.open(parent).is_link(id) or manifest(target,"project").get("id") != id:
			error = "本地原件已移动，请重新导入"
			return {}
		dir.include_hidden = true
		if dir.get_files().size() != 3 or not dir.get_directories().is_empty() or not dir.file_exists("cover.jpg"):
			error = "目录包含非标准内容，已保护原件"
			return {}
	elif DirAccess.dir_exists_absolute(target):
		error = "目标已存在"
		return {}
	var meta := {"schema":1,"kind":"project","id":id,"title":str(info.title).strip_edges().left(80),
		"version":"1.0.0","venue":info.venue,"track":info.track,"duration_s":info.duration_s,
		"dependencies":info.dependencies}
	if meta.title.is_empty() or not valid_dependencies(meta.dependencies) or DirAccess.make_dir_absolute(temp) != OK:
		error = "无法创建工程，请检查标题或写入权限"
		return {}
	if not _write(temp.path_join("manifest.json"),JSON.stringify(meta,"  ").to_utf8_buffer()) or not _write(
		temp.path_join("project.ghall"),text.to_utf8_buffer()) or not _write(temp.path_join("cover.jpg"),cover):
		_clean(temp)
		error = "写入失败，原件未修改"
		return {}
	if replacing and (DirAccess.dir_exists_absolute(backup) or DirAccess.rename_absolute(target,backup) != OK):
		_clean(temp)
		error = "本地目录被占用"
		return {}
	if DirAccess.rename_absolute(temp,target) != OK:
		if replacing:
			DirAccess.rename_absolute(backup,target)
		_clean(temp)
		error = "保存失败，已保留原件"
		return {}
	if replacing:
		_clean(backup)
	meta.path = target
	meta.origin = "export" if exporting else "local"
	return meta
