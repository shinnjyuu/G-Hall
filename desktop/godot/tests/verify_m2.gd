extends SceneTree
## Exercise the actual shell on the Dummy audio device. No native dialogs,
## keyboard injection, clipboard changes, or writes to the player's library.

const App = preload("res://app.tscn")
const Session = preload("res://project_session.gd")
const Registry = preload("res://library/asset_registry.gd")
const Resolver = preload("res://library/asset_resolver.gd")
const Provider = preload("res://library/content_provider.gd")
var app
var sandbox: String
var failures := 0
var checks := 0
var deadline: int


func _initialize() -> void:
	deadline = Time.get_ticks_msec()+60000
	call_deferred("_run")


func _process(_dt: float) -> bool:
	if Time.get_ticks_msec() > deadline:
		push_error("M2 deadline exceeded")
		quit(2)
	return false


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	app._input(event)


func _wait_state(state: int) -> void:
	var until := Time.get_ticks_msec() + 8000
	while app.state != state and Time.get_ticks_msec() < until:
		await process_frame
	check(app.state == state,"arrival in state %d, got %s" % [state,app.state])


func _rendering() -> void:
	check((not app.viewport.use_taa) and app.viewport.msaa_3d==Viewport.MSAA_8X and app.viewport.use_debanding,"concert viewport AA and debanding")
	var stage = app.stage
	var before: int = stage.audio.meter().get("elapsed",0)
	var until := Time.get_ticks_msec()+3000
	while Time.get_ticks_msec() < until and stage.audio.meter().get("elapsed",0) < before+8192:
		await process_frame
	var data: Dictionary = stage.audio.meter()
	check(stage.music.playing and data.playing and data.elapsed>=before+8192,"uninterrupted transport")
	check(data.peak.is_finite() and data.peak.x>0 and data.peak.y>0,"finite stereo")
	check(data.clipped+data.non_finite==0,"no DSP errors")
	print("LIVE ",stage.session.entry.id," elapsed=",data.elapsed," peak=",data.peak,
		" clip=",data.clipped," invalid=",data.non_finite)


func _three(entry: Dictionary) -> void:
	var files := DirAccess.get_files_at(entry.path)
	files.sort()
	check(files == PackedStringArray(["cover.jpg","manifest.json","project.ghall"]),"three files only: "+str(files))
	check(DirAccess.get_directories_at(entry.path).is_empty(),"no nested assets")
	check(Registry.jpeg(entry).size() < 300000 and not Registry.score(entry).is_empty(),"small project with cover")


func _library() -> void:
	var reg = app.registry
	var hub = app.hub
	check(app.state==app.State.HUB and hub.visible and not app.stage,"boot to hub without world")
	check(reg.demos.size()==5 and hub.cards.size()==5 and hub.local_count==0,"demo and personal lists")
	check(reg.assets.size()==17 and reg.steam.entries().is_empty(),"seventeen packs / no Steam dependency")
	check(Registry.texture("not a JPEG".to_utf8_buffer())==null,"invalid cover rejected")
	check(Registry.texture(PackedByteArray([255,216,255,192,0,8,8,255,255,255,255,1]))==null,"oversized cover rejected")
	for entry in reg.demos:
		_three(entry)
		var resolver := Resolver.new(reg)
		resolver.resolve(entry.dependencies)
		check(resolver.missing.is_empty() and resolver.packs.size()=={"abyssal_chimes":11,"air_on_g_transformed":5,"neo_gamelan_ritual":9}.get(entry.id,4),"resolve "+entry.id)
		check(Registry.texture(Registry.jpeg(entry)).get_size()==Vector2(1280,720),"Cycles photo")
	# Missing transitive dependencies, wrong versions, and cycles are local to
	# the resolver. None may recurse indefinitely or register external paths.
	var copy := Registry.new(sandbox.path_join("empty"))
	var venue = copy.assets["venue/golden_hall_v1"]
	var inst = copy.assets["instrument/concert_harp_v1"]
	var resolver := Resolver.new(copy)
	venue.dependencies = [{"kind":"instrument","id":inst.id,"version":inst.version}]
	inst.dependencies = [{"kind":"venue","id":venue.id,"version":venue.version}]
	resolver.resolve([venue])
	check(resolver.missing.size()==2 and resolver.packs.is_empty(),"cycle detection")
	resolver = Resolver.new(copy)
	resolver.resolve([{"kind":"mic","id":"mic_xy_v1","version":"2.0.0"}])
	check(resolver.missing.size()==1,"dependency pin")
	hub.tabs[1].pressed.emit()
	check(hub.page==1 and hub.body.get_child_count()==18,"asset gallery")
	hub.tabs[0].pressed.emit()
	await process_frame
	await process_frame
	check(hub.cards[3].position.is_finite() and hub.cards[3].global_position.y>=hub.cards[0].get_global_rect().end.y and hub.cards[4].get_global_rect().end.x<=app.size.x,"second concert row")
	print("HUB ",hub.cards[0].get_global_rect()," / ",hub.cards[1].get_global_rect())
	check(hub.cards[2].get_global_rect().end.x<=app.size.x and not hub.cards[1].get_global_rect().intersects(hub.cards[2].get_global_rect()),"orchestra card visible")
	check(hub.cards[0].size.x>400 and not hub.cards[0].get_global_rect().intersects(hub.cards[1].get_global_rect()),"card layout")
	var duplicate_button: Button
	for b in hub.body.find_children("*","Button",true,false):
		if b.text=="复制":
			duplicate_button = b
			break
	duplicate_button.pressed.emit()
	check(hub.local_count==1,"duplicate button")
	var local: Dictionary = reg.projects[0]
	_three(local)
	check(local.id!=reg.demos[0].id and Registry.score(local)==Registry.score(reg.demos[0]),"new identity and exact score")
	var exported: Dictionary = reg.copy_project(local,sandbox.path_join("exports"))
	_three(exported)
	check(Registry.jpeg(exported)==Registry.jpeg(local),"portable cover")
	check(reg.copy_project(local,local.path).is_empty(),"reject recursive export into library")
	var stray: String = exported.path.path_join("unused.glb")
	var fake := FileAccess.open(stray,FileAccess.WRITE)
	fake.store_string("never load this")
	fake.close()
	await app.import_project(exported.path)
	check(hub.local_count==2,"folder import")
	DirAccess.remove_absolute(stray)
	await app.import_project(reg.demos[1].path.path_join("project.ghall"))
	check(hub.local_count==3,"score import")
	await app.new_project("四小节样片",reg.demos[0])
	check(hub.local_count==4,"new starter")
	for project in reg.projects:
		_three(project)
	await app.import_project(reg.demos[0].path.path_join("cover.jpg"))
	check(reg.projects.size()==4 and not hub.status.text.is_empty(),"reject non-score input")
	print("LIBRARY builtins=",reg.demos.size()," local=",reg.projects.size()," packs=",reg.assets.size())


func _leave(button := false) -> void:
	var nodes := []
	for obj in [app.stage,app.stage.music,app.stage.audio,app.stage.venue,app.stage.session,
		app.stage.music.stream,app.stage.venue.room_model,app.viewport,app.studio,app.screen]:
		nodes.append(weakref(obj))
	if app.stage.venue.lightmap:
		nodes.append(weakref(app.stage.venue.lightmap))
	if button:
		app.stage.hud.home.pressed.emit()
	else:
		_key(KEY_ESCAPE)
	await _wait_state(app.State.HUB)
	await process_frame
	check(app.hub.visible and app.stage==null and app.viewport==null and not app.curtain.visible,"unload before hub")
	for handle in nodes:
		check(not handle.get_ref(),"released "+str(handle.get_ref()))
	check(app.find_children("*","AudioStreamPlayer",true,false).is_empty(),"no abandoned player")
	check(app.find_children("*","SubViewport",true,false).is_empty(),"no abandoned viewport")


func _studio() -> void:
	var instance: int = app.stage.get_instance_id()
	var player: int = app.stage.music.get_instance_id()
	var stream: int = app.stage.music.stream.get_instance_id()
	var playback: int = app.stage.music.get_stream_playback().get_instance_id()
	var before: int = app.stage.audio.meter().elapsed
	_key(KEY_V)
	check(app.stage.get_instance_id()==instance and app.state==app.State.LIVE,"V has no effect")
	_key(KEY_TAB)
	await process_frame
	await process_frame
	await process_frame
	var desk = app.studio
	check(app.editing and desk.visible and not app.stage.hud.visible,"Studio active")
	check(desk.structure.get_root().get_child_count()==5 and desk.library.get_root().get_child_count()==17,"tree and assets")
	check(desk.editor.gutters_draw_line_numbers and desk.editor.syntax_highlighter!=null,"source editor")
	check(desk.timeline.session==app.stage.session and desk.timeline.music==app.stage.music,"shared session & transport")
	print("STUDIO slot=",desk.slot.get_global_rect()," screen=",app.screen.get_global_rect()," editor=",desk.editor.get_global_rect()," timeline=",desk.timeline.get_global_rect())
	check(desk.slot.size.x>400 and desk.slot.size.y>=180 and app.screen.get_global_rect()==desk.slot.get_global_rect(),"program monitor aligned")
	check(desk.editor.get_global_rect().end.x<=app.size.x and desk.timeline.get_global_rect().end.y<=app.size.y,"docks in frame")
	await _rendering()
	check(desk.timeline.peak.length()>0 and desk.timeline.playhead>0,"live stereo meters & playhead")
	desk.close.emit()
	await process_frame
	check(not app.editing and app.screen.size==app.size and app.stage.hud.visible,"Concert restored")
	check(app.stage.music.stream.get_instance_id()==stream and app.stage.music.get_instance_id()==player,"same audio stream")
	check(app.stage.audio.meter().elapsed>before,"Tab did not reset playback")
	check(app.stage.music.get_stream_playback().get_instance_id()==playback,"same native playback instance")
	app.stage.hud.studio_button.pressed.emit()
	var original: String = desk.editor.text
	desk.editor.text = original.replace("score bpm=", "  invalid bpm=")
	desk.check.pressed.emit()
	check(app._updating and app.stage.music.playing,"isolated background validation")
	while app._updating:
		await process_frame
	print("DIAGNOSTIC ",desk.notice.text)
	check(desk.diagnostic=={"line":3,"column":3,"code":"E_KIND"},"code and exact line/column")
	check(desk.editor.get_caret_line()==2 and desk.editor.get_caret_column()==2,"caret at diagnostic")
	check(app.stage.session.source==original and app.stage.music.stream.get_instance_id()==stream,"invalid source preserved session")
	await _rendering()
	var other := Registry.score(app.registry.demos[1])
	await app.apply_source(other)
	check(app.stage.get_instance_id()==instance and app.stage.session.source==original,"no venue swap via apply")
	var borrowed_stage: int = app.stage.venue.get_instance_id()
	var revised := original.replace("bpm=96","bpm=104")
	desk.editor.text = revised
	await app.apply_source(revised)
	check(app.stage.session.bpm==104 and app.history.has_undo(),"commit validated score")
	app.step_history(false)
	while app._updating:
		await process_frame
	check(app.stage.session.source==original and app.history.has_redo(),"undo")
	app.step_history(true)
	while app._updating:
		await process_frame
	check(app.stage.session.source==revised,"redo")
	check(app.stage.venue.get_instance_id()==borrowed_stage and app.stage.music.get_instance_id()==player,"reuse stage on score edits")
	await app.apply_source(revised,true)
	var saved = app.stage.session.entry
	check(saved.origin=="local" and Registry.score(saved)==revised,"builtin fork on save")
	_three(saved)
	var edited := revised.replace("bpm=104","bpm=98")
	await app.apply_source(edited,true)
	check(app.stage.session.entry.id==saved.id and Registry.score(saved)==edited,"save only local copy")
	check(Registry.score(app.registry.demos[0])==original,"builtin unchanged")
	_three(saved)
	await app.apply_source(other,true)
	check(app.stage.session.entry.id==saved.id and app.stage.session.source==edited,"new venue saved separately, still playing A")
	app.registry.refresh()
	var pending: Dictionary = app.registry.projects[0]
	check(pending.id!=saved.id and Registry.score(pending)==other,"changed venue available from the hub")
	_three(pending)
	_key(KEY_TAB)
	await _rendering()


func _pcm(entry: Dictionary) -> PackedVector2Array:
	var session := Session.new()
	var message := await session.prepare(self,app.registry,entry,Registry.score(entry))
	check(message.is_empty(),"PCM control prepared")
	await session.load_visuals(self)
	var concert = preload("res://concert.tscn").instantiate()
	concert.manual_mix = true
	root.add_child(concert)
	concert.mount(session)
	concert.begin()
	var pb: AudioStreamPlayback = concert.music.stream.instantiate_playback()
	pb.start()
	var frames := PackedVector2Array()
	for i in 96:
		concert.update_camera(i*128.0/48000,128.0/48000)
		frames.append_array(pb.mix_audio(1.0,128))
	pb.stop()
	concert.stop_audio()
	concert.free()
	return frames


func _missing() -> void:
	var source = app.registry.demos[1]
	var path := sandbox.path_join("missing.ghall")
	var file := FileAccess.open(path,FileAccess.WRITE)
	var text := Registry.score(source).replace("pro_studio_v1","gone").replace("concert_harp_v1","lost").replace("mic_xy_v1","absent").replace("concert_harpist_v1","absent_artist")
	file.store_string(text)
	file.close()
	await app.import_project(path)
	var entry: Dictionary
	for item in app.registry.projects:
		if item.title == "missing":
			entry = item
	var control := await _pcm(source)
	var placeholder := await _pcm(entry)
	check(control.size()==12288 and control==placeholder,"matched PCM with moving listener and all visuals missing")
	print("FALLBACK bit-identical stereo frames=",control.size())
	await app.open_project(entry)
	check(app.stage.session.resolver.missing.size()==4,"four absent packs reported")
	check(app.stage.venue.room_model.name=="Placeholder_venue" and app.stage.venue.harp.name=="Placeholder_instrument","placeholder scene")
	app.stage.command("receiver",1)
	check(app.stage.venue.microphones[1].visible,"placeholder mic")
	await _rendering()
	await _leave()


func _run() -> void:
	check(DisplayServer.get_name()=="headless","headless only")
	sandbox = "user://m2_test_"+Crypto.new().generate_random_bytes(6).hex_encode()
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1440,810)
	app = App.instantiate()
	app.project_root = sandbox.path_join("projects")
	root.add_child(app)
	app.set_anchors_preset(Control.PRESET_TOP_LEFT)
	app.size = Vector2(1440,810)
	await process_frame
	await _library()
	# Cancel while asynchronous resource requests may be in flight.
	app.hub.cards[0].pressed.emit()
	check(app.state==app.State.LOADING and app.curtain.visible and not app.stage,"opaque loading curtain before audio")
	await process_frame
	await process_frame
	_key(KEY_ESCAPE)
	await _wait_state(app.State.HUB)
	check(not app.stage and not app.screen,"cancel without late playback")
	# At first mix the venue is ready, and picture and volume share one tween.
	app.hub.cards[1].pressed.emit()
	var inspected := false
	while app.state == app.State.LOADING:
		await process_frame
		if app.stage and app.stage.music.volume_linear > 0.08:
			inspected = true
			check(app.stage.venue.lightmap != null and app.stage.music.playing,"fade after preload")
			check(absf(app.stage.music.volume_linear+app.curtain.modulate.a-1.0)<0.001,"matched picture / gain")
			app.curtain.back.pressed.emit()
			break
	check(inspected,"observed cancellable fade")
	await _wait_state(app.State.HUB)
	check(not app.stage and not app.screen,"cancel entrance and retire playback")
	for i in app.registry.demos.size():
		app.hub.cards[i].pressed.emit()
		await _wait_state(app.State.LIVE)
		check(app.stage.session.entry.id==app.registry.demos[i].id and not app.curtain.visible,"correct presentation")
		check(app.stage.rig.film and app.stage.rig.index==0 and app.stage.receiver == -1,"dolly follows listener")
		check(app.stage.venue.lightmap != null and is_equal_approx(app.stage.music.volume_linear,1.0),"EXR ready, full gain")
		await _rendering()
		if i == 0:
			_key(KEY_H)
			check(app.stage.hud.clean and not app.stage.hud.canvas.visible,"pure concert")
			_key(KEY_H)
			_key(KEY_SPACE)
			check(not app.stage.playing,"pause from keyboard")
			_key(KEY_SPACE)
			await _studio()
		await _leave(i==1)
	await _missing()
	app.free()
	await process_frame
	_cleanup()
	print("M2 ", "PASS" if failures==0 else "FAIL"," checks=",checks," failures=",failures)
	quit(0 if failures==0 else 1)


func _cleanup() -> void:
	for group in ["projects","exports"]:
		var parent := sandbox.path_join(group)
		for folder in DirAccess.get_directories_at(parent):
			var item := parent.path_join(folder)
			for file in Provider.PROJECT_FILES:
				DirAccess.remove_absolute(item.path_join(file))
			DirAccess.remove_absolute(item)
		DirAccess.remove_absolute(parent)
	DirAccess.remove_absolute(sandbox.path_join("missing.ghall"))
	DirAccess.remove_absolute(sandbox)
