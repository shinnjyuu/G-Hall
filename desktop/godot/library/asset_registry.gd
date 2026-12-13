extends RefCounted

const Provider = preload("res://library/content_provider.gd")
const BuiltinProvider = preload("res://library/builtin_provider.gd")
const LocalProvider = preload("res://library/local_provider.gd")
const SteamProvider = preload("res://library/steam_provider.gd")

var builtin := BuiltinProvider.new()
var local: LocalProvider
var steam := SteamProvider.new()
var assets := {}
var demos := []
var projects := []


func _init(directory := "user://projects"):
	local = LocalProvider.new(directory)
	refresh()


func refresh() -> void:
	demos.clear()
	projects.clear()
	assets.clear()
	for provider in [builtin,local,steam]:
		for entry in provider.entries():
			if entry.kind == "project":
				if entry.origin == "builtin":
					demos.append(entry)
				else:
					projects.append(entry)
			else:
				var key := str(entry.kind,"/",entry.id)
				if not assets.has(key):
					assets[key] = entry


static func score(entry: Dictionary) -> String:
	return Provider.bytes(entry.path.path_join("project.ghall"),Provider.SCORE_LIMIT).get_string_from_utf8()


static func jpeg(entry: Dictionary) -> PackedByteArray:
	var name := "cover.jpg" if entry.kind == "project" else "preview.jpg"
	return Provider.bytes(entry.path.path_join(name),Provider.COVER_LIMIT)


# An imported cover can be small on disk but huge when decoded. Read the
# frame header first, before handing baseline / progressive JPEG to Image.
static func _bounded_jpeg(data: PackedByteArray) -> bool:
	if data.size() < 4 or data[0] != 0xff or data[1] != 0xd8:
		return false
	var pos := 2
	while pos + 4 < data.size() and data[pos] == 0xff:
		pos += 1
		while pos < data.size() and data[pos] == 0xff:
			pos += 1
		if pos + 3 >= data.size():
			return false
		var marker := data[pos]
		pos += 1
		var count := (data[pos] << 8) | data[pos+1]
		if count < 2 or pos + count > data.size() or marker in [0xda,0xd9]:
			return false
		if marker in [0xc0,0xc1,0xc2] and count >= 8:
			var h := (data[pos+3] << 8) | data[pos+4]
			var w := (data[pos+5] << 8) | data[pos+6]
			return w>0 and h>0 and w<=4096 and h<=4096 and w*h<=9437184
		pos += count
	return false


static func texture(data: PackedByteArray, width := 0) -> Texture2D:
	var image := Image.new()
	if _bounded_jpeg(data) and image.load_jpg_from_buffer(data) == OK:
		if width > 0 and image.get_width() > width:
			image.resize(width,maxi(1,roundi(width*image.get_height()/float(image.get_width()))),Image.INTERPOLATE_BILINEAR)
		return ImageTexture.create_from_image(image)
	return null


func cover(entry: Dictionary) -> PackedByteArray:
	var data := jpeg(entry)
	if _bounded_jpeg(data):
		return data
	return jpeg(demos[0]) if not demos.is_empty() else PackedByteArray()


func copy_project(entry: Dictionary, destination := "") -> Dictionary:
	var info := entry.duplicate(true)
	if destination.is_empty():
		info.title += " · 副本"
	var result := local.store(info,score(entry),cover(entry),"",destination)
	if not result.is_empty() and destination.is_empty():
		refresh()
	return result
