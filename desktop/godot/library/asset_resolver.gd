extends RefCounted

const Provider = preload("res://library/content_provider.gd")
const Registry = preload("res://library/asset_registry.gd")

var registry: Registry
var packs := {}
var missing := {}
var _visiting := {}


func _init(catalog: Registry):
	registry = catalog


func resolve(deps: Array) -> void:
	for dep in deps:
		_visit(dep)


func _visit(dep: Dictionary) -> bool:
	var key := str(dep.kind,"/",dep.id)
	var entry: Dictionary = registry.assets.get(key,{})
	if missing.has(key):
		return false
	if entry.is_empty() or entry.version != dep.version or _visiting.has(key):
		missing[key] = "未安装" if entry.is_empty() else "版本不符或依赖循环"
		packs.erase(key)
		return false
	if packs.has(key):
		return true
	_visiting[key] = true
	var valid := true
	for child in entry.dependencies:
		if not _visit(child):
			valid = false
	_visiting.erase(key)
	var files: Dictionary = entry.get("files",{})
	for required in (["model","cameras","light","calibration"] if entry.kind=="venue" else ["model","anchors"]):
		if not files.has(required):
			valid = false
	for role in files:
		if role in ["preview","alternate"]:
			continue
		var name: String = files[role]
		if not name.is_valid_filename() or not FileAccess.file_exists(entry.path.path_join(name)):
			valid = false
	if not valid:
		missing[key] = "缺少文件或依赖"
		return false
	packs[key] = entry
	return true


# Queue all heavy imports together. Drain every request, even when cancelling,
# before allowing another project to open the same resources.
func load_packs(tree: SceneTree, progress: Callable) -> Dictionary:
	var pending := {}
	var ready := {}
	for key in packs:
		var entry: Dictionary = packs[key]
		var data := {}
		for role in entry.files:
			var path: String = entry.path.path_join(entry.files[role])
			if role=="alternate" and (entry.kind!="performer" or not String(entry.files[role]).is_valid_filename()):
				continue
			if role in ["model","light","alternate"]:
				var type := "PackedScene" if role!="light" else "Texture2D"
				if ResourceLoader.exists(path,type) and ResourceLoader.load_threaded_request(path,type) == OK:
					pending[path] = [key,role]
				elif role!="alternate":
					missing[key] = "模型或光照未导入"
			elif role != "preview":
				data[role] = Provider.read_json(path,4*1024*1024)
				if data[role].is_empty():
					missing[key] = "元数据不完整"
		ready[key] = data
	var count := pending.size()
	while not pending.is_empty():
		var remaining := 0.0
		for path in pending.keys():
			var amount := []
			var status := ResourceLoader.load_threaded_get_status(path, amount)
			if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				remaining += 1.0 - float(amount[0]) if not amount.is_empty() else 1.0
				continue
			var job: Array = pending[path]
			pending.erase(path)
			var resource := ResourceLoader.load_threaded_get(path) if status != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE else null
			if resource != null:
				ready[job[0]][job[1]] = resource
			elif job[1]!="alternate":
				missing[job[0]] = "导入资源不可用"
		if progress.is_valid():
			progress.call(1.0 - remaining / count)
		if not pending.is_empty():
			await tree.process_frame
	for key in missing:
		ready.erase(key)
	return ready
