extends SceneTree
## A single sample-addressed exposure of the actual stage. No camera or GPU
## readback is required. Blender consumes the transforms in render_ensemble.py.
const Registry = preload("res://library/asset_registry.gd")
const Session = preload("res://project_session.gd")
const Concert = preload("res://concert.tscn")
const OUTPUT := "D:/dev/tmp/ghall-r20"
const FRAME := 1164000 # 24.25 s, bar ten of Abyssal Chimes


func _initialize() -> void:
	call_deferred("_capture")


func _matrix(x: Transform3D) -> Array:
	var b := x.basis
	return [[b.x.x,b.y.x,b.z.x,x.origin.x],[b.x.y,b.y.y,b.z.y,x.origin.y],
		[b.x.z,b.y.z,b.z.z,x.origin.z],[0,0,0,1]]


func _snapshot(a) -> Dictionary:
	var joints := {}
	var sk: Skeleton3D = a.skeleton
	for i in sk.get_bone_count():
		var name := String(sk.get_bone_name(i))
		joints[name] = _matrix(sk.get_bone_global_pose(i)*sk.get_bone_global_rest(i).affine_inverse())
	var skin: MeshInstance3D = sk.find_children("*","MeshInstance3D",true,false)[0]
	var colors := {}
	var woven := 0
	var tris := 0
	for i in skin.mesh.get_surface_count():
		var base := skin.mesh.surface_get_material(i) as BaseMaterial3D
		var paint := skin.get_surface_override_material(i) as BaseMaterial3D
		tris += int(skin.mesh.surface_get_array_index_len(i)/3.0)
		if paint:
			if base.resource_name in ["Midnight crepe","Silk selvedge","Chestnut","Auburn"]:
				if paint.normal_enabled and paint.normal_texture!=null and paint.vertex_color_use_as_albedo:
					woven += 1
			var c := paint.albedo_color.srgb_to_linear()
			colors[base.resource_name] = [c.r,c.g,c.b]
	return {"role":a.role,"alternate":a.alternate,"transform":_matrix(a.transform),
			"bones":joints,"colors":colors,"triangles":tris,"woven":woven,"frame":a._last_frame}


func _capture() -> void:
	if DisplayServer.get_name()!="headless":
		quit(1)
		return
	var reg := Registry.new()
	var entry: Dictionary = reg.demos.filter(func(d):return d.id=="abyssal_chimes")[0]
	var s := Session.new()
	var message := await s.prepare(self,reg,entry,Registry.score(entry))
	if not message.is_empty():
		push_error(message)
		quit(1)
		return
	await s.load_visuals(self)
	var stage = Concert.instantiate()
	stage.manual_mix = true
	root.add_child(stage)
	stage.mount(s)
	stage.begin()
	await process_frame
	var pb: AudioStreamPlayback = stage.music.stream.instantiate_playback()
	pb.start()
	var at := 0
	while at<FRAME:
		var n := mini(4096,FRAME-at)
		if pb.mix_audio(1.0,n).size()!=n:
			push_error("Short read")
			quit(1)
			return
		at += n
		if at>=FRAME-48000:
			stage.update_camera(at/48000.0,n/48000.0)
	pb.stop()
	var cast := []
	for actor in stage.venue.performers:
		var item := _snapshot(actor)
		var prop: Node3D = stage.venue.instruments[actor.source]
		item.instrument = s.instruments[actor.source].visual
		item.desk = _matrix(prop.transform)
		item.adjust = {}
		for part in prop.find_children("*","MeshInstance3D",true,false):
			item.adjust[part.name] = _matrix(prop.transform.affine_inverse()*part.global_transform) if part.visible else null
		cast.append(item)
	cast.append(_snapshot(stage.venue.conductor))
	var variants := cast.filter(func(it):return it.alternate).size()
	var tris := 0
	var joints := 0
	for item in cast:
		tris += item.triangles
		joints += item.bones.size()
	var valid := cast.size()==15 and variants==7 and joints==817 and tris<1000000
	# Probe both heel transforms along the path as well as on beat landmarks.
	var director = stage.venue.conductor
	var rig: Skeleton3D = director.skeleton
	for i in 64:
		director.sample(roundi(director.beat_frames*i/16.0),true)
		for key in ["foot_L","foot_R"]:
			var index := rig.find_bone(key)
			var heel := rig.get_bone_global_pose(index)
			if not heel.is_equal_approx(rig.get_bone_global_rest(index)):
				push_error("Foot drift on the rostrum "+key)
				valid = false
	for item in cast:
		if item.woven!=4 or item.frame!=FRAME:
			push_error("Material or pose mismatch %s textures=%d frame=%d" % [item.role,item.woven,item.frame])
			valid = false
	print("R20 frame=",at," cast=",cast.size()," alternates=",variants," joints=",joints," triangles=",tris)
	if valid:
		DirAccess.make_dir_recursive_absolute(OUTPUT)
		var output := FileAccess.open(OUTPUT+"/ensemble.json",FileAccess.WRITE)
		if output:
			output.store_string(JSON.stringify({"frame":at,"cast":cast}))
			output.close()
		else:
			push_error("Could not write snapshot under "+OUTPUT)
			valid = false
	else:
		push_error("Unexpected cast, missing variant or over budget")
	stage.stop_audio()
	stage.free()
	await process_frame
	quit(0 if valid else 1)
