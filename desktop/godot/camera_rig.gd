extends RefCounted

# All positions and the original vertical FOVs are in score space.
const MOVES := ["慢速推轨", "弧形升降", "导演巡演"]
# Inverse physical camera normalization. Compensate f-stop with ISO, keeping
# the scene-linear radiance calibration constant during a focus transition.
const EXPOSURE_UNITS := 32.0

class Shot:
	var eye: Vector3
	var aim: Vector3
	var fov: float

	func _init(position: Vector3, target: Vector3, degrees: float):
		eye = position
		aim = target
		fov = degrees


var titles: Array
var shots: Array[Shot]
var _edit: Array
var _dolly: Shot
var _crane: Dictionary
var _bounds: Vector3
var film := true
var index := 0
var _from: Transform3D
var _from_fov := 0.0
var _from_focus := 0.0
var _from_stop := 4.5
var _transition := 1.0


static func _v(point: Array) -> Vector3:
	return Vector3(point[0],point[1],point[2])


func _init(preset: Dictionary, source: Vector3, bounds: Vector3):
	_bounds = bounds
	for item in preset.shots:
		var base := source if item.get("relative",false) else Vector3.ZERO
		titles.append(item.name)
		shots.append(Shot.new(base+_v(item.eye),base+_v(item.aim),item.fov))
	_edit = preset.edit
	_dolly = Shot.new(_v(preset.dolly.eye),_v(preset.dolly.aim),preset.dolly.fov)
	_crane = preset.crane


func choose(moving: bool, n: int, camera: Camera3D) -> void:
	if n < 0 or n >= (MOVES.size() if moving else shots.size()):
		return
	_from = camera.transform
	var lens := camera.attributes as CameraAttributesPhysical
	_from_fov = lens.get_fov()
	_from_focus = lens.frustum_focus_distance
	_from_stop = lens.exposure_aperture
	_transition = 0.0
	film = moving
	index = n


func _ease(t: float) -> float:
	return t*t*t*(10.0+t*(-15.0+6.0*t))


func _blend(a: Shot, b: Shot, t: float) -> Shot:
	return Shot.new(a.eye.lerp(b.eye,t),a.aim.lerp(b.aim,t),lerpf(a.fov,b.fov,t))


func sample(seconds: float) -> Shot:
	if not film:
		return shots[index]
	if index == 0:
		return _blend(shots[0], _dolly, (1.0 - cos(seconds*PI/15.0))*0.5)
	if index == 1:
		var u := sin(seconds*0.154)
		var rise := 1.0 - cos(seconds*0.203)
		var eye := _v(_crane.center) + _v(_crane.sweep)*Vector3(u,rise,u*u)
		return Shot.new(eye,_v(_crane.aim),_crane.fov)
	# Four seconds at rest, six seconds of eased travel. Independent of bar loops.
	var i := floori(seconds/10.0) % _edit.size()
	var t := clampf((fmod(seconds,10.0)-4.0)/6.0,0.0,1.0)
	return _blend(shots[_edit[i]],shots[_edit[(i+1)%_edit.size()]],_ease(t))


func apply(camera: Camera3D, seconds: float, dt: float) -> void:
	var shot := sample(seconds)
	_transition = minf(_transition + dt/1.45, 1.0)
	var t := _ease(_transition)
	var corner := Vector3(_bounds.x*0.5,_bounds.y,_bounds.z*0.5) - Vector3.ONE*0.02
	var eye := shot.eye.clamp(Vector3(-corner.x,0.02,-corner.z),corner)
	var direction := (shot.aim-eye).normalized()
	if direction.is_zero_approx():
		direction = Vector3.FORWARD
	var up := Vector3.UP if absf(direction.y) < 0.9999 else Vector3.BACK
	var destination := Transform3D(Basis.looking_at(direction,up),eye)
	camera.transform = _from.interpolate_with(destination, t) if t < 1.0 else destination
	var lens := camera.attributes as CameraAttributesPhysical
	# Physical attributes own FOV. Convert vertical angle to focal length
	# for the 24 mm sensor height instead of writing Camera3D.fov.
	var fov := lerpf(_from_fov, shot.fov, t)
	var stop := lerpf(_from_stop, 8.0 if not film and index == 1 else 11.0, t)
	lens.exposure_aperture = stop
	lens.exposure_sensitivity = 120.0 * stop * stop * lens.exposure_shutter_speed / EXPOSURE_UNITS
	lens.frustum_focal_length = 12.0 / tan(deg_to_rad(fov)*0.5)
	lens.frustum_focus_distance = lerpf(_from_focus, maxf(0.05,eye.distance_to(shot.aim)), t)


static func listener_angles(camera: Camera3D) -> Vector3:
	var d := -camera.transform.basis.z.normalized()
	return Vector3(rad_to_deg(atan2(d.x,-d.z)),rad_to_deg(asin(clampf(d.y,-1,1))),0)
