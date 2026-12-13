extends SceneTree
## Dummy device only. No physical keystrokes or display server.
const App = preload("res://app.tscn")
const Session = preload("res://project_session.gd")
const Registry = preload("res://library/asset_registry.gd")
const Artist = preload("res://performer_rig.gd")
const Venue = preload("res://venue.gd")
const PACK := "performer/concert_harpist_v1"
var app
var checks := 0
var failures := 0
var started := Time.get_ticks_msec()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	call_deferred("_run")


func _process(_dt: float) -> bool:
	if Time.get_ticks_msec()-started > 60000:
		push_error("M3 deadline exceeded")
		quit(2)
	return false


func _key(code: Key) -> void:
	var input := InputEventKey.new()
	input.keycode = code
	input.pressed = true
	app._input(input)


func _switch(live: bool, button: Button = null) -> void:
	var stage = app.stage
	var before: int = stage.audio.meter().elapsed
	var playback: AudioStreamPlayback = stage.music.get_stream_playback()
	if button:
		button.pressed.emit()
	else:
		_key(KEY_P)
	var until := Time.get_ticks_msec()+2000
	while stage.audio.meter().elapsed < before+8192 and Time.get_ticks_msec()<until:
		await process_frame
	var data: Dictionary = stage.audio.meter()
	check(stage.expressive==live and stage.audio.is_live()==live,"native mode acknowledged")
	check(stage.hud.mode.get_meta("live")==int(live),"HUD mode")
	if app.editing:
		check(app.studio.mode.get_meta("live")==int(live),"Studio mode")
	check(stage.music.get_stream_playback()==playback and data.elapsed >= before+8192,"no seek or new stream")
	check(data.playing and data.clipped+data.non_finite==0 and data.peak.is_finite() and minf(data.peak.x,data.peak.y)>0,"stereo continuous")


func _clock(actor: Artist) -> void:
	var stage = app.stage
	var before: int = stage.music.source_frame
	await create_timer(0.23).timeout
	var frame: int = stage.music.source_frame
	check(frame > before and actor._last_frame == posmod(frame,actor.period),"rig on compensated source clock")
	_key(KEY_SPACE)
	await create_timer(0.08).timeout
	check(stage.music.source_frame == frame and actor._last_frame == posmod(frame,actor.period),"pause freezes pose")
	_key(KEY_SPACE)
	await create_timer(0.09).timeout
	check(stage.music.source_frame>frame,"resume advances without reset")


func _sequential(actor: Artist, live: bool, cues: Array, gestures: Dictionary) -> void:
	# Compare a sequential 60 Hz performance with direct seeks. This catches
	# float drift from converting previous joint poses back to local space.
	var step := roundi(actor.rate / 60.0)
	var next := 0
	var worst := 0.0
	const LOOPS := 6
	for frame in range(0,actor.period*LOOPS,step):
		actor.sample(frame,live)
		while next < LOOPS*cues.size():
			var cue: Dictionary = cues[next % cues.size()]
			var now: int = cue.frame + floori(float(next)/cues.size())*actor.period
			if now > frame+step/2:
				break
			var distance := actor.tip(gestures[cue.note]).distance_to(actor.strings.get(cue.pitch,actor.anchor(cue.pitch)))
			worst = maxf(worst,distance*1000)
			next += 1
	check(next == LOOPS*cues.size() and worst < 0.005,"sequential 60 Hz contacts across six loops")
	print("SEQUENTIAL hits=",next," max_mm=%.5f" % worst)


func _sync(actor: Artist, live: bool) -> void:
	# Measure actual imported terminal joint transforms. Search surrounding
	# 60 Hz frames and compare with the independent native attack table.
	var cues: Array = app.stage.audio.cues(live).filter(func(cue): return cue.source == actor.source)
	var gestures := {}
	for side in actor.HANDS:
		for group in actor.queues[int(live)][side]:
			for hit in group.notes:
				gestures[hit.note] = hit.finger
	_sequential(actor,live,cues,gestures)
	var max_ms := 0.0
	var max_mm := 0.0
	var max_exact := 0.0
	var left := 0
	var right := 0
	var step := actor.rate / 60.0
	for cycle in [0,1]:
		for cue in cues:
			var finger: String = gestures[cue.note]
			var bass: bool = cue.pitch < 60
			check(finger.ends_with("L" if bass else "R"),"register to hand")
			left += int(bass)
			right += int(not bass)
			var frame: int = cycle*actor.period+cue.frame
			var target: Vector3 = actor.strings.get(cue.pitch,actor.anchor(cue.pitch))
			actor.sample(frame,live)
			var exact := actor.tip(finger).distance_to(target)
			max_exact = maxf(max_exact,exact*1000)
			check(exact < 0.00002,"exact onset %s at %d missed by %.4f mm" % [finger,frame,exact*1000])
			var distance := INF
			var error := 0
			for offset in [0,-1,1,-2,2]:
				var now := roundi((roundf(frame/step)+offset)*step)
				if now < 0:
					continue
				actor.sample(now,live)
				var mm := actor.tip(finger).distance_to(target)*1000.0
				if mm < distance-0.002:
					distance = mm
					error = absi(now-frame)
			check(distance < 0.02 and error <= step*0.5+1,"pitch %d finger %s error %.3f mm / %d samples" % [cue.pitch,finger,distance,error])
			max_ms = maxf(max_ms,1000.0*error/actor.rate)
			max_mm = maxf(max_mm,distance)
	check(left>0 and right>0,"both hands")
	actor.sample(0,live)
	var poses := []
	for i in actor.skeleton.get_bone_count():
		poses.append(actor.skeleton.get_bone_global_pose(i))
	# A third of the way through a long score one hand may be resting.
	# Also observe the actual gestures rather than assuming a constant duet.
	var moving := {}
	for frame in [actor.period/3, actor.queues[int(live)].L[0].frame, actor.queues[int(live)].R[0].frame]:
		actor.sample(frame,live)
		for key in ["chest","head","foot_L","hand_R","hand_L"]:
			var id := actor.skeleton.find_bone(key)
			if not actor.skeleton.get_bone_global_pose(id).is_equal_approx(poses[id]):
				moving[key] = true
	for key in ["chest","head","foot_L","hand_R","hand_L"]:
		check(moving.has(key),"animated "+key)
	actor.sample(actor.period*1000,live)
	for i in poses.size():
		check(actor.skeleton.get_bone_global_pose(i).is_equal_approx(poses[i]),"loop stable "+str(i))
	print("SYNC ",app.stage.session.entry.id," live=",live," left=",left," right=",right,
		" max_ms=%.4f max_mm=%.5f onset_mm=%.5f" % [max_ms,max_mm,max_exact])


func _render(entry: Dictionary, principal: String, missing: bool) -> PackedVector2Array:
	var session := Session.new()
	var text := Registry.score(entry)
	if missing:
		text = text.replace(principal,"not_installed")
	var message := await session.prepare(self,app.registry,entry,text,true)
	check(message.is_empty(),"valid player")
	await session.load_visuals(self)
	var venue := Venue.new()
	venue.setup(session)
	var visible_players := session.players.filter(func(p): return p.visual!="not_installed")
	check(venue.performers.size()==visible_players.size(),"only unavailable performers omitted")
	check(session.resolver.missing.has("performer/not_installed")==missing,"missing pack diagnostics")
	var engine := session.engine
	var stream := engine.stream()
	var pb: AudioStreamPlayback = stream.instantiate_playback()
	engine.transport(1,true)
	pb.start()
	var pcm := PackedVector2Array()
	for i in 256:
		pcm.append_array(pb.mix_audio(1.0,128))
	if not missing:
		for live in [true,false]:
			engine.set_live(live)
			pb.mix_audio(1.0,4096)
			var stats: Dictionary = pb.call("benchmark_128",4800)
			check(engine.is_live()==live and stats.p99_ms<1.3,"P99 48k/128")
			check(stats.clipped+stats.non_finite==0 and stats.side_rms>0,"finite stereo")
			print("NATIVE ",entry.id," live=",live," ",JSON.stringify(stats))
	pb.stop()
	venue.free()
	session.discard()
	return pcm


func _run() -> void:
	check(DisplayServer.get_name()=="headless" and AudioServer.get_mix_rate()==48000,"headless 48 kHz")
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1440,810)
	app = App.instantiate()
	app.project_root = "user://m3_test_"+Crypto.new().generate_random_bytes(6).hex_encode()
	root.add_child(app)
	app.set_anchors_preset(Control.PRESET_TOP_LEFT)
	app.size = Vector2(1440,810)
	await process_frame
	check(app.registry.assets.has(PACK),"performer installed")
	for entry in app.registry.demos:
		await app.open_project(entry)
		var stage = app.stage
		check(stage.audio.is_live() and stage.expressive,"default Live")
		var principal: String = stage.session.players[0].visual
		check(stage.venue.performers.size()==stage.session.players.size(),"fully bound cast")
		var actor: Artist = stage.venue.performers[0]
		if principal=="concert_harpist_v1":
			check(stage.session.players[0].id=="alice","bound Alice")
			check(actor.skeleton.get_bone_count()==64 and actor.strings.size()==44,"skin and string counts")
			check(actor.transform.is_equal_approx(stage.venue.harp.transform),"instrument frame")
		else:
			check(actor.role in ["stringist","malletist"] and actor.skeleton.get_bone_count()>=48,"section principal")
		var meshes := actor.skeleton.find_children("*","MeshInstance3D",true,false)
		check(meshes.size()==1 and meshes[0].skin!=null,"imported skinned mesh")
		await _clock(actor)
		stage.set_process(false)
		if principal=="concert_harpist_v1":
			_sync(actor,true)
			_sync(actor,false)
		stage.set_process(true)
		await _switch(false)
		await _switch(true,stage.hud.mode)
		_key(KEY_TAB)
		await process_frame
		app.studio.editor.grab_focus()
		_key(KEY_P)
		check(stage.expressive,"editing P leaves mode intact")
		app.studio.editor.release_focus()
		await _switch(false)
		await _switch(true,app.studio.mode)
		await app.return_home()
		var pcm := await _render(entry,principal,false)
		var fallback := await _render(entry,principal,true)
		check(pcm.size()==32768 and pcm.to_byte_array()==fallback.to_byte_array(),"soloist has no PCM side effects")
		print("NO PLAYER ",entry.id," identical stereo frames=",pcm.size())
	var path: String = app.project_root
	app.free()
	if DirAccess.dir_exists_absolute(path):
		DirAccess.remove_absolute(path)
	print("M3 ", "PASS" if failures==0 else "FAIL", " checks=",checks," failures=",failures)
	quit(0 if failures==0 else 1)
