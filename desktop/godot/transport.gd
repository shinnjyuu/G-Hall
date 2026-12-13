extends AudioStreamPlayer
## The only player and clock for both interfaces. Pausing gates the DSP, not the
## AudioServer callback, so resume never instantiates a second playback.

signal changed
var audio: GHallEngine
var running := false
var looping := true
var clock := 0.0
var source_frame := 0
var energy := 0.0
var _waiting := false
var _finished := false
var _latency := 0.0


func bind(engine: GHallEngine) -> void:
	clock = 0.0
	source_frame = 0
	energy = 0.0
	_finished = false
	audio = engine
	playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	pitch_scale = 1.0
	_latency = AudioServer.get_output_latency()
	stream = audio.stream()


func begin(run: bool, cycle: bool, manual: bool) -> void:
	looping = cycle
	running = run
	_waiting = run
	audio.transport(int(run),cycle)
	if not manual:
		play()
	changed.emit()


func shut_down() -> void:
	if is_instance_valid(audio):
		audio.transport(0,looping)
	stop()
	stream = null
	running = false


func toggle(cmd: String) -> void:
	var run := not running if cmd == "play" else running
	var cycle := not looping if cmd == "loop" else looping
	var restart := run and _finished
	if audio.transport(2 if restart else int(run),cycle):
		if restart:
			clock = 0.0
			source_frame = 0
			_finished = false
		_waiting = run
		running = run
		looping = cycle
		changed.emit()


func tick() -> void:
	var data := audio.meter()
	if running and data.get("playing",false):
		_waiting = false
		var time := float(data.elapsed) / float(data.rate)
		clock = maxf(clock,time + AudioServer.get_time_since_last_mix() - _latency)
		# Elapsed is monotonic for the camera. Keep the performer on the
		# actual score frame, even if loop is disabled after several repeats.
		energy = data.energy
		source_frame = int(data.frame) + roundi(clock * data.rate) - int(data.elapsed)
	elif running and not _waiting and not looping and data.get("frame",0) > 0:
		_finished = true
		running = false
		changed.emit()
