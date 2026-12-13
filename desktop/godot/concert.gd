extends Node3D

const Venue = preload("res://venue.gd")
const CameraRig = preload("res://camera_rig.gd")
const HUD = preload("res://hud.gd")
const Transport = preload("res://transport.gd")
const Session = preload("res://project_session.gd")

signal leave
signal edit

@onready var camera: Camera3D = $Camera
@onready var music: Transport = $Music
@onready var world: WorldEnvironment = $Room
var audio: GHallEngine
var session: Session
var hud := HUD.new()
var venue: Venue
var rig: CameraRig
var receiver := -1
var playing: bool:
	get: return music.running
var agx := true
var expressive := false
var clock: float:
	get: return music.clock
var _last_pose := Transform3D.IDENTITY
var _last_update := 0.0
# The isolated verification driver pulls blocks manually instead of competing
# with the AudioServer for the same playback.
var manual_mix := false


func mount(prepared: Session) -> void:
	# Single-use stage. The parent only exposes it after all resources are ready.
	session = prepared
	audio = session.engine
	expressive = audio.is_live()
	add_child(audio)
	add_child(hud)
	hud.action.connect(command)
	music.bind(audio)
	music.changed.connect(_refresh)
	venue = Venue.new()
	venue.setup(session)
	$Venue.add_child(venue)
	rig = CameraRig.new(session.cameras,venue.source,session.room.pos)
	world.environment = venue.environment
	world.camera_attributes = venue.lens
	camera.attributes = venue.lens
	_set_tone()
	rig.apply(camera,clock,0.0)
	_follow(true)
	hud.configure(session)
	_refresh()


func begin(run := true, cycle := true) -> void:
	music.begin(run,cycle,manual_mix)


func replace_score(next: Session) -> void:
	# A score-only edit keeps the stage, environment, lens, probes and player.
	music.shut_down()
	audio.free()
	session = next
	audio = session.engine
	expressive = audio.is_live()
	add_child(audio)
	music.bind(audio)
	for actor in venue.performers:
		actor.bind_score(session)
	if venue.conductor:
		venue.conductor.bind_score(session)
	rig.apply(camera,0.0,2.0)
	if receiver == -1:
		_follow(true)
	else:
		audio.select_mic(0,receiver)


func stop_audio() -> void:
	set_process(false)
	music.shut_down()


func _set_tone() -> void:
	venue.environment.tonemap_mode = Environment.TONE_MAPPER_AGX if agx else Environment.TONE_MAPPER_ACES


func _refresh() -> void:
	hud.refresh(rig,receiver,playing,music.looping,expressive)


func _follow(force := false) -> void:
	if receiver != -1:
		return
	if not force and (_last_update < 1.0/60.0 or _last_pose.is_equal_approx(camera.transform)):
		return
	if audio.pose(2,0,camera.position,CameraRig.listener_angles(camera)):
		_last_pose = camera.transform
		_last_update = 0.0


func update_camera(seconds: float, dt: float) -> void:
	rig.apply(camera,seconds,dt)
	var live := audio.is_live()
	var frame: int = music.source_frame
	for actor in venue.performers:
		actor.sample(roundi(seconds*actor.rate) if manual_mix else frame,live,music.looping)
	if venue.conductor:
		var director := venue.conductor
		director.energy = audio.meter().energy if manual_mix else music.energy
		director.sample(roundi(seconds*director.rate) if manual_mix else frame,live,music.looping)
	_last_update += dt
	_follow()


func _process(dt: float) -> void:
	if not venue or manual_mix:
		return
	music.tick()
	update_camera(clock,dt)


func command(cmd: String, index := 0) -> void:
	if not venue:
		return
	match cmd:
		"play", "loop":
			music.toggle(cmd)
			return
		"home":
			leave.emit()
			return
		"studio":
			edit.emit()
			return
		"mode":
			if audio.set_live(not expressive):
				expressive = not expressive
		"tone":
			agx = not agx
			_set_tone()
		"fixed", "move":
			rig.choose(cmd == "move",index,camera)
		"receiver":
			if index < -1 or index >= venue.microphones.size():
				return
			if index >= 0 and not audio.select_mic(0,index):
				return
			receiver = index
			venue.show_receiver(receiver)
			_follow(true)
		"clean":
			hud.toggle_clean()
	_refresh()


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not hud.clean:
		hud.wake()
	if not (event is InputEventKey and event.pressed and not event.echo) or not rig:
		return
	match event.keycode:
		KEY_H: command("clean")
		KEY_SPACE: command("play")
		KEY_L: command("loop")
		KEY_T: command("tone")
		KEY_C: command("move",(rig.index+1)%3 if rig.film else 0)
		KEY_M: command("receiver", (receiver+2)%(session.mics.size()+1)-1)
		KEY_1, KEY_2, KEY_3, KEY_4: command("fixed",event.keycode - KEY_1)
