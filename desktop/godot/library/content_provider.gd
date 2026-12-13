extends RefCounted
## All providers publish data, never scripts. Provider identity and filesystem
## roots are assigned locally and cannot be overridden by a project manifest.

const KINDS := ["venue", "instrument", "mic", "performer"]
const SCORE_LIMIT := 1024 * 1024
const COVER_LIMIT := 4 * 1024 * 1024
const PROJECT_FILES := ["manifest.json", "project.ghall", "cover.jpg"]

func entries() -> Array:
	return []


static func bytes(path: String, limit: int) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if not f or f.get_length() > limit:
		return PackedByteArray()
	return f.get_buffer(f.get_length())


static func read_json(path: String, limit := 65536) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(bytes(path,limit).get_string_from_utf8()) == OK and parser.data is Dictionary:
		return parser.data
	return {}


static func valid_id(value: Variant) -> bool:
	return value is String and value.length() <= 64 and value.is_valid_ascii_identifier()


static func valid_dependencies(deps: Variant) -> bool:
	if not deps is Array or deps.size() > 128:
		return false
	for dep in deps:
		if not dep is Dictionary or not valid_id(dep.get("id")) or dep.get("kind") not in KINDS:
			return false
		if not dep.get("version") is String or dep.version.length() > 32:
			return false
	return true


static func manifest(path: String, kind: String) -> Dictionary:
	var data := read_json(path.path_join("manifest.json"))
	if data.get("schema") != 1 or data.get("kind") != kind or not valid_id(data.get("id")):
		return {}
	if not data.get("version") is String or not valid_dependencies(data.get("dependencies")):
		return {}
	if not data.get("title") is String or data.title.strip_edges().is_empty():
		return {}
	if kind == "project":
		if not FileAccess.file_exists(path.path_join("project.ghall")):
			return {}
		for key in ["venue","track"]:
			data[key] = str(data.get(key, "")).left(80)
		data.duration_s = clampf(str(data.get("duration_s",0)).to_float(),0,86400)
	return data


func scan(base: String, kind: String, origin: String) -> Array:
	var result := []
	var dir := DirAccess.open(base)
	if not dir:
		return result
	for folder in dir.get_directories():
		if not valid_id(folder) or dir.is_link(folder):
			continue
		var path := base.path_join(folder)
		var entry := manifest(path, kind)
		if not entry.is_empty() and folder == entry.id:
			entry.path = path
			entry.origin = origin
			result.append(entry)
	return result
