extends RefCounted
## One validated score, one native handle. A candidate is isolated until commit.

const Provider = preload("res://library/content_provider.gd")
const Registry = preload("res://library/asset_registry.gd")
const Resolver = preload("res://library/asset_resolver.gd")

var entry: Dictionary
var source: String
var engine: GHallEngine
var rooms: Array
var room: Dictionary
var instruments: Array
var mics: Array
var players: Array
var conductors: Array
var gestures := [[],[]]
var voices := {}
var bpm: int
var bars: int
var meter: String
var duration: float
var dependencies := []
var resolver: Resolver
var visuals: Dictionary
var cameras: Dictionary


func prepare(tree: SceneTree, catalog: Registry, info: Dictionary, text: String, revising := false) -> String:
	if text.is_empty() or text.to_utf8_buffer().size() > Provider.SCORE_LIMIT:
		return "1:1 [E_RANGE] 源码为空或超过 1 MiB"
	entry = info
	source = text
	engine = GHallEngine.new()
	var worker := Thread.new()
	var rate := roundi(AudioServer.get_mix_rate())
	# Never call prepare on the control node feeding the current AudioServer.
	if worker.start(engine.prepare.bind(source, rate)) != OK:
		discard()
		return "1:1 [E_PREPARE] 无法启动校验线程"
	while worker.is_alive():
		await tree.process_frame
	var message: String = worker.wait_to_finish()
	if not message.is_empty():
		discard()
		return message
	rooms = engine.items(0)
	room = rooms[0]
	instruments = engine.items(1)
	mics = engine.items(2)
	players = engine.players()
	conductors = engine.items(3)
	# The native event tables cross the language boundary once per mode.
	# Rigs receive only their own source's attacks and release frames.
	if not players.is_empty():
		for mode in 2:
			var parts: Array = gestures[mode]
			parts.clear()
			for i in instruments.size():
				parts.append([])
			for cue in engine.cues(mode == 1):
				parts[cue.source].append(cue)
	_read_score()
	resolver = Resolver.new(catalog)
	var pins := {}
	for dep in info.get("dependencies",[]):
		pins[dep.kind + "/" + dep.id] = dep
	var wanted := {} if revising else pins.duplicate()
	for group in [["venue",rooms],["instrument",instruments],["mic",mics],["performer",players+conductors]]:
		for obj in group[1]:
			var key: String = group[0] + "/" + obj.visual
			if obj.visual.is_empty():
				resolver.missing[group[0] + "/" + obj.id] = "未指定外观"
			elif not wanted.has(key):
				wanted[key] = pins.get(key,{"kind":group[0],"id":obj.visual,"version":"1.0.0"})
	dependencies = wanted.values()
	resolver.resolve(dependencies)
	return ""


func same_stage(other) -> bool:
	return room == other.room and instruments == other.instruments and mics == other.mics and players == other.players and conductors == other.conductors and dependencies == other.dependencies


func load_visuals(tree: SceneTree, progress := Callable()) -> void:
	visuals = await resolver.load_packs(tree,progress)
	var pack: Dictionary = visuals.get("venue/"+room.visual,{})
	cameras = pack.get("cameras",{})
	if cameras.is_empty():
		# An absent mesh must not change the listening path for a stock room.
		var presets = JSON.parse_string(FileAccess.get_file_as_string("res://content/camera_defaults.json"))
		for preset in presets:
			var size: Array = preset.bounds
			if room.pos.is_equal_approx(Vector3(size[0],size[1],size[2])):
				cameras = preset
				break
		if cameras.is_empty():
			cameras = _default_cameras()
	if cameras.stage == "hall" and instruments.size() > 4:
		# Frame the fan from above the front desks, including with placeholder art.
		cameras = cameras.duplicate(true)
		cameras.shots[0] = {"name":"全奏席","eye":[0,3.35,0.2],"aim":[0,3.1,-15.7],"fov":42}
		var closeup: String = {"pluck":"竖琴近景","bowed":"弦乐近景","gamelan":"铜片琴近景"}.get(instruments[0].model,"首席近景")
		cameras.shots[1] = {"name":closeup,"relative":true,"eye":[1.95,1.0,3.18],"aim":[0,0,0],"fov":40}
		cameras.shots[3] = {"name":"后排回望","eye":[0.13,3.08,-17.43],"aim":[0,3.55,2.0],"fov":67}
		cameras.dolly = {"eye":[0.22,3.03,-4.20],"aim":[0,2.32,-15.75],"fov":43}
		cameras.crane = {"center":[0,3.08,-4.4],"sweep":[3.9,1.91,-0.74],"aim":[0,2.48,-15.3],"fov":52}


func _default_cameras() -> Dictionary:
	var eye := [0,minf(room.pos.y*0.6,1.6),room.pos.z*0.32]
	var pos: Vector3 = instruments[0].pos
	var aim := [pos.x,pos.y,pos.z]
	return {"stage":"fallback","shots":[{"name":"全景","eye":eye,"aim":aim,"fov":52}],
		"dolly":{"eye":[0,eye[1],room.pos.z*0.18],"aim":aim,"fov":49},
		"crane":{"center":eye,"sweep":[0.4,0.2,-0.3],"aim":aim,"fov":52},"edit":[0]}


func describe(title: String, track: String) -> Dictionary:
	var venue: Dictionary = resolver.packs.get("venue/"+room.visual,{})
	return {"title":title, "track":track if not track.is_empty() else title,
		"venue":venue.get("title",room.id),"duration_s":duration,"dependencies":dependencies}


func discard() -> void:
	if is_instance_valid(engine) and not engine.is_inside_tree():
		engine.free()
	visuals.clear()


# UI projection only, after successful native validation. Never schedules notes.
func _read_score() -> void:
	var rows := []
	for line in source.split("\n"):
		var words := line.split("//",true,1)[0].replace("\t"," ").replace("\r"," ").replace("\f"," ").strip_edges().split(" ",false)
		if words.is_empty():
			continue
		match words[0]:
			"score":
				var fields := {}
				for item in words.slice(1):
					var field := item.split("=")
					fields[field[0]] = field[1]
				bars = int(fields.bars)
				bpm = int(fields.bpm)
				meter = fields.meter
				var unit := meter.split("/")
				duration = 240.0 * bars * int(unit[0]) / (bpm * int(unit[1]))
			"voice":
				voices[words[1]] = {"detail":" ".join(words.slice(2)), "bars":{}}
			"bar":
				rows.append(words)
	for row in rows:
		voices[row[1]].bars[int(row[2])] = row.slice(4,row.size()-1)
