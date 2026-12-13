extends Node3D

# Godot and the score share metres, +Y up and a -Z forward direction.
const Provider = preload("res://library/content_provider.gd")
const STOCK := preload("res://negative.gdshader")
const StrandFilter = preload("res://harp_strings.gdshader")
const Rig = preload("res://camera_rig.gd")
const PROP_FINISH := {
	"Gilt":"gilt", "Bright":"bright", "Bronze":"bronze", "Velvet":"cloth",
	"Spruce":"spruce", "Rosewood":"rosewood", "Walnut":"wood", "Silver":"metal",
	"Iron":"metal", "Ebony":"black", "Matte":"black"
}
var negative: Dictionary
var lightmap: Texture2D
var _stock := {}

var studio: bool
var source: Vector3
var instruments: Array[Node3D] = []
var microphones: Array[Node3D] = []
var instance_poses := {}
var room_model: Node3D
const Artist = preload("res://performer_rig.gd")
const Conductor = preload("res://conductor_rig.gd")
var conductor: Conductor
const Section = preload("res://section_rig.gd")
var performers: Array[Artist] = []
var harp: Node3D
var environment := Environment.new()
var lens := CameraAttributesPhysical.new()


func setup(session) -> void:
	var visuals: Dictionary = session.visuals
	var room: Dictionary = session.room
	studio = session.cameras.stage == "studio"
	var pack: Dictionary = visuals.get("venue/"+room.visual,{})
	negative = pack.get("calibration",{})
	if negative.is_empty():
		negative = {"finishes":Provider.read_json("res://content/finishes.json"),"emit":{}}
	lightmap = pack.get("light")
	room_model = _model(pack,room.visual,"venue",room.pos)
	source = session.instruments[0].pos
	for i in session.instruments.size():
		var item: Dictionary = session.instruments[i]
		var instrument: Dictionary = visuals.get("instrument/"+item.visual,{})
		var prop := _model(instrument,item.visual,"instrument",room.pos)
		_place(prop,item,false,instrument.get("anchors",{}))
		if instrument.get("anchors",{}).has("strikes"):
			prop.set_meta("strikes",instrument.anchors.strikes)
		instruments.append(prop)
		if instrument.get("anchors",{}).has("strands"):
			_filter_strings(prop,instrument.anchors.strands)
		if harp == null:
			harp = prop
		for player in session.players:
			if player.source != i or instrument.is_empty():
				continue
			var artist: Dictionary = visuals.get("performer/"+player.visual,{})
			if artist.is_empty():
				continue
			var anchors: Dictionary = artist.anchors
			if anchors.get("instrument") != item.visual and item.visual not in anchors.get("instruments",[]):
				continue
			var actor: Artist = Artist.new() if artist.anchors.get("role","harpist") == "harpist" else Section.new()
			actor.name = "Player_"+player.id
			actor.transform = prop.transform
			add_child(actor)
			if actor.setup(artist,session,i,prop):
				performers.append(actor)
			else:
				actor.free()
				session.resolver.missing["performer/"+player.visual] = "骨架或乐器锚点不兼容"
	for podium in session.conductors:
		var key: String = "performer/"+podium.visual
		var asset: Dictionary = visuals.get(key,{})
		if asset.is_empty():
			continue
		var director := Conductor.new()
		director.name = "Conductor_"+podium.id
		director.position = podium.pos
		director.rotation_degrees = Vector3(podium.rot.y,-podium.rot.x,-podium.rot.z)
		add_child(director)
		if director.setup(asset,session,-1,null):
			conductor = director
		else:
			director.free()
			session.resolver.missing[key] = "指挥骨架不兼容"
	for mic in session.mics:
		var receiver: Dictionary = visuals.get("mic/"+mic.visual,{})
		var model := _model(receiver,mic.visual,"mic",room.pos)
		_place(model,mic,true,receiver.get("anchors",{}))
		model.hide()
		microphones.append(model)
	_environment()
	if not lightmap:
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color("bba489")
		environment.ambient_light_energy = 8
		_spot(source + Vector3(-1,3,2),source,750,72,0.17,true)
	elif studio:
		_control_room()
	else:
		_hall()


func show_receiver(index: int) -> void:
	for i in microphones.size():
		microphones[i].visible = index == i


func _place(model: Node3D, item: Dictionary, mic: bool, anchors: Dictionary) -> void:
	model.position = item.pos
	var angles: Vector3 = item.rot
	model.rotation_degrees = Vector3(angles.y, -angles.x + float(anchors.get("yaw_deg",0)), -angles.z)
	var height := model.position.y - (0.645 if not studio and model.position.z < -11.455 else 0.0)
	if not mic:
		# A single bowed-string mesh serves all four desks. Scale around the
		# acoustic anchor so the feet stay on the deck without moving the source.
		var reference := float(anchors.get("height_m",0.0))
		if reference > 0.0:
			model.scale = Vector3.ONE * clampf(height/reference,0.5,1.45)
		return
	# Telescope only the support. Never move or stretch the capsules.
	for child in model.get_children():
		if child.name.begins_with("Tripod_"):
			child.position.y = 1.2 - height
		elif child.name.begins_with("Stem_"):
			child.scale.y = (height - 0.328) / 0.872
			child.position.y = 0.304 * (child.scale.y - 1.0)


func _placeholder(kind: String, bounds: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = "Placeholder_" + kind
	add_child(node)
	# Unlit bronze outlines keep the performer legible without a venue bake.
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color("342727" if kind=="venue" else "d2ab74")
	var body := MeshInstance3D.new()
	if kind == "venue":
		var floor_mesh := PlaneMesh.new()
		floor_mesh.size = Vector2(bounds.x,bounds.z)
		body.mesh = floor_mesh
	else:
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.045 if kind == "mic" else 0.22
		capsule.height = 0.18 if kind == "mic" else 1.4
		body.mesh = capsule
		body.layers = 2
	body.material_override = material
	node.add_child(body)
	return node


func _model(pack: Dictionary, id: String, kind: String, bounds: Vector3) -> Node3D:
	if pack.is_empty():
		return _placeholder(kind,bounds)
	var architecture := kind=="venue"
	var packed: PackedScene = pack.model
	var model := packed.instantiate() as Node3D
	add_child(model)
	model.name = id
	var metadata: Dictionary = pack.get("instances",{})
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var mat := part.mesh.surface_get_material(0) as BaseMaterial3D
		var item := String(part.name)
		var geometry: GeometryInstance3D = part
		var instanced: bool = not metadata.is_empty() and metadata.batches.has(item)
		if instanced:
			var family: String = metadata.batches[item]
			if not instance_poses.has(family):
				instance_poses[family] = _transforms(metadata.transforms[family])
			geometry = _instances(part, instance_poses[family], negative.offsets[family])
		var profile: String = negative.profiles[item] if architecture else PROP_FINISH.get(mat.resource_name,"neutral")
		if id == "concert_cello_v1" and mat.resource_name == "Spruce":
			profile = "wood"
		geometry.material_override = _surface(mat,profile,architecture,instanced)
		geometry.layers = 1 if architecture else 2
		geometry.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return model


# The 44 tapered cylinders remain available in the GLB and in legacy packs.
# In concert use one contiguous, depth-tested surface per harp. Adjacent
# cells share the same boundary in space and the shader integrates their
# actual width. No second set of wires or shadows across a player's face.
func _filter_strings(prop: Node3D, rows: Array) -> void:
	if rows.size()<2:
		return
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var params := PackedVector2Array()
	var indices := PackedInt32Array()
	var pitch: float = rows[1].x-rows[0].x
	if pitch<=0:
		return
	for i in rows.size():
		var strand: Dictionary = rows[i]
		for edge in 2:
			var neighbor: Dictionary = rows[clampi(i+2*edge-1,0,rows.size()-1)]
			var x: float = strand.x+pitch*(edge-0.5)
			for end in 2:
				var key := "bottom" if end==0 else "top"
				var y: float = (strand[key]+neighbor[key])*0.5-1.2
				vertices.append(Vector3(x,y,strand.z0 if end==0 else strand.z1))
				normals.append(Vector3.BACK)
				uv.append(Vector2(i+edge,end))
				params.append(Vector2(2*strand.radius/pitch,["Gut","Ruby","Indigo"].find(strand.finish)))
		for k in [0,1,2,2,1,3]:
			indices.append(4*i+k)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = params
	arrays[Mesh.ARRAY_INDEX] = indices
	var grid := ArrayMesh.new()
	grid.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var filter := ShaderMaterial.new()
	filter.shader = StrandFilter
	var screen := MeshInstance3D.new()
	screen.name = "FilteredStrings_"+str(instruments.size())
	screen.mesh = grid
	screen.material_override = filter
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	screen.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	screen.layers = 2
	screen.transform = prop.transform
	add_child(screen)
	for part: MeshInstance3D in prop.find_children("*","MeshInstance3D",true,false):
		if part.mesh.surface_get_material(0).resource_name in ["Gut","Ruby","Indigo"]:
			part.hide()


func _surface(mat: BaseMaterial3D, profile: String, baked: bool, tiled: bool) -> Material:
	var key := mat.resource_name
	var id := str(mat.get_instance_id(),"/",profile,"/",baked,"/",tiled)
	if _stock.has(id):
		return _stock[id]
	var spec: Dictionary = negative.finishes[profile]
	if key in ["Gut","Ruby","Indigo"]:
		spec = {"rough":[0.60,0.72],"metal":0.08,"spec":0.18}
	if profile == "glass":
		# Keep the transparent VU cover on the alpha pass. Opaque surfaces
		# never write ALPHA and retain depth prepass and shadow casting.
		var pane := mat.duplicate() as BaseMaterial3D
		pane.clearcoat_enabled = true
		pane.clearcoat = spec.coat
		pane.clearcoat_roughness = 0.39
		pane.metallic_specular = spec.spec
		pane.metallic = 0.0
		pane.roughness = 0.28
		_stock[id] = pane
		return pane

	var result := ShaderMaterial.new()
	result.resource_name = key
	result.shader = STOCK
	var color := mat.albedo_color.srgb_to_linear()
	if spec.has("color"):
		color = Color(spec.color).srgb_to_linear()
	var tint: Array = spec.get("tint",[1.0,1.0,1.0])
	var light := Vector3.ZERO
	if negative.emit.has(key):
		var hue := mat.emission.srgb_to_linear()
		light = Vector3(hue.r,hue.g,hue.b) * float(negative.emit[key])
	result.set_shader_parameter("reflectance",Vector3(color.r*tint[0],color.g*tint[1],color.b*tint[2]))
	result.set_shader_parameter("filament",light)
	result.set_shader_parameter("exposure_units",Rig.EXPOSURE_UNITS)
	result.set_shader_parameter("specular_level",float(spec.spec))
	result.set_shader_parameter("metal",float(spec.get("metal",mat.metallic)))
	result.set_shader_parameter("coat",float(spec.get("coat",0.0)))
	result.set_shader_parameter("dry_range",Vector2(spec.rough[0],spec.rough[1]))
	result.set_shader_parameter("baked",baked)
	result.set_shader_parameter("tiled",tiled)
	if baked:
		result.set_shader_parameter("lightmap",lightmap)
	if mat.albedo_texture:
		result.set_shader_parameter("grain",mat.albedo_texture)
	if mat.emission_texture:
		result.set_shader_parameter("display_map",mat.emission_texture)
	result.set_shader_parameter("has_orm",mat.roughness_texture != null)
	if mat.roughness_texture:
		result.set_shader_parameter("orm",mat.roughness_texture)
	if mat.normal_enabled:
		result.set_shader_parameter("relief",mat.normal_texture)
		result.set_shader_parameter("micro_normal",mat.normal_scale * 0.65)
	_stock[id] = result
	return result


# Keep one authoritative transform per physical object, shared by its
# material batches. The headless renderer cannot read GPU transforms back.
func _transforms(rows: Array) -> Array[Transform3D]:
	var poses: Array[Transform3D] = []
	for i in rows.size():
		var row: Array = rows[i]
		var p: Array = row[0]
		var r: Array = row[1]
		var s: Array = row[2]
		var rotation_q := Quaternion(r[0], r[1], r[2], r[3]).normalized()
		var basis_local := Basis(rotation_q) * Basis.from_scale(Vector3(s[0], s[1], s[2]))
		poses.append(Transform3D(basis_local, Vector3(p[0], p[1], p[2])))
	return poses


func _instances(prototype: MeshInstance3D, poses: Array[Transform3D], offsets: Array) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = prototype.mesh
	batch.instance_count = poses.size()
	for i in poses.size():
		batch.set_instance_transform(i, poses[i])
		batch.set_instance_custom_data(i, Color(offsets[i][0],offsets[i][1],0.0,1.0))
	var output := MultiMeshInstance3D.new()
	output.multimesh = batch
	output.transform = prototype.transform
	var parent := prototype.get_parent()
	var batch_name := prototype.name
	prototype.free()
	output.name = batch_name
	parent.add_child(output)
	return output


func _environment() -> void:
	var env := environment
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("130f0e")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.ambient_light_energy = 0.0
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.adjustment_enabled = true
	env.adjustment_saturation = 0.89 if studio else 0.84
	env.adjustment_contrast = 1.045
	lens.auto_exposure_enabled = false
	lens.frustum_near = 0.035
	lens.frustum_far = 94.0
	lens.exposure_shutter_speed = 48.0
	# All diffuse fill and contact occlusion are baked. No screen-space
	# bounce, additive glow, ambient haze or duplicate realtime room lights.
	env.sdfgi_enabled = false
	env.ssr_enabled = false
	env.ssil_enabled = false
	env.glow_enabled = false
	env.volumetric_fog_enabled = false


func _probe(center: Vector3, span: Vector3, height: float) -> void:
	var probe := ReflectionProbe.new()
	probe.position = center
	probe.size = span
	probe.origin_offset.y = height - center.y
	probe.interior = true
	probe.box_projection = true
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.cull_mask = 1  # Avoid freezing the movable harp and microphones.
	probe.blend_distance = 0.6
	probe.intensity = 0.36 if studio else 0.43
	probe.max_distance = 15.0 if studio else 58.0
	add_child(probe)


func _spot(at: Vector3, target: Vector3, watts: float, angle: float, radius: float, key: bool) -> void:
	var light := SpotLight3D.new()
	light.position = at
	light.basis = Basis.looking_at(target - at)
	light.light_temperature = 3550 if key else 3350
	# White balance the tungsten source to the same RGB ratios as Cycles.
	var tint := light.get_correlated_color().srgb_to_linear()
	var gain := maxf(1.0,0.736/tint.b)
	light.light_color = Color(1.0/gain,0.892/(tint.g*gain),0.736/(tint.b*gain)).linear_to_srgb()
	light.light_intensity_lumens = watts * 0.5 * Rig.EXPOSURE_UNITS * gain
	light.spot_angle = angle*0.5
	light.spot_angle_attenuation = 0.72
	light.spot_range = maxf(at.distance_to(target)*2.65,4.0)
	light.light_size = radius
	light.light_specular = 0.62 if key else 0.42
	light.shadow_enabled = key
	light.shadow_bias = 0.018
	light.shadow_normal_bias = 0.42
	light.shadow_blur = 1.28
	light.light_bake_mode = Light3D.BAKE_DISABLED
	# The second source is already baked into the walls. Recreate its rim
	# only on moving instruments and capsules, never on the room again.
	light.light_cull_mask = 3 if key else 2
	add_child(light)


func _hall() -> void:
	_spot(Vector3(-3.15,9.645,-12.7),Vector3(0,1.845,-15.2),negative.key_watts,35,0.22,true)
	_spot(Vector3(3.6,6.45,-17.94),Vector3(0,1.8,-15.2),2550,37,0.23,false)
	# Additional light reaches only the orchestra, not the baked hall.
	if instruments.size() > 4:
		for side in [-1.0,1.0]:
			_spot(Vector3(3.3*side,6.0,-11.6),Vector3(3.6*side,1.5,-14.2),1650,72,0.35,false)
		_spot(Vector3(0,6.7,-15.5),Vector3(0,2.0,-18.1),1250,56,0.26,false)
	_probe(Vector3(0,8.9,-16.5),Vector3(19,17.8,16.5),3.15)
	_probe(Vector3(0,8.9,0),Vector3(19,17.8,18),4.0)
	_probe(Vector3(0,8.9,16),Vector3(19,17.8,17),5.2)


func _control_room() -> void:
	_spot(Vector3(0.75,3.13,2.87),Vector3(1.81,1.2,1.68),negative.key_watts,86,0.085,true)
	_spot(Vector3(-1.62,2.37,2.84),Vector3(1.81,1.2,1.68),76,80,0.35,false)
	_probe(Vector3(0,1.75,-1.85),Vector3(6,3.5,4.3),1.45)
	_probe(Vector3(0,1.75,1.85),Vector3(6,3.5,4.3),1.8)
