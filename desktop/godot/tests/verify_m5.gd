extends SceneTree
## Run against the staged GLBs, actual native score clock and audio callback.
const Registry = preload("res://library/asset_registry.gd")
const Session = preload("res://project_session.gd")
const Concert = preload("res://concert.tscn")
const RATE := 48000
const BLOCK := 128
const WARMUP := 96 # benchmark_128 includes this many unmeasured callbacks
const AIR := "air_on_g_transformed"
const RITE := "neo_gamelan_ritual"
const SCORES := {
	AIR: {"bars":18,"bpm":50,"packs":5,"seats":{"bowed":12}},
	RITE: {"bars":24,"bpm":120,"packs":9,"seats":{"gamelan":6,"jegog":3,"taiko":3,"gong":2}}
}
const TARGETS := {"gamelan":10,"jegog":8,"taiko":2,"gong":2}
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _optics(stage) -> void:
	var lens := stage.camera.attributes as CameraAttributesPhysical
	check(stage.rig.film and stage.rig.index==0,"default dolly")
	for i in 4:
		stage.rig.choose(false,i,stage.camera)
		stage.rig.apply(stage.camera,0.0,2.0)
		check(is_equal_approx(lens.exposure_aperture,8.0 if i==1 else 11.0),"deep focus fixed shot %d"%i)
	stage.rig.choose(true,0,stage.camera)
	stage.rig.apply(stage.camera,0.0,2.0)
	check(is_equal_approx(lens.exposure_aperture,11.0),"f/11 dolly")


func _podium(stage) -> void:
	var d = stage.venue.conductor
	check(d!=null and stage.session.conductors.size()==1,"conductor on the podium")
	if d==null:
		return
	check(d.skeleton is Skeleton3D and d.skeleton.get_bone_count()>=50,"full armature")
	check(d.position.is_equal_approx(stage.session.conductors[0].pos),"conductor placement")
	check(d.beats==4 and is_equal_approx(d.beat_frames,60.0*RATE/stage.session.bpm),"4/4 beat clock")
	var directions := [Vector2.DOWN,Vector2.LEFT,Vector2.RIGHT,Vector2.UP]
	var tips: Array[Vector3] = []
	d.energy = 0.0
	for beat in stage.session.bars*4:
		var f := roundi(beat*60.0*RATE/stage.session.bpm)
		d.sample(f,true)
		check(d.beat_index==beat%4 and d.cue.is_equal_approx(directions[beat%4]),"beat %d at %d"%[beat,f])
		if beat<4:
			tips.append(d.transform*d.tip("baton"))
	print("M5 baton landmarks ",tips)
	check(tips[0].y<minf(tips[1].y,tips[2].y) and tips[3].y>maxf(tips[1].y,tips[2].y),"baton down and up")
	check(tips[1].x<tips[0].x and tips[2].x>tips[0].x,"baton audience left then right")
	d.sample(d.period,true)
	check(d.beat_index==0 and d.cue==Vector2.DOWN,"loop downbeat")
	var quiet: float = d.tip("baton").y
	var palm: int = d.skeleton.find_bone("hand_L")
	var low: float = d.skeleton.get_bone_global_pose(palm).origin.y
	d.energy = 1.0
	d.sample(roundi(4*d.beat_frames),true)
	var high: float = d.skeleton.get_bone_global_pose(palm).origin.y
	check(high>low+0.1 and d.tip("baton").y<quiet,"forte expands stroke and raises left hand")
	d.sample(d.period-1,true,false)
	check(d.skeleton.get_bone_global_pose(palm).origin.y<high-0.1,"release on final beat")


func _mallets(stage,id: String) -> void:
	var s = stage.session
	var counts := {}
	var worst := 0.0
	var hits := 0
	var seen := {}
	for actor in stage.venue.performers:
		check(not seen.has(actor.source),"unique desk")
		seen[actor.source] = true
		var model: String = s.instruments[actor.source].model
		counts[model] = counts.get(model,0)+1
		check(actor.skeleton is Skeleton3D and actor.period==roundi(s.duration*RATE),"player clock")
		if model=="bowed":
			check(actor.role=="stringist" and actor.tip("bow").is_finite(),"bowed desk")
			continue
		var prop: Node3D = stage.venue.instruments[actor.source]
		var strikes: Array = prop.get_meta("strikes",[])
		check(actor.role==("percussionist" if model=="gong" else "malletist"),"matching player")
		check(strikes.size()==TARGETS[model],"strike surfaces")
		for mesh in prop.find_children("Parked_*","MeshInstance3D",true,false):
			check(not mesh.visible,"spare sticks removed")
		check(prop.find_children("*","MeshInstance3D",true,false).size()>4,"rack geometry")
		for mode in 2:
			var contacts := 0
			if model in ["taiko","gong"]:
				check(not actor.queues[mode].L.is_empty() and not actor.queues[mode].R.is_empty(),"two hands")
			for side in actor.HANDS:
				for strike in actor.queues[mode][side]:
					# Compare to an independent GLB anchor in the world frame.
					var anchor_error := INF
					actor.sample(roundi(strike.frame/800.0)*800,mode==1)
					var tip: Vector3 = actor.to_global(actor.tip("mallet_"+side))
					for p in strikes:
						anchor_error = minf(anchor_error,tip.distance_to(prop.to_global(Vector3(p[0],p[1],p[2]))))
					worst = maxf(worst,maxf(anchor_error,tip.distance_to(actor.to_global(strike.target))))
					contacts += 1
			check(contacts>0 and contacts==s.gestures[mode][actor.source].size(),"one physical hit per event")
			hits += contacts
	check(counts==SCORES[id].seats,"exact instrumentation "+str(counts))
	print("M5 hits=",hits," worst contact mm at 60 Hz=",worst*1000)
	check(worst<0.0001,"all 60 Hz contacts hit rack")


func _advance(pb: AudioStreamPlayback, frames: int) -> void:
	while frames>0:
		var n := mini(frames,4096)
		if pb.mix_audio(1.0,n).size()!=n:
			check(false,"short pre-roll")
			return
		frames -= n


func _performance(stage,id: String) -> void:
	stage.command("receiver",1)
	var pb: AudioStreamPlayback = stage.music.stream.instantiate_playback()
	pb.start()
	var bar: float = RATE*240.0/stage.session.bpm
	var start := roundi(8*bar)
	var finish := roundi(stage.session.bars*bar)
	for live in [true,false]:
		if not live:
			stage.command("mode")
		_advance(pb,start-WARMUP*BLOCK)
		var before: Dictionary = stage.audio.meter()
		check(stage.audio.is_live()==live and before.frame==start-WARMUP*BLOCK,"continuous pre-roll")
		# Exercise the conductor with actual source energy from the meter.
		stage.update_camera(before.frame/float(RATE),1.0/60)
		var d = stage.venue.conductor
		check(d._last_frame==before.frame and d._last_mode==int(live) and d.energy==before.energy and d.energy>0.0,"native frame and power")
		# Isolate the full ensemble while maintaining the complete reverb history.
		# Each callback benchmark consumes 96 real warmup blocks before timing.
		for window in [[8,12],[12,16],[16,stage.session.bars]]:
			var first := roundi(window[0]*bar)
			var last := roundi(window[1]*bar)
			var stop := last-WARMUP*BLOCK if last<finish else last
			var blocks := floori((stop-first)/float(BLOCK))
			var stats: Dictionary = pb.call("benchmark_128",blocks)
			print("M5 ",id," 48k/128 bars ",window[0]+1,"-",window[1]," live=",live," ",JSON.stringify(stats))
			check(stats.blocks==blocks and stats.p99_ms<=1.3,"native P99 <=1.3 ms")
			check(stats.non_finite+stats.clipped==0 and minf(stats.rms_l,stats.rms_r)>0.001 and stats.side_rms>0.0001,"clean active stereo")
			var after: Dictionary = stage.audio.meter()
			check(after.frame==first+blocks*BLOCK,"continuous concert")
			_advance(pb,stop-after.frame)
		var end: Dictionary = stage.audio.meter()
		check(end.playing and end.frame==finish and end.clipped+end.non_finite==0,"whole score clean")
	pb.stop()


func _concert(reg, entry: Dictionary) -> void:
	var s := Session.new()
	var message := await s.prepare(self,reg,entry,Registry.score(entry))
	check(message.is_empty(),"compile "+entry.id+" "+message)
	if not message.is_empty():
		return
	await s.load_visuals(self)
	check(s.resolver.missing.is_empty() and s.visuals.size()==SCORES[entry.id].packs,"all packs resolved")
	var stage = Concert.instantiate()
	stage.manual_mix = true
	root.add_child(stage)
	stage.mount(s)
	stage.begin()
	await process_frame
	for part in s.gestures[0]:
		var start := roundi(12*RATE*240.0/s.bpm)
		var stop := roundi(15*RATE*240.0/s.bpm)
		check(part.any(func(note): return note.frame>=start and note.frame<stop),"every desk contributes to bars 13-15")
	check(stage.audio.is_live() and s.bars==SCORES[entry.id].bars and s.bpm==SCORES[entry.id].bpm and s.meter=="4/4","Live concert")
	check(s.cameras.shots[1].name==("弦乐近景" if entry.id==AIR else "铜片琴近景"),"desk-specific closeup")
	if entry.id==AIR:
		var held: Dictionary = s.gestures[0][0][0]
		check(held.frame==0 and held.release==259200,"one bow through the bar line")
	else:
		for part in s.gestures[0]:
			for rest in [8,16]:
				check(not part.any(func(note): return note.frame>=rest*96000 and note.frame<(rest+1)*96000),"ringing rest")
	check(s.players.size()==s.instruments.size() and stage.venue.performers.size()==s.instruments.size(),"full cast")
	_optics(stage)
	_podium(stage)
	_mallets(stage,entry.id)
	if stage.venue.conductor!=null:
		_performance(stage,entry.id)
	stage.stop_audio()
	stage.free()
	await process_frame


func _run() -> void:
	check(DisplayServer.get_name()=="headless" and AudioServer.get_mix_rate()==RATE,"silent 48 kHz")
	check(ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d")==3 and
		not ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa"),"MSAA 8x, TAA off")
	var reg := Registry.new()
	check(reg.demos.size()==5,"five headline projects")
	check(reg.assets.size()==17,"seventeen independent packs")
	for pack in ["instrument/taiko_drum_v1","instrument/ceremonial_gong_v1","instrument/gamelan_saron_v1","instrument/bamboo_jegog_v1","performer/concert_conductor_v1","performer/concert_malletist_v1"]:
		check(reg.assets.has(pack),"registered "+pack)
	for id in SCORES:
		var matches := reg.demos.filter(func(d): return d.id==id)
		check(matches.size()==1,"project "+id)
		if matches.size()==1:
			await _concert(reg,matches[0])
	print("M5 ","PASS" if failures==0 else "FAIL"," checks=",checks," failures=",failures)
	quit(0 if failures==0 else 1)
