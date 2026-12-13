extends SceneTree
## Headless, single consumer of the native playback. Warm up with the actual
## introduction so resonating notes and all receiver histories reach the tutti.
const Registry = preload("res://library/asset_registry.gd")
const Session = preload("res://project_session.gd")
const Concert = preload("res://concert.tscn")
const RATE := 48000
const QUANTUM := 128
const WARMUP := 96 # GHallAudioStreamPlayback::benchmark_128
const MODELS := {"concert_harp_v1":"pluck","concert_cello_v1":"bowed","tubular_bells_v1":"bell","concert_flute_v1":"flute"}
const PACKS := {"concert_harp_v1":2,"concert_cello_v1":8,"tubular_bells_v1":2,"concert_flute_v1":2}
var max_contact_mm := {}
var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func frame(bar: int) -> int:
	return roundi((bar-1)*RATE*240.0/92.0)


func _layout(stage) -> void:
	var s = stage.session
	check(s.bars==16 and s.bpm==92 and s.meter=="4/4" and s.voices.size()==14,"16 bars at 92 BPM")
	check(stage.expressive and stage.audio.is_live(),"opens Live")
	check(stage.venue.lightmap.get_width()==6144,"hall EXR")
	check(stage.venue.performers.size()==14 and s.players[0].id=="alice" and s.players[0].source==0,"Alice at primary harp")
	check(stage.venue.conductor!=null and s.conductors.size()==1,"conductor on the podium")
	check(stage.venue.instruments.size()==14 and s.instruments.size()==14,"all desks mounted")
	var counts := {}
	var seats := {}
	var scales := {}
	for i in s.instruments.size():
		var item: Dictionary = s.instruments[i]
		var node: Node3D = stage.venue.instruments[i]
		var pos: Vector3 = item.pos
		var key: String = item.visual
		check(item.model==MODELS[key],"native family "+item.id)
		counts[key] = counts.get(key,0)+1
		check(not seats.has(pos) and node.position.is_equal_approx(pos),"unique seat "+item.id)
		seats[pos] = true
		check(node.find_children("*","MeshInstance3D",true,false).size()>=5,"imported mesh "+item.id)
		check(pos.z < -11.455 and pos.z > -20 and absf(pos.x) < 7,"within stage "+item.id)
		var pack: Dictionary = s.visuals["instrument/"+key]
		if pack.anchors.has("height_m"):
			check(absf(pos.y-node.scale.y*pack.anchors.height_m-0.645)<0.0001,"base meets deck "+item.id)
		match key:
			"tubular_bells_v1":
				check(pos.z < -18 and absf(pos.x)<1.5,"raised bells")
			"concert_cello_v1":
				scales[roundi(node.scale.y*100)] = true
				check(pos.z > -14 and (pos.x<0)==(node.scale.y<0.9),"bowed section")
			"concert_flute_v1":
				check(absf(pos.x)<2 and pos.z < -15,"woodwind section")
			"concert_harp_v1":
				check(pos.x < -2 and pos.z < -15,"harp section")
	check(counts==PACKS and scales.size()==4,"2 bells + 8 strings on four desks + 2 flutes + 2 harps")
	for live in [true,false]:
		var heard := {}
		var cues: Array = stage.audio.cues(live)
		for cue in cues:
			if cue.frame >= frame(9) and cue.frame < frame(15):
				heard[cue.source] = true
		check(heard.size()==14,"all fourteen sources have native attacks in bars 9–14")
		print("SCORE live=",live," attacks=",cues.size()," tutti=",heard.size())


func _cast(stage) -> void:
	var s = stage.session
	var actors: Array = stage.venue.performers
	var roles := {"pluck":"harpist","bowed":"stringist","bell":"percussionist","flute":"flutist"}
	var skeleton_ids := {}
	var seats := {}
	var joints := 0
	check(actors.size()==14 and s.players.size()==14,"complete cast")
	check((not ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa")) and
		ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d")==3 and
		ProjectSettings.get_setting("rendering/textures/default_filters/anisotropic_filtering_level")==4,"MSAA 8x / no-blur / 16x anisotropy")
	for actor in actors:
		var i: int = actor.source
		var desk: Node3D = stage.venue.instruments[i]
		var expected: String = roles[s.instruments[i].model]
		var id := "concert_"+expected+"_v1"
		var player: Dictionary = s.players.filter(func(p):return p.source==i)[0]
		check(not seats.has(i) and player.visual==id and actor.role==expected,"unique binding "+player.id)
		seats[i] = true
		var sk: Skeleton3D = actor.skeleton
		var meshes := sk.find_children("*","MeshInstance3D",true,false)
		check(sk.is_inside_tree() and not skeleton_ids.has(sk.get_instance_id()),"independent skeleton "+player.id)
		check(meshes.size()==1 and meshes[0].skin!=null and meshes[0].skin.get_bind_count()>=50,"deforming skin "+player.id)
		skeleton_ids[sk.get_instance_id()] = true
		joints += sk.get_bone_count()
		var data: Dictionary = s.visuals["performer/"+id].anchors
		check(absf(actor.position.y-data.height_m-0.645)<0.0001 and actor.scale.is_equal_approx(Vector3.ONE),"adult anchored to deck")
		for parked in desk.find_children("Parked_*","MeshInstance3D",true,false):
			check(not parked.visible,"hide parked props")
		if actor.role=="harpist":
			var grid: MeshInstance3D = stage.venue.get_node_or_null("FilteredStrings_"+str(i+1))
			check(grid!=null and grid.transform.is_equal_approx(desk.transform) and
				grid.mesh.surface_get_array_len(0)==44*4 and grid.material_override.shader==stage.venue.StrandFilter,"44 filtered string cells")
			var hidden := desk.find_children("*","MeshInstance3D",true,false).filter(func(n):return not n.visible)
			check(hidden.size()==3,"original wire batches do not double render")
		if actor.role=="flutist":
			var flute: Node3D = desk.find_children("Flute_*","MeshInstance3D",true,false)[0]
			var lip := flute.transform*Vector3(-0.267,0.010,0.0915)
			check(lip.distance_to(actor.mouth)<0.002,"embouchure contact")
		for live in [false,true]:
			var cues: Array = s.gestures[int(live)][i]
			check(not cues.is_empty() and cues.all(func(c):return c.source==i and c.release>c.frame),"own native on/off table "+player.id)
			var onset: int = cues[0].frame
			var joint: String = {"stringist":"tip_bow","flutist":"tip_index_L","percussionist":"hand_R","harpist":"hand_L"}[actor.role]
			actor.sample(onset,live)
			var initial := sk.get_bone_global_pose(sk.find_bone(joint))
			var chest := sk.get_bone_global_pose(sk.find_bone("chest"))
			var moving := false
			for cue in cues:
				actor.sample(roundi((cue.frame+cue.release)*0.5),live)
				if not initial.is_equal_approx(sk.get_bone_global_pose(sk.find_bone(joint))):
					moving = true
					break
			check(moving and not chest.is_equal_approx(sk.get_bone_global_pose(sk.find_bone("chest"))),"joint motion and breathing "+player.id)
			actor.sample(onset+3*actor.period,live)
			check(initial.is_equal_approx(sk.get_bone_global_pose(sk.find_bone(joint))),"frame-addressable "+player.id)
			_contacts(actor,cues,live)
	check(skeleton_ids.size()==14 and seats.size()==14,"no shared armatures or missing desks")
	print("CAST skeletons=",skeleton_ids.size()," bones=",joints," MSAA 8x / no TAA / 16x, worst 60 Hz distance mm=",JSON.stringify(max_contact_mm))


func _contacts(actor, cues: Array, live: bool) -> void:
	var error := 0.0
	var targets := {}
	if actor.role=="harpist":
		for side in actor.HANDS:
			for group in actor.queues[int(live)][side]:
				for note in group.notes:
					targets[note.note] = [note.finger,actor.anchor(note.pitch)]
	if actor.role=="percussionist":
		for side in actor.HANDS:
			var strikes: Array = actor.queues[int(live)][side]
			check(not strikes.is_empty(),"both mallets used")
			for hit in strikes:
				targets[hit.note] = ["mallet_"+side,hit.target]
	var directions := {}
	for cue in cues:
		var picture := roundi(cue.frame/800.0)*800
		actor.sample(picture,live)
		if actor.role=="flutist":
			var head: int = actor.skeleton.find_bone("head")
			var delta: Transform3D = actor.skeleton.get_bone_global_pose(head)*actor.skeleton.get_bone_global_rest(head).affine_inverse()
			error = maxf(error,(delta*actor.mouth).distance_to(actor.mouth))
			var key: Vector3 = actor.tip("index_L")
			actor.sample(picture-800,live)
			check(key.distance_to(actor.tip("index_L"))<0.003,"smooth key transition")
		elif actor.role=="stringist":
			var hair: Vector3 = actor.tip("bow")
			var y: float = 0.666*actor.size+actor.lift-0.8
			error = maxf(error,Vector2(hair.y-y,hair.z-0.242*actor.size).length())
			directions[signf(hair.x)] = true
		else:
			var target: Array = targets[cue.note]
			error = maxf(error,actor.tip(target[0]).distance_to(target[1]))
			if actor.role=="percussionist":
				actor.sample(cue.frame-5760,live)
				check(actor.tip(target[0]).z>target[1].z+0.02,"mallet raised")
				actor.sample(cue.frame+7200,live)
				check(actor.tip(target[0]).z>target[1].z+0.02,"mallet rebound")
	if actor.role=="stringist":
		check(directions.has(-1.0) and directions.has(1.0),"alternating bow direction")
	max_contact_mm[actor.role] = maxf(max_contact_mm.get(actor.role,0.0),error*1000)
	check(error<0.0001,"60 Hz contact %s live=%s %.4f mm"%[actor.name,live,error*1000])


func _advance(pb: AudioStreamPlayback, frames: int) -> void:
	while frames > 0:
		var n := mini(4096,frames)
		if pb.mix_audio(1.0,n).size()!=n:
			check(false,"short native read")
			return
		frames -= n


func _performance(stage) -> void:
	stage.command("receiver",1)
	var pb: AudioStreamPlayback = stage.music.stream.instantiate_playback()
	pb.start()
	var blocks := ceili(float(frame(15)-frame(9))/QUANTUM)
	for live in [true,false]:
		if not live:
			stage.command("mode")
		_advance(pb,frame(9)-WARMUP*QUANTUM)
		var before: Dictionary = stage.audio.meter()
		check(stage.audio.is_live()==live and before.frame==frame(9)-WARMUP*QUANTUM,"exact pre-roll")
		var stats: Dictionary = pb.call("benchmark_128",blocks)
		print("TUTTI 48k/128 bars 9–14 live=",live," ",JSON.stringify(stats))
		check(stats.blocks==blocks and stats.p99_ms<=1.3,"native tutti P99")
		check(stats.clipped+stats.non_finite==0 and minf(stats.rms_l,stats.rms_r)>0.001 and stats.side_rms>0.0001,"finite stereo")
		var after: Dictionary = stage.audio.meter()
		check(after.frame==frame(9)+blocks*QUANTUM,"covers entire climax")
		_advance(pb,frame(17)-after.frame)
		var end: Dictionary = stage.audio.meter()
		check(end.frame==frame(17) and end.playing and end.non_finite+end.clipped==0,"whole score clean to seam")
	# Also exercise the default 60 Hz dolly. This wall timer includes Godot's
	# packed-array wrapper. The native timer above measures just the callback.
	stage.command("mode")
	stage.command("receiver",-1)
	_advance(pb,frame(9))
	var times := PackedInt64Array()
	var next_picture := 0
	var pictures := PackedInt64Array()
	for i in blocks:
		if i*QUANTUM>=next_picture:
			var at := frame(9)+i*QUANTUM
			var start_pose := Time.get_ticks_usec()
			stage.update_camera(at/float(RATE),1.0/60.0)
			pictures.append(Time.get_ticks_usec()-start_pose)
			if pictures.size()%60==1:
				for actor in stage.venue.performers:
					check(actor._last_frame==at and actor._last_mode==1,"native source clock "+actor.name)
			next_picture += 800
		var start := Time.get_ticks_usec()
		pb.mix_audio(1.0,QUANTUM)
		times.append(Time.get_ticks_usec()-start)
	pictures.sort()
	print("POSE 14 rigs and camera CPU P99 ms=",pictures[ceili(0.99*pictures.size())-1]*0.001)
	times.sort()
	var p99 := times[ceili(0.99*times.size())-1]*0.001
	var state: Dictionary = stage.audio.meter()
	print("FOLLOW 60 Hz tutti wrapper P99 ms=",p99," elapsed=",state.elapsed," clip=",state.clipped," invalid=",state.non_finite)
	check(p99<=1.3 and state.clipped+state.non_finite==0 and state.peak.is_finite(),"moving climax")
	check(state.elapsed==2*frame(17)+frame(9)+blocks*QUANTUM and stage.audio.is_live(),"two seamless loops and mode changes")
	pb.stop()


func _run() -> void:
	check(DisplayServer.get_name()=="headless" and AudioServer.get_mix_rate()==RATE,"headless at 48 kHz")
	var reg := Registry.new()
	var projects := reg.demos.filter(func(d): return d.id=="abyssal_chimes")
	check(projects.size()==1,"Abyssal Chimes project")
	for id in PACKS:
		check(reg.assets.has("instrument/"+id),"registered "+id)
	for role in ["harpist","stringist","flutist","percussionist"]:
		check(reg.assets.has("performer/concert_"+role+"_v1"),"registered "+role)
	if failures:
		quit(1)
		return
	var entry: Dictionary = projects[0]
	var s := Session.new()
	var message := await s.prepare(self,reg,entry,Registry.score(entry))
	check(message.is_empty(),"compile: "+message)
	if failures:
		quit(1)
		return
	await s.load_visuals(self)
	check(s.resolver.missing.is_empty() and s.visuals.size()==11,"resolve complete orchestra")
	if failures:
		s.discard()
		quit(1)
		return
	var stage = Concert.instantiate()
	stage.manual_mix = true
	root.add_child(stage)
	stage.mount(s)
	stage.begin()
	await process_frame
	_layout(stage)
	_cast(stage)
	_performance(stage)
	stage.stop_audio()
	stage.free()
	await process_frame
	print("M4 ", "PASS" if failures==0 else "FAIL"," checks=",checks," failures=",failures)
	quit(0 if failures==0 else 1)
