extends "res://performer_rig.gd"
## A desk shares its score with the native player, never a mutable skeleton.
## Positions are in metres relative to the instrument's nominal acoustic anchor.
const DIGITS := ["index","middle","ring","little"]
var size := 1.0
var lift := 0.0
var pipes := []
var paired_hits := false
var mouth := Vector3.ZERO


func _vector(a: Array) -> Vector3:
	return Vector3(a[0],a[1],a[2])


func _fit(data: Dictionary, prop: Node3D) -> bool:
	match role:
		"stringist":
			if not _bones.has("tip_bow"):
				return false
		"flutist":
			for key in ["mouth","held","lectern"]:
				if data.get(key,[]).size()!=3:
					return false
			mouth = _vector(data.mouth)
		"percussionist","malletist":
			pipes = prop.get_meta("strikes",[])
			# A hanging gong provides explicit boss points. Tubular bells
			# retain their original two-coordinate rail anchors.
			if role == "percussionist" and pipes.is_empty():
				pipes = data.get("pipes",[])
			paired_hits = pipes.size()==2 and pipes[0].size()==3
			if pipes.is_empty() or not (_bones.has("tip_mallet_L") and _bones.has("tip_mallet_R")):
				return false
		_:
			return false
	# Scale the instrument, not the adult. Extend the endpin of a small desk
	# so the strings remain within reach without moving the acoustic source.
	size = prop.scale.x
	var height := float(data.height_m)
	position.y += height*(1.0-size)
	scale = Vector3.ONE
	lift = maxf(0.0,0.666*(1.0-size)) if role=="stringist" else 0.0
	for part: MeshInstance3D in prop.find_children("*","MeshInstance3D",true,false):
		if part.name.begins_with("Parked_"):
			part.hide()
		elif role == "flutist":
			var held := part.name.begins_with("Flute_")
			part.transform = Transform3D(Basis(Vector3.UP,PI),_vector(data.held if held else data.lectern))
		elif part.name.begins_with("Endpin_"):
			# Extend the shaft above the rubber foot, keeping the pad round.
			if part.name.begins_with("Endpin_Silver"):
				part.scale.y += lift/((0.252-0.019)*size)
				part.position.y += (height-0.019)*(part.scale.y-1.0)
		else:
			part.position.y += lift/size
	return true


func bind_score(session) -> void:
	rate = session.engine.meter().rate
	period = roundi(session.duration*rate)
	queues.clear()
	for mode in 2:
		var part: Array = session.gestures[mode][source]
		if role not in ["percussionist","malletist"]:
			queues.append(part)
			continue
		var pitches := []
		for note in part:
			if not pitches.has(note.pitch):
				pitches.append(note.pitch)
		pitches.sort()
		var mallets := {"L":[],"R":[]}
		var hand := source % 2
		for note in part:
			# Distribute the notes in this part across the physical rack.
			var slot := roundi(float(pitches.find(note.pitch))*(pipes.size()-1)/maxi(1,pitches.size()-1))
			# Alternate hands on a single sounding surface, even for a roll
			# written entirely on the same pitch.
			if paired_hits:
				slot = hand
				hand = 1-hand
			var pipe: Array = pipes[slot]
			var side := "L" if pipe[0]<0 else "R"
			var strike: Dictionary = note.duplicate()
			if pipe.size()==3:
				var rest_height := 0.885 if role=="malletist" else 1.45
				strike.target = _vector(pipe)*size+Vector3.UP*rest_height*(size-1.0)
			else:
				strike.target = Vector3(pipe[0]*size,0.23+0.45*(size-1.0),pipe[1]*size)
			mallets[side].append(strike)
		queues.append(mallets)
	_last_frame = -1
	sample(0,session.engine.is_live())


# Locate the last attack, also after a seek. No playback cursor to reset on
# a loop, score revision, or Live/Lab transition.
func _previous(part: Array,t: int) -> int:
	var lo := 0
	var hi := part.size()
	while lo < hi:
		var mid := (lo+hi)>>1
		if part[mid].frame<=t:
			lo = mid+1
		else:
			hi = mid
	return lo-1


func _offset(index: int,count: int) -> int:
	return -period if index < 0 else (period if index >= count else 0)


func _mallet(side: String, part: Array,t: int) -> void:
	var home: Vector3 = _rest["hand_"+side].origin
	var head: Vector3 = _rest["tip_mallet_"+side].origin
	var keyboard := role=="malletist"
	var wrist := home if keyboard else home+Vector3(0,-0.09,0.09)
	var angle := 0.08 if keyboard else 0.17
	var previous := _previous(part,t)
	# During fast interlocks, travel directly to the next key on the rebound.
	# Only a longer rest warrants bringing the mallet all the way back to home.
	if keyboard and not part.is_empty() and (_last_looped or (previous>=0 and previous+1<part.size())):
		var a: Dictionary = part[posmod(previous,part.size())]
		var b: Dictionary = part[posmod(previous+1,part.size())]
		var start: int = a.frame+_offset(previous,part.size())
		var gap: float = (b.frame+_offset(previous+1,part.size())-start)/float(rate)
		if gap>2*PIN and gap<0.48:
			var u := smoothstep(PIN,gap-PIN,(t-start)/float(rate))
			var lift_arc := sin(PI*u)*minf(1.0,3.5*gap)
			var key: Vector3 = a.target.lerp(b.target,u)
			wrist = home+key-head+Vector3.UP*0.065*lift_arc
			_arm(side,wrist,0,Basis(Vector3.RIGHT,0.28*lift_arc))
			return
	for i in [previous,previous+1]:
		if part.is_empty() or (not _last_looped and (i<0 or i>=part.size())):
			continue
		var cue: Dictionary = part[posmod(i,part.size())]
		var delta: float = (t-cue.frame-_offset(i,part.size()))/float(rate)
		var duration := 0.36 if delta<0 else 0.42
		var adjacent: int = i-1 if delta<0 else i+1
		if _last_looped or (adjacent>=0 and adjacent<part.size()):
			var other: Dictionary = part[posmod(adjacent,part.size())]
			var gap: int = other.frame+_offset(adjacent,part.size())-cue.frame-_offset(i,part.size())
			duration = minf(duration,absf(gap)*0.5/rate)
		if absf(delta) > duration:
			continue
		# The head's front contact marker is stationary for half a picture
		# on each side of the strike, then rebounds clear of the tubes.
		var away := smoothstep(PIN,maxf(PIN*2,duration),absf(delta))
		wrist = (home+cue.target-head).lerp(wrist,away)
		var swing: float = 0.32+0.23*cue.velocity
		if keyboard:
			# Short rolls need a low wrist arc, not the full tubular-bell swing.
			swing *= clampf(duration/0.33,0.22,1.0)
		angle = angle*away + swing*sin(PI*pow(away,0.6))
		break
	_arm(side,wrist,0,Basis(Vector3.RIGHT,angle))


func _fingers(side: String,old_pitch: int,pitch: int,blend: float,pressure: float) -> void:
	for j in DIGITS.size():
		var digit: String = DIGITS[j]+"_"+side
		var offset := j*3 + int(side=="R")*2
		var before := 1.0 if (old_pitch+offset)%7<4 else 0.24
		var after := 1.0 if (pitch+offset)%7<4 else 0.24
		var open := 1.0-pressure*lerpf(before,after,blend)
		var turn := Basis(Vector3.RIGHT,open*(0.19 if side=="L" else -0.19))
		if role=="stringist":
			turn = Basis(Vector3.UP,0.12*open)
		_pose(digit,turn,skeleton.get_bone_global_pose(_bones[digit]).origin)


func _sustain(part: Array,t: int) -> void:
	var previous := _previous(part,t)
	var effort := 0.0
	var travel := 0.0
	var stop := 0.0
	var pressure := 0.0
	var pitch := 0
	var old_pitch := 0
	var blend := 1.0
	for i in [previous,previous+1]:
		if part.is_empty() or (not _last_looped and (i<0 or i>=part.size())):
			continue
		var k := posmod(i,part.size())
		var cue: Dictionary = part[k]
		var delta: float = (t-cue.frame-_offset(i,part.size()))/float(rate)
		var length: float = maxf(PIN,(cue.release-cue.frame)/float(rate))
		if k+1<part.size() or _last_looped:
			var next: int = part[(k+1)%part.size()].frame + (period if k+1==part.size() else 0)
			length = minf(length,maxf(PIN,(next-cue.frame)/float(rate)))
		var release := maxf(0,delta-length)
		var weight := 1.0-smoothstep(PIN,0.21,maxf(-delta,release))
		if weight<=0:
			continue
		# Each stroke ends where the next one begins. At rests lift the
		# bow off the strings; during a slur interpolate the finger position.
		var progress := smoothstep(0.0,length,delta)
		var direction := 1.0 if k%2==0 else -1.0
		# Prepare the new fingering just before the attack. Keep pressure
		# continuous even when two Live notes overlap by a few milliseconds.
		blend = smoothstep(-0.095,-PIN,delta) if effort>0 else 1.0
		old_pitch = pitch
		pitch = cue.pitch
		travel = lerpf(travel,direction*(progress-0.5)*0.275,blend)
		stop = lerpf(stop,clampf((pitch-54.0)*-0.0025,-0.055,0.055),blend)
		pressure = lerpf(pressure,0.88+0.12*cos(TAU*progress),blend)
		effort = maxf(effort,weight)
	if role == "flutist":
		for side in HANDS:
			_arm(side,_rest["hand_"+side].origin,0)
			_fingers(side,old_pitch,pitch,blend,effort*pressure)
	else:
		var bow := Vector3(travel*effort,0.666*(size-1.0)+lift,0.242*(size-1.0)+0.074*(1-effort))
		# Finger the bass below the scroll. Its longer fingerboard cannot
		# simply take the same percentage as the cello: that lifts the hand
		# above the player's eyes. Follow its forward slope toward the bridge.
		var reach := maxf(0,size-1.0)*.75
		var left := Vector3(0,1.11*(size-1.0)+lift+stop*effort-reach,0.19*(size-1.0)+reach*.14)
		_arm("R",_rest.hand_R.origin+bow,0)
		_arm("L",_rest.hand_L.origin+left,0)
		_fingers("L",old_pitch,pitch,blend,effort*pressure)


func sample(frame: int, live: bool, looped := true) -> void:
	if not _begin_pose(frame,live,looped):
		return
	var t := _last_frame
	var phase := TAU*t/period
	# Periodic Fourier terms make a pause, a seek and a loop use exactly
	# the same posture. The lower spine leads the chest and then the gaze.
	var breaths := maxi(1,roundi(period/float(rate)/(3.88+0.29*_character)))
	var breath := sin(phase*breaths+_offset_phase)
	var phrase := phase*4+_offset_phase
	var sway := sin(phrase)
	var lead := 0.029+0.018*_character+0.018*cos(phrase+0.27)
	var forward := -1.0 if role in ["malletist","percussionist"] else 1.0
	# Lean out past the bass neck, with the seat and feet left planted.
	var neck_clearance := .085*smoothstep(.92,1.25,size) if role=="stringist" else 0.0
	var base := Basis(Vector3.RIGHT,forward*lead)*Basis(Vector3.BACK,.025*sway-neck_clearance)
	_pose("spine",base,_rest.spine.origin)
	var arc := sin(phrase-0.21)
	var torso := Basis(Vector3.RIGHT,forward*(lead+.024*breath))*Basis(Vector3.BACK,.043*arc-neck_clearance)
	torso *= Basis(Vector3.UP,.034*sin(phrase*.5)+.025*_character)
	_pose("chest",torso,skeleton.get_bone_global_pose(_bones.chest).origin+Vector3(0,.005*breath,0))
	var tilt := torso*Basis(Vector3.UP,.058*sin(phrase-.34)+.036*_character-.75*neck_clearance)
	tilt *= Basis(Vector3.RIGHT,forward*(.017*breath+.021*cos(phrase-.39)))
	var point := skeleton.get_bone_global_pose(_bones.head).origin
	if role == "flutist":
		# Pivot at the embouchure rather than letting the lips leave the tube.
		point = mouth+tilt*(_rest.head.origin-mouth)
	_pose("head",tilt,point)
	if role in ["percussionist","malletist"]:
		for side in HANDS:
			_mallet(side,queues[int(live)][side],t)
	else:
		_sustain(queues[int(live)],t)
