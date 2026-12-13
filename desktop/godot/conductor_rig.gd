extends "res://performer_rig.gd"
## The tip passes the beat landmarks at exact score times. Power affects
## gesture size only. Neither the picture rate nor the microphone sets tempo.
const FOUR := [Vector2.DOWN,Vector2.LEFT,Vector2.RIGHT,Vector2.UP]
const THREE := [Vector2.DOWN,Vector2.RIGHT,Vector2.UP]
const TWO := [Vector2.DOWN,Vector2.UP]
var beats := 4
var beat_frames := 0.0
var energy := 0.0
var intensity := 0.0
var beat_index := 0
var cue := Vector2.ZERO


func _fit(_data: Dictionary,_prop: Node3D) -> bool:
	for side: String in HANDS:
		for joint in ["thigh_","shin_","foot_"]:
			if not _bones.has(joint+side):
				return false
	return role=="conductor" and _bones.has("tip_baton")


func bind_score(session) -> void:
	rate = session.engine.meter().rate
	period = roundi(session.duration*rate)
	var signature: PackedStringArray = session.meter.split("/")
	beats = int(signature[0])
	beat_frames = 240.0*rate/(session.bpm*int(signature[1]))
	intensity = 0.0
	energy = 0.0
	_last_frame = -1
	# The imported armature may restore its bind pose while entering the tree.
	# Do not cache that pose as the downbeat before the first transport tick.


func _point(i: int) -> Vector2:
	match beats:
		4: return FOUR[i]
		3: return THREE[i]
		2: return TWO[i]
		1: return Vector2.DOWN
		_:
			if i==0: return Vector2.DOWN
			if i==beats-1: return Vector2.UP
			return Vector2(lerpf(-1,1,(i-1.0)/maxi(1,beats-3)),0.25 if i%2 else -0.1)


func sample(frame: int,live: bool,looped := true) -> void:
	var previous := _last_frame
	if not _begin_pose(frame,live,looped):
		return
	var t := _last_frame
	var dt := posmod(t-previous,period)/float(rate)
	var power := sqrt(maxf(energy,0.0))
	var target := power/(0.38+power)
	intensity = target if previous<0 or dt>0.5 else lerpf(intensity,target,1-exp(-dt*7))
	var beat := minf(t,period)/beat_frames
	# Snap to a landmark when the exact beat rounds to this sample.
	if absf(roundf(beat)-beat)*beat_frames<=0.50001:
		beat = roundf(beat)
	beat_index = posmod(floori(beat),beats)
	var u := fposmod(beat,1.0)
	var arc := sin(PI*u)
	var cutoff := 1.0-smoothstep(period-beat_frames,period,t)
	var finish := cutoff if not looped else 1.0
	var strength := (0.53+0.47*intensity)*finish
	cue = _point(beat_index).lerp(_point((beat_index+1)%beats),smoothstep(0,1,u))
	cue.y -= 0.30*arc
	# Facing the orchestra (-Z); invert the local X for audience left.
	var x := -cue.x*strength
	var y := -cue.y*strength
	# Relative offsets are functions of the score frame. A continuous
	# one-bar shift of balance puts weight on the foot under the stroke.
	var balance := sin(TAU*beat/beats-0.42)*finish
	var pivot := Vector3(.021*balance,0,.008*arc)
	_pose("hips",Basis(Vector3.UP,.037*balance),_rest.hips.origin+pivot)
	# A transfer of weight bends the knees without sliding the shoes across
	# the rostrum. Preserve the original foot orientation and floor height.
	for side: String in HANDS:
		var thigh := "thigh_"+side
		var shin := "shin_"+side
		var foot := "foot_"+side
		var hip := skeleton.get_bone_global_pose(_bones[thigh]).origin
		var knee: Vector3 = _rest[shin].origin + (hip-_rest[thigh].origin)*.5
		_limb(thigh,shin,hip,knee)
		_limb(shin,foot,knee,_rest[foot].origin)
		_pose(foot,Basis.IDENTITY,_rest[foot].origin)
	_pose("spine",Basis(Vector3.BACK,-.043*balance),_rest.spine.origin+pivot)
	var lean := Basis(Vector3.RIGHT,0.032-0.045*y)*Basis(Vector3.BACK,0.051*x)
	_pose("chest",lean,_rest.chest.origin+pivot+Vector3(0.028*x,0.016*y,0.013*arc))
	_pose("head",lean*Basis(Vector3.UP,0.19*x),skeleton.get_bone_global_pose(_bones.head).origin)
	# A little hand lead, then a delayed baton recovery. The velocity
	# term is zero at each ictus and never changes the four landmarks.
	var change := _point((beat_index+1)%beats)-_point(beat_index)
	var drag := strength*arc*arc*(0.15+0.058*sin(TAU*u))
	var wrist := Basis(Vector3.BACK,-0.41*x-drag*change.x)*Basis(Vector3.RIGHT,-0.47*y-drag*change.y)
	var lead: Vector3 = _rest.hand_R.origin + Vector3(0.16*x,0.14*y-0.17*(1-finish),0.025*arc)
	lead += Vector3(-change.x,-change.y,.32)*drag*.119
	_arm("R",lead,0,wrist)
	# Sustain with the left palm, then gather the ensemble on the last beat.
	var entry := smoothstep(0,beat_frames,t) if looped else 1.0
	var lift := entry*cutoff*(0.05+0.36*intensity+.026*sin(TAU*beat/beats-0.7))
	var support: Vector3 = _rest.hand_L.origin+Vector3(0.075*strength-0.045*x,lift-0.183+0.022*y,-0.05)
	_arm("L",support,0,Basis(Vector3.RIGHT,-lift*0.76))
