extends SceneTree

# Runs inside Godot, using the actual extension and imported resources.
# No display, input injection, user audio device, or external test framework.
const Registry = preload("res://library/asset_registry.gd")
const Session = preload("res://project_session.gd")
const Rig = preload("res://camera_rig.gd")
const BLOCKS := 4800
const TOLERANCE := 0.0001
var failures := 0
var checked := 0
var deadline: int
const Film = preload("res://negative.gdshader")


func _initialize() -> void:
	deadline = Time.get_ticks_msec() + 60000
	call_deferred("_run")


func _process(_dt: float) -> bool:
	if Time.get_ticks_msec() > deadline:
		push_error("M1 verification timed out")
		quit(2)
	return false


func check(ok: bool, label: String) -> void:
	checked += 1
	if not ok:
		failures += 1
		push_error(label)


func _run() -> void:
	check(DisplayServer.get_name() == "headless", "headless driver required")
	check(AudioServer.get_mix_rate() == 48000, "48 kHz audio")
	check(ProjectSettings.get_setting("rendering/renderer/rendering_method") == "forward_plus", "Forward+ project")
	check(ProjectSettings.get_setting("rendering/rendering_device/driver.windows") == "vulkan", "Vulkan project")
	check(ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units"), "physical units")
	for type in ["GHallEngine","GHallAudioStream","GHallAudioStreamPlayback"]:
		check(ClassDB.class_exists(type), "extension class " + type)
	if failures:
		quit(1)
		return
	var registry := Registry.new()
	var solos := registry.demos.filter(func(d): return d.id in ["vienna_recital","studio_session"])
	check(solos.size()==2,"both stock solo shows")
	for entry in solos:
		var concert = await _stage(registry,entry,true)
		check(concert.music.bus == &"Master" and concert.music.pitch_scale == 1.0, "clean stereo bus")
		check(concert.rig.film and concert.rig.index == 0 and concert.playing, "start on moving dolly")
		check(concert.session.entry.id == entry.id and concert.receiver == -1,"isolated project")
		check(_visuals(concert), "geometry and materials")
		check(_play(concert), "isolated playback")
		check(await _hud(concert), "HUD controls")
		concert.stop_audio()
		concert.free()
		await process_frame
	# Also exercise an actual AudioStreamPlayer on the Dummy audio thread.
	for entry in solos:
		var live = await _stage(registry,entry,false)
		# A benchmark stalls the main loop. The next frame's delta may
		# consume an entire SceneTreeTimer before AudioServer gets a turn.
		var until := Time.get_ticks_msec() + 3000
		while Time.get_ticks_msec() < until:
			await process_frame
			if live.audio.meter().frame >= 8192 and live.clock > 0:
				break
		var data: Dictionary = live.audio.meter()
		check(live.music.playing and data.frame > 0 and live.clock > 0, "AudioServer clock")
		check(data.non_finite + data.clipped == 0 and data.peak.length() > 0.0, "AudioServer signal")
		print("AudioStreamPlayer ",entry.id," frame=",data.frame," peak=",data.peak)
		live.stop_audio()
		live.free()
		await create_timer(0.15).timeout
	print("M1 ", "PASS" if failures==0 else "FAIL", " checks=",checked," failures=",failures)
	quit(0 if failures == 0 else 1)


func _stage(registry,entry,manual: bool):
	var session := Session.new()
	var error := await session.prepare(self,registry,entry,Registry.score(entry))
	check(error.is_empty(),error)
	await session.load_visuals(self)
	check(session.resolver.missing.is_empty(),"resolve all visuals")
	var stage = preload("res://concert.tscn").instantiate()
	stage.manual_mix = manual
	root.add_child(stage)
	stage.mount(session)
	stage.begin()
	await process_frame
	return stage


# Check every imported chart corner against the lightmap texel grid
# calculated from the baked GLB before Godot compression and reordering.
func _check_uv2(v, part: GeometryInstance3D, mesh: Mesh) -> void:
	var uv: PackedVector2Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
	var resolution: int = v.lightmap.get_width()
	var cells := {}
	var max_error := 0.0
	for point in uv:
		var texel := point * resolution
		var cell := texel.round()
		var error := (texel-cell).abs()
		max_error = maxf(max_error,maxf(error.x,error.y))
		cells[int(cell.x)+resolution*int(cell.y)] = true
	var keys := PackedInt32Array(cells.keys())
	keys.sort()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(keys.to_byte_array())
	check(max_error < 0.25 and hash.finish().hex_encode()==v.negative.uv_grid[String(part.name)],
		str(part.name," UV2 changed after import, texel rounding ",max_error))


# Check the material actually selected for drawing, including UV2 and the
# per-instance atlas offsets. Shader parameters are CPU-readable in Dummy.
func _binding(v, part: GeometryInstance3D, mesh: Mesh, mat: BaseMaterial3D, baked: bool) -> void:
	var name := mat.resource_name
	if baked:
		_check_uv2(v, part, mesh)
	var shader := part.material_override as ShaderMaterial
	if name == "Glass":
		var glass := part.material_override as BaseMaterial3D
		check(glass != null and glass.clearcoat_enabled and glass.clearcoat <= 0.05,"VU cover")
		return
	check(shader != null and shader.shader == Film,name+" film shader")
	if not shader:
		return
	check(shader.get_shader_parameter("baked") == baked,name+" baked/static mask")
	check(shader.get_shader_parameter("tiled") == (part is MultiMeshInstance3D),name+" instance mode")
	if baked:
		var format: int = mesh.surface_get_format(0)
		check((format & Mesh.ARRAY_FORMAT_TEX_UV2) != 0,name+" TEXCOORD_1")
		check(shader.get_shader_parameter("lightmap") == v.lightmap,name+" Cycles texture")
	else:
		check(shader.get_shader_parameter("lightmap") == null,name+" no frozen mobile lighting")
	if mat.normal_enabled:
		check(shader.get_shader_parameter("grain") == mat.albedo_texture and
			shader.get_shader_parameter("relief") == mat.normal_texture and
			shader.get_shader_parameter("orm") == mat.roughness_texture,name+" PBR inputs")
	var coat: float = shader.get_shader_parameter("coat")
	check(coat <= 0.06 if name=="Spruce" else coat == 0.0,name+" restrained coat")
	var dry: Vector2 = shader.get_shader_parameter("dry_range")
	var spec: float = shader.get_shader_parameter("specular_level")
	if name in ["Oak","Teak","Walnut","Ash","Maple"]:
		if String(part.name).begins_with("Floor_"):
			check(dry.is_equal_approx(Vector2(0.50,0.66)) and spec>=0.25 and spec<=0.35,name+" floor")
		else:
			check(dry.is_equal_approx(Vector2(0.62,0.82)) and spec>=0.22 and spec<=0.32,name+" millwork")
	elif name in ["Gilt","Bright","Bronze"]:
		check(dry.x>=0.359 and dry.y<=0.541,name+" champagne metal")
	elif name in ["Velvet","Acoustic"]:
		check(dry.is_equal_approx(Vector2(0.86,0.96)) and spec>=0.12 and spec<=0.18,name+" fabric")


func _visuals(c) -> bool:
	var v = c.venue
	var assets := [v.room_model, v.harp, v.microphones[0]]
	var expected := [12 if v.studio else 9, 7, 5]
	check(v.room_model.scale.is_equal_approx(Vector3.ONE), "room scale")
	check(v.harp.position.is_equal_approx(c.audio.items(1)[0].pos), "source origin")
	var receivers: Array = c.audio.items(2)
	for i in receivers.size():
		var mic: Node3D = v.microphones[i]
		check(mic.position.is_equal_approx(receivers[i].pos), "capsule origin")
		var floor_y := 0.645 if not v.studio and i == 0 else 0.0
		var feet := INF
		for part: MeshInstance3D in mic.find_children("Tripod_*","MeshInstance3D",true,false):
			feet = minf(feet, (part.global_transform * part.mesh.get_aabb()).position.y)
		check(absf(feet-floor_y) < TOLERANCE, "tripod floor contact")
	var env: Environment = c.world.environment
	check(c.camera.attributes == v.lens and not v.lens.auto_exposure_enabled,"fixed exposure")
	check(env.tonemap_mode == Environment.TONE_MAPPER_AGX, "AgX")
	check(not env.sdfgi_enabled and not env.ssr_enabled and not env.ssil_enabled, "no repeated bounce")
	check(not env.volumetric_fog_enabled and not env.glow_enabled and env.ambient_light_energy==0, "no haze or bloom")
	check(env.adjustment_enabled and env.adjustment_saturation < 0.93,"film saturation")
	check(c.get_node("Film/Falloff").mouse_filter == Control.MOUSE_FILTER_IGNORE,"vignette below HUD")
	var res := 4096 if v.studio else 6144
	var path: String = v.lightmap.resource_path
	check(v.lightmap.get_size() == Vector2(res,res) and path.ends_with("/light.exr"),"linear EXR dimensions")
	check(FileAccess.get_sha256(path) == v.negative.sha256[".exr"], "baked EXR integrity")
	check(v.negative.backend in ["CUDA","OPTIX"] and v.negative.device=="RTX 4060","Cycles GPU manifest")
	print("Cycles ",path," ",v.lightmap.get_size()," ",v.negative.samples," spp, SHA-256 OK")
	var probes: Array = v.find_children("*","ReflectionProbe",true,false)
	check(probes.size() == (2 if v.studio else 3), "room probes")
	for probe in probes:
		check(probe.box_projection and probe.interior, "box projection")
	var spots: Array = v.find_children("*","SpotLight3D",true,false)
	check(spots.size()==2 and v.find_children("*","OmniLight3D",true,false).is_empty(),"two real-time sources")
	var key := 0
	for lamp in spots:
		if lamp.shadow_enabled and lamp.light_temperature >= 3200 and lamp.light_temperature <= 3800:
			key += 1
		check(lamp.light_cull_mask == (3 if lamp.shadow_enabled else 2),"avoid double lighting")
	check(key == 1,"physical key")
	for i in assets.size():
		var model: Node3D = assets[i]
		var textures := {}
		for part in model.find_children("*","GeometryInstance3D",true,false):
			var mesh: Mesh = part.mesh if part is MeshInstance3D else part.multimesh.mesh
			for surface in mesh.get_surface_count():
				var m := mesh.surface_get_material(surface) as BaseMaterial3D
				_binding(v,part,mesh,m,i==0)
				if not m or not m.normal_enabled:
					continue
				var label := str(model.name,"/",m.resource_name)
				textures[m.resource_name] = true
				check(m.albedo_texture != null and m.normal_texture != null, label+" color and normal")
				check(m.normal_texture.resource_path.ends_with("_normal.jpg"), label+" normal binding")
				check(m.ao_enabled and m.ao_texture != null and m.ao_texture == m.roughness_texture and m.ao_texture == m.metallic_texture,label+" shared ORM")
				check(m.ao_texture.resource_path.ends_with("_orm.jpg"),label+" ORM binding")
				check(m.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED and
					m.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_GREEN and
					m.metallic_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_BLUE, label+" ORM components")
		check(textures.size() == expected[i],str(model.name," PBR count"))
		print("GLB ",model.name," normal + ORM finishes=",textures.size())
	if v.studio:
		return true
	var families := {"SeatsArray":460,"CofferArray":60,"CorbelArray":78,"LustreArray":3,"SconceArray":80}
	var batches: Array = v.room_model.find_children("*","MultiMeshInstance3D",true,false)
	check(batches.size() == 21, "21 instanced material batches")
	for family in families:
		var unique := {}
		for pose: Transform3D in v.instance_poses[family]:
			unique[pose.origin] = true
			check(pose.is_finite() and pose.basis.determinant() > 0.0, family+" pose")
		check(unique.size() == families[family],family+" unique locations")
		var uv_tiles := {}
		for offset in v.negative.offsets[family]:
			uv_tiles[Vector2(offset[0],offset[1])] = true
		check(uv_tiles.size()==families[family],family+" unique lighting tiles")
	var seat_parts := 0
	for batch in batches:
		var name := String(batch.get_parent().name)
		check(batch.multimesh.instance_count == families[name] and batch.multimesh.mesh != null, name+" MultiMesh")
		check(batch.multimesh.use_custom_data, name+" individual atlas tile")
		if name == "SeatsArray":
			seat_parts += 1
	check(seat_parts == 4, "four seat materials")
	print("MultiMesh ",families," seat batches=",seat_parts)
	return true


func _play(c) -> bool:
	var pb: AudioStreamPlayback = c.music.stream.instantiate_playback()
	check(pb is GHallAudioStreamPlayback, "native stream playback")
	pb.start()
	check(pb.is_playing(),"native playback active")
	var energy := Vector2.ZERO
	for n in [1,17,127,128,257,513,2049,4097]:
		var frames := pb.mix_audio(1.0,n)
		check(frames.size() == n, "arbitrary block "+str(n))
		for pair in frames:
			energy += pair*pair
	check(energy.is_finite() and energy.x > 0 and energy.y > 0, "mix_audio returned stereo")
	var stats: Dictionary = pb.call("benchmark_128",BLOCKS)
	print("NATIVE 48k/128 ",c.session.entry.id," ",JSON.stringify(stats))
	check(stats.blocks == BLOCKS and stats.p99_ms <= 1.30, "128 frame native P99")
	check(stats.non_finite == 0 and stats.clipped == 0, "PCM integrity")
	check(stats.rms_l > 0 and stats.rms_r > 0 and stats.side_rms > 0, "nonzero stereo")
	var before: Dictionary = c.audio.meter()
	check(before.elapsed > before.frame, "continuous clock across loop")
	c.command("play")
	pb.mix_audio(1.0,128)
	check(not c.audio.meter().playing and c.audio.meter().frame == before.frame, "pause")
	c.command("play")
	pb.mix_audio(1.0,128)
	check(c.audio.meter().frame == before.frame + 128,"resume")
	var count := 3 if c.venue.studio else 4
	check(c.rig.shots.size() == count,"fixed shot count")
	for i in count:
		c.command("fixed",i)
		c.update_camera(0.0,2.0)
		pb.mix_audio(1.0,128)
		var shot = c.rig.shots[i]
		check(c.camera.position.distance_to(shot.eye) < TOLERANCE, "fixed eye")
		check(absf(c.venue.lens.get_fov()-shot.fov) < 0.01, "physical FOV")
		var lens: CameraAttributesPhysical = c.venue.lens
		var inverse := 120.0 * lens.exposure_aperture * lens.exposure_aperture * lens.exposure_shutter_speed / lens.exposure_sensitivity
		check(absf(inverse-Rig.EXPOSURE_UNITS)<0.001,"constant photographic exposure")
		if i==1:
			check(absf(lens.frustum_focal_length-35.0)<0.01 and lens.exposure_aperture==8.0,"35 mm prime")
			check(absf(lens.frustum_focus_distance - shot.eye.distance_to(shot.aim))<0.001,"focused soloist")
		check(_follows(c), "fixed listener")
	# Simulate a 60 Hz host and continuous 48 kHz output, including the
	# moving section of the director path. At 128 frames that is 6.25
	# callbacks per picture. This second timer includes the Godot wrapper.
	var moving_times := PackedInt64Array()
	var max_delta := 0.0
	var last := Vector2.ZERO
	for i in 3:
		c.command("move",i)
		var offset := 5.0 if i == 2 else 0.0
		c.update_camera(offset,2.0)
		var start: Vector3 = c.camera.position
		for j in range(1,121):
			c.update_camera(offset+j/60.0,1.0/60.0)
			for k in (7 if j % 4 == 0 else 6):
				var tick := Time.get_ticks_usec()
				var pcm := pb.mix_audio(1.0,128)
				moving_times.append(Time.get_ticks_usec()-tick)
				for pair in pcm:
					var change := (pair-last).abs()
					max_delta = maxf(max_delta,maxf(change.x,change.y))
					last = pair
			check(_follows(c), "camera angle and room-local listener")
		check(c.camera.position.distance_to(start)>0.01,"motion "+str(i))
	moving_times.sort()
	var moving_p99 := moving_times[ceili(moving_times.size()*0.99)-1] * 0.001
	check(moving_times.size() == 2250 and moving_p99 <= 1.30, "moving 128 frame P99")
	check(is_finite(max_delta) and max_delta > 0.0, "moving audio")
	print("FOLLOW 60 Hz / 128 frames, blocks=",moving_times.size()," wrapper_p99_ms=",moving_p99," max_delta=",max_delta)
	for i in 3:
		c.command("receiver",i)
		c.update_camera(13.0+i,1.0)
		pb.mix_audio(1.0,1501)
		var m: Dictionary = c.audio.meter()
		check(m.mic==i and m.listener.distance_to(c.venue.microphones[i].position)<TOLERANCE,"preset "+str(i))
		check(c.venue.microphones[i].visible,"active stand")
	c.command("receiver",-1)
	pb.mix_audio(1.0,128)
	check(_follows(c), "resume following")
	var final: Dictionary = c.audio.meter()
	check(final.non_finite == 0 and final.clipped == 0, "pre-limit counters")
	print("Cameras ",count," fixed / 3 moves / 360 pose checks / near-mid-far, pre-limit errors=",final.non_finite," clips=",final.clipped)
	pb.stop()
	return true


func _follows(c) -> bool:
	var m: Dictionary = c.audio.meter()
	return m.mic == -1 and m.listener.distance_to(c.camera.position) < TOLERANCE and m.rotation.distance_to(Rig.listener_angles(c.camera)) < 0.001


func _hud(c) -> bool:
	c.hud.lens.pressed.emit()
	await process_frame
	await process_frame
	check(c.hud.menu_id=="lens" and c.hud.menu.get_child_count()==3+c.rig.shots.size(), "shot menu")
	var rect: Rect2 = c.hud.menu.get_global_rect()
	check(rect.position.y>0 and rect.end.y<=c.hud.canvas.size.y, "menu inside frame")
	c.hud.close_menu()
	c.command("tone")
	check(c.world.environment.tonemap_mode==Environment.TONE_MAPPER_ACES,"ACES comparison")
	c.command("tone")
	c.hud._process(5.0)
	check(c.hud.canvas.modulate.a==0.0,"fade")
	c.command("clean")
	check(not c.hud.canvas.visible, "clean view")
	c.command("clean")
	check(c.hud.canvas.visible,"restore HUD")
	return true
