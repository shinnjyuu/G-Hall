extends Node3D
## One rig per bound source. Only the native plan decides when a note begins.
## All coordinates below are in the soundboard's metre / Y-up frame.
const HANDS := ["L","R"]
const FINGERS := ["ring","middle","index","thumb"]
const PIN := 1.0 / 120.0
var skeleton: Skeleton3D
var rate: int
var period: int
var source: int
var role := "harpist"
var alternate := false
var _character := 0.0
var _offset_phase := 0.0
var strings := {}
var queues := []
var _bones := {}
var _rest := {}
var _last_frame := -1
var _last_mode := -1
var _last_looped := false


func setup(pack: Dictionary, session, instrument: int, prop: Node3D) -> bool:
	source = instrument
	# Select one complete cut before instantiating. Neither a second skeleton
	# nor a hidden copy of the costume runs in the scene.
	alternate = source>=0 and source%2==1 and pack.has("alternate")
	_character = sin(2.399963*source + 0.27)
	_offset_phase = fposmod(source*2.399963,TAU)
	var asset: PackedScene = pack.alternate if alternate else pack.model
	var model: Node3D = asset.instantiate()
	add_child(model)
	var rigs := model.find_children("*","Skeleton3D",true,false)
	if rigs.is_empty():
		return false
	skeleton = rigs[0]
	for joint in skeleton.get_bone_count():
		var key := String(skeleton.get_bone_name(joint))
		_bones[key] = joint
		_rest[key] = skeleton.get_bone_global_rest(joint)
	for key in ["spine","chest","head","foot_L"]:
		if not _bones.has(key):
			return false
	role = pack.anchors.get("role","harpist")
	for side in HANDS:
		var required := ["upper","lower","hand"]
		if role == "harpist":
			for digit in FINGERS:
				required.append_array([digit,digit+"2","tip_"+digit])
		elif role in ["stringist","flutist"]:
			required.append_array(["index","middle","ring","little"])
		for joint in required:
			if not _bones.has(joint+"_"+side):
				return false
	if not _fit(pack.anchors,prop):
		return false
	for mesh: MeshInstance3D in model.find_children("*","MeshInstance3D",true,false):
		mesh.layers = 2
		mesh.extra_cull_margin = 0.75
		mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		# Keep every skinned PBR surface, including matte cloth, skin and brass.
		for idx in mesh.mesh.get_surface_count():
			var mat := mesh.mesh.surface_get_material(idx) as BaseMaterial3D
			if mat and mat.metallic < 0.5:
				var dry := mat.duplicate() as BaseMaterial3D
				dry.metallic_specular = 0.14 if mat.resource_name == "Porcelain" else 0.19
				# Deterministic seat variations without cloning the skin or mesh.
				if mat.resource_name in ["Auburn","Chestnut"]:
					dry.albedo_color *= Color(1,1,1).lerp(Color(0.45,0.56,0.68), (maxi(source,0)*7%11)*0.1)
				elif mat.resource_name in ["Midnight crepe","Silk selvedge"]:
					var tint := Color(0.61,0.84,1) if source%3==1 else Color(1,0.76,0.68)
					if role=="stringist" and alternate:
						# Restrained jewel tones; keep the original silk/crepe ratio.
						var dye: Color = [Color("392634"), Color("142939"), Color("421d28"),
								Color("1b3330")][(source >> 1) % 4]
						dry.albedo_color = dye.lightened(.057) if mat.resource_name=="Silk selvedge" else dye
					else:
						dry.albedo_color *= Color.WHITE.lerp(tint,0.48+0.32*_character)
				elif mat.resource_name in ["Porcelain","Rose","Contour"]:
					dry.albedo_color *= Color(1,1,1).lerp(Color(0.73,0.59,0.54), (maxi(source,0)*3%11)*0.1)
				mesh.set_surface_override_material(idx,dry)
	bind_score(session)
	return true


func _fit(data: Dictionary, _prop: Node3D) -> bool:
	for strand in data.get("strings",[]):
		var v: Array = strand.pos
		strings[int(strand.midi)] = Vector3(v[0],v[1],v[2])
	return not strings.is_empty()


func bind_score(session) -> void:
	rate = session.engine.meter().rate
	period = roundi(session.duration * rate)
	queues.clear()
	for live in [false,true]:
		var hands := {"L":[],"R":[]}
		var groups := {}
		for raw in session.gestures[int(live)][source]:
			var cue: Dictionary = raw.duplicate()
			var side := "L" if cue.pitch < 60 else "R"
			var key: int = cue.nominal * 2 + int(side == "R")
			if not groups.has(key):
				groups[key] = {"frame":cue.frame,"end":cue.frame,"notes":[],"offset":Vector3.ZERO}
				hands[side].append(groups[key])
			groups[key].notes.append(cue)
			groups[key].end = maxi(groups[key].end,cue.frame)
		for side in HANDS:
			for group in hands[side]:
				var notes: Array = group.notes
				notes.sort_custom(func(a,b): return a.pitch < b.pitch)
				# For an octave spread use ring / index / thumb. The middle
				# finger alone cannot span the low fifth on Mira's last chord.
				var fingering := FINGERS
				if notes.size()==3 and notes[2].pitch-notes[0].pitch>=11:
					fingering = ["ring","index","thumb"]
				for i in notes.size():
					var cue: Dictionary = notes[i]
					var digit: String = fingering[mini(3,i + int(notes.size() < 3))]
					cue.finger = digit + "_" + side
					cue.target = anchor(cue.pitch)
					group.offset += (cue.target - _rest["tip_"+cue.finger].origin) / notes.size()
				if notes.size()>1:
					_fit_chord(group)
		queues.append(hands)
	_last_frame = -1
	sample(0,session.engine.is_live())


# Move the wrist into the intersection of all finger reach spheres once
# at bind time. Shorter distances are taken up at the interphalangeal joint.
func _fit_chord(group: Dictionary) -> void:
	for iteration in 8:
		for note in group.notes:
			var knuckle: Vector3 = _rest[note.finger].origin
			var reach := knuckle.distance_to(_rest["tip_"+note.finger].origin)
			var delta: Vector3 = knuckle+group.offset-note.target
			group.offset += delta.limit_length(reach)-delta


func anchor(pitch: int) -> Vector3:
	# An accidental operates a pedal on a diatonic string. Use the lower
	# neighbour on a tie, and the nearest end string outside this harp's range.
	var nearest: int = strings.keys()[0]
	for key in strings:
		if absi(pitch-key) < absi(pitch-nearest):
			nearest = key
	return strings[nearest]


func tip(finger: String) -> Vector3:
	return skeleton.get_bone_global_pose(_bones["tip_"+finger]).origin


func _pose(key: String, rotation: Basis, point: Vector3) -> void:
	skeleton.set_bone_global_pose(_bones[key], Transform3D(rotation * _rest[key].basis,point))


func _limb(key: String, child: String, a: Vector3, b: Vector3) -> void:
	var axis: Vector3 = _rest[child].origin - _rest[key].origin
	_pose(key,Basis(Quaternion(axis.normalized(),(b-a).normalized())),a)


func _arm(side: String, wrist: Vector3, sign_z: float, turn := Basis.IDENTITY) -> void:
	var upper := "upper_"+side
	var lower := "lower_"+side
	var hand := "hand_"+side
	var shoulder := skeleton.get_bone_global_pose(_bones[upper]).origin
	var a: float = _rest[upper].origin.distance_to(_rest[lower].origin)
	var b: float = _rest[lower].origin.distance_to(_rest[hand].origin)
	var axis := (wrist-shoulder).normalized()
	var d := clampf(wrist.distance_to(shoulder),absf(a-b)+0.001,a+b-0.001)
	var h := (a*a-b*b+d*d)/(2*d)
	# Gravity relaxes the elbow. Transport the bind-pose bend around the
	# shoulder, avoiding a pole flip when a low bow stroke is near vertical.
	var pole := Vector3(0.12,-1,sign_z*0.44).slide(axis).normalized()
	if sign_z == 0:
		# Other instruments: bend towards the elbow in the imported bind pose.
		var rest_axis: Vector3 = (_rest[hand].origin-_rest[upper].origin).normalized()
		var bend: Vector3 = (_rest[lower].origin-_rest[upper].origin).slide(rest_axis)
		var transported := Quaternion(rest_axis,axis)*bend.normalized()
		var down := Vector3.DOWN.slide(axis)
		pole = (transported+down*(0.43+0.07*_character)).normalized()
	var elbow := shoulder + axis*h + pole*sqrt(maxf(a*a-h*h,0.0))
	if sign_z != 0:
		wrist = shoulder + axis*d
	_limb(upper,lower,shoulder,elbow)
	_limb(lower,hand,elbow,wrist)
	_pose(hand,turn,wrist)


func _hand(side: String, groups: Array, t: int, looped: bool) -> float:
	var s := 1.0 if side == "L" else -1.0
	var home := Vector3(0.048,-0.075,s*0.076)
	var travel := home
	var effort := 0.0
	var active := {}
	if not groups.is_empty():
		# Only the groups on either side of the sample can affect the hand.
		var lo := 0
		var hi := groups.size()
		while lo < hi:
			var mid := (lo+hi) >> 1
			if groups[mid].frame <= t:
				lo = mid+1
			else:
				hi = mid
		var weights := 0.0
		var motion := Vector3.ZERO
		for i in [lo-1,lo]:
			if not looped and (i < 0 or i == groups.size()):
				continue
			var group: Dictionary = groups[i % groups.size()]
			var cursor := t + (period if i < 0 else (-period if i == groups.size() else 0))
			var lead: float = (group.frame-cursor)/float(rate)
			var tail: float = (cursor-group.end)/float(rate)
			var span: float = maxf(lead,tail)
			if span > 0.36:
				continue
			# At dense passages, one approach must end before its neighbour's
			# contact window. In particular, don't anticipate G while plucking F.
			var reach := 0.36 if lead > 0 else 0.31
			var adjacent: int = i-1 if lead > 0 else i+1
			if looped or (adjacent >= 0 and adjacent < groups.size()):
				var neighbor: Dictionary = groups[posmod(adjacent,groups.size())]
				var gap: int = group.frame-neighbor.end if lead > 0 else neighbor.frame-group.end
				if gap < 0:
					gap += period
				reach = minf(reach,maxf(2.0*PIN,gap/float(rate)-PIN))
			var w := 1.0-smoothstep(PIN,reach,span)
			var arc := Vector3(0,0.025,s*0.019)*sin(w*PI)
			var release := maxf(0,tail-PIN)
			var pull := Vector3(0.013,0.018,s*0.026) * sin(minf(1,release/0.19)*PI)
			motion += (group.offset+arc+pull)*w
			weights += w
			effort = maxf(effort,w)
			for cue in group.notes:
				var seconds: float = (cursor-cue.frame)/float(rate)
				if absf(seconds) < 0.16:
					var previous: Dictionary = active.get(cue.finger,{})
					if previous.is_empty() or absf(seconds) < absf(previous.time):
						active[cue.finger] = {"time":seconds,"cue":cue}
		if weights > 0:
			travel = home.lerp(motion/weights,minf(1.0,weights))
	var hand: String = "hand_"+side
	_arm(side,_rest[hand].origin+travel,s)
	for digit in FINGERS:
		var key: String = digit+"_"+side
		var joint := skeleton.get_bone_global_pose(_bones[key]).origin
		var curl := 0.32
		var align := Basis.IDENTITY
		var bend := Basis.IDENTITY
		var hinge: String = digit+"2_"+side
		if active.has(key):
			var hit: Dictionary = active[key]
			var delta: float = hit.time
			var close := smoothstep(PIN,0.11 if delta < 0 else 0.052,absf(delta))
			curl *= close
			if delta > PIN:
				curl += 0.36*hit.cue.velocity*sin(minf(1,(delta-PIN)/0.15)*PI)
			var axis: Vector3 = _rest["tip_"+key].origin - _rest[key].origin
			var target: Vector3 = hit.cue.target-joint
			var hinge_axis: Vector3 = _rest[hinge].origin-_rest[key].origin
			var distal := axis-hinge_axis
			var direction := target.normalized()
			var reach := clampf(target.length(),absf(hinge_axis.length()-distal.length())+0.00001,hinge_axis.length()+distal.length())
			var h := (hinge_axis.length_squared()-distal.length_squared()+reach*reach)/(2*reach)
			var pole := hinge_axis.slide(axis.normalized()).slide(direction).normalized()
			var knuckle := direction*h+pole*sqrt(maxf(0,hinge_axis.length_squared()-h*h))
			align = Basis(Quaternion.IDENTITY.slerp(Quaternion(hinge_axis.normalized(),knuckle.normalized()),1-close))
			bend = Basis(Quaternion.IDENTITY.slerp(Quaternion(distal.normalized(),(direction*reach-knuckle).normalized()),1-close))
		var relax := Basis(Vector3.UP,s*curl)
		_pose(key,relax*align,joint)
		if active.has(key):
			_pose(hinge,relax*bend,skeleton.get_bone_global_pose(_bones[hinge]).origin)
	return effort


func _begin_pose(frame: int, live: bool, looped: bool) -> bool:
	var t := posmod(frame,period) if looped else frame
	if t == _last_frame and int(live) == _last_mode and looped == _last_looped:
		return false
	_last_frame = t
	_last_mode = int(live)
	_last_looped = looped
	# Local/global pose conversion rounds to float32. Never feed those errors
	# into the next IK solve: a seek must match a full concert at this frame.
	skeleton.reset_bone_poses()
	return true


func sample(frame: int, live: bool, looped := true) -> void:
	if not _begin_pose(frame,live,looped):
		return
	var t := _last_frame
	var phase := TAU * t / period
	var inhale := sin(phase*maxi(1,roundi(period/float(rate)/4.5))+_offset_phase)
	var sway := sin(phase*2+0.23+_offset_phase)
	var torso := Basis(Vector3.FORWARD,0.023*sway+0.012*_character) * Basis(Vector3.UP,0.019*inhale)
	_pose("spine",Basis(Vector3.BACK,0.018*sway),_rest.spine.origin)
	_pose("chest",torso,skeleton.get_bone_global_pose(_bones.chest).origin+Vector3(-0.004*inhale,0.004*inhale,0))
	var hands: Dictionary = queues[int(live)]
	var left := _hand("L",hands.L,t,looped)
	var right := _hand("R",hands.R,t,looped)
	var gaze := Basis(Vector3.UP,0.115*(left-right)) * Basis(Vector3.BACK,0.035+0.032*left)
	_pose("head",torso*gaze,skeleton.get_bone_global_pose(_bones.head).origin)
	_pose("foot_L",Basis(Vector3.BACK,0.026*left),_rest.foot_L.origin)
