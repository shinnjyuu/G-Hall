extends Control

const UI = preload("res://ui/style.gd")
const BEATS := {"w":4.0,"h":2.0,"q":1.0,"e":0.5,"s":0.25,"t":0.125}
const TRACKS := [Color("314557"),Color("35414d"),Color("293b49"),Color("374758")]
const METERS := 266.0
const HEADER := 104.0
var session
var music
var peak := Vector2.ZERO
var held := Vector2.ZERO
var _hold_time := Vector2.ZERO
var playhead := 0.0
var first_voice := 0


func bind(stage) -> void:
	session = stage.session
	music = stage.music
	first_voice = 0
	playhead = 0
	peak = Vector2.ZERO
	held = Vector2.ZERO
	_hold_time = Vector2.ZERO
	tooltip_text = "滚轮浏览声部   ·   播放头跟随原生音频时钟"
	queue_redraw()


func _process(dt: float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(music):
		return
	var data: Dictionary = music.audio.meter()
	if data.get("rate",0) > 0:
		playhead = clampf(float(data.frame)/data.rate/session.duration,0,1)
		var values: Vector2 = data.peak if data.playing else Vector2.ZERO
		peak = (peak * exp(-dt*4.0)).max(values.abs())
		for ch in 2:
			if peak[ch] >= held[ch]:
				held[ch] = peak[ch]
				_hold_time[ch] = 0.42
			elif _hold_time[ch] > 0:
				_hold_time[ch] -= dt
			else:
				held[ch] = maxf(peak[ch],held[ch]*exp(-dt*2.5))
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var step := int(event.button_index == MOUSE_BUTTON_WHEEL_DOWN)-int(event.button_index == MOUSE_BUTTON_WHEEL_UP)
		first_voice = clampi(first_voice+step,0,maxi(0,session.voices.size()-2))


func _text(x: float,y: float,text: String,ink: Color,width := -1.0,points := 14) -> void:
	draw_string(UI.mono(),Vector2(x,y).round(),text,HORIZONTAL_ALIGNMENT_LEFT,width,points,ink)


func _draw() -> void:
	if not session:
		return
	draw_rect(Rect2(Vector2.ZERO,size),UI.BASE)
	var width := size.x - HEADER - METERS
	var visible_bars := mini(4,session.bars)
	var bar_width: float = width / visible_bars
	var offset := mini(floori(playhead*session.bars/4.0)*4,session.bars-1)
	offset -= offset % 4
	var unit = session.meter.split("/")
	var beats := float(unit[0])*4.0/int(unit[1])
	var names: Array = session.voices.keys()
	var count := mini(maxi(2,floori((size.y-26)/36)),names.size()-first_voice)
	var row_h := (size.y-26)/maxi(1,count)
	draw_rect(Rect2(0,0,size.x,26),UI.DOCK)
	_text(12,19,session.meter,UI.PAPER,-1,17)
	for bar in visible_bars:
		var x := HEADER + bar*bar_width
		var number := offset+bar+1
		if number > session.bars:
			break
		var active := number == mini(session.bars,1+floori(playhead*session.bars))
		_text(x+7,19,"%02d" % number,UI.ACCENT if active else UI.SECONDARY,-1,16)
		draw_line(Vector2(x,0),Vector2(x,size.y),UI.EDGE)
		for beat in range(1,int(unit[0])):
			var tick := x+bar_width*beat/int(unit[0])
			draw_line(Vector2(tick,17),Vector2(tick,size.y),Color("ffffff14"))
		for lane in count:
			var track: String = names[first_voice+lane]
			var y := 26+lane*row_h
			if bar == 0:
				_text(12,y+row_h*0.56,track,UI.PAPER,HEADER-16)
			var cursor := x
			for note in session.voices[track].bars.get(number,[]):
				var halves = note.split(":")
				var span: String = halves[1].split("@")[0]
				var w := bar_width * float(BEATS[span[0]]) / beats * (1.5 if span.ends_with(".") else 1.0)
				if halves[0] != "R":
					var tint: Color = TRACKS[(first_voice+lane)%TRACKS.size()]
					var inset := -1 if halves[0]=="~" else 1
					draw_rect(Rect2(cursor+inset,y+2,maxf(1,w-1-inset),row_h-5),tint)
					draw_rect(Rect2(cursor+inset,y+2,maxf(1,w-1-inset),2),tint.lightened(0.33))
					if w>28:
						_text(cursor+6,y+row_h*0.55,halves[0],UI.PAPER,w-8)
				cursor += w
	var head: float = HEADER + bar_width*(playhead*session.bars-offset)
	draw_line(Vector2(head,2),Vector2(head,size.y),UI.ACCENT,1.5)
	draw_colored_polygon(PackedVector2Array([Vector2(head-5,1),Vector2(head+5,1),Vector2(head,9)]),UI.ACCENT)
	_draw_meters()


func _draw_meters() -> void:
	var start := size.x-METERS+14
	draw_line(Vector2(start-14,0),Vector2(start-14,size.y),UI.EDGE)
	_text(start,18,"L/R",UI.SECONDARY)
	_text(size.x-62,18,"dBFS",UI.PAPER)
	for tick in 4:
		_text(start+22+tick*48,18,str(-60+tick*20),UI.DIM,-1,12)
	for ch in 2:
		var db := clampf(linear_to_db(maxf(0.000001,peak[ch])),-60,0)
		var top := clampf(linear_to_db(maxf(0.000001,held[ch])),-60,0)
		var y := roundf(26+(size.y-26)*(0.27+0.46*ch))
		_text(start,y+6,"LR"[ch],UI.PAPER,-1,18)
		_text(start+182,y+6,"-∞" if db <= -60 else "%5.1f" % db,UI.PAPER,-1,19)
		for segment in 30:
			var high := segment >= 27
			var ink := UI.FOCUS if high else UI.SECONDARY
			var fill := ink if (segment+1)*2 <= db+60 else Color("25303b")
			draw_rect(Rect2(start+22+5*segment,y-6,4,12),fill)
		if top > -60:
			var x := start+22+roundf((top+60)*2.48)
			draw_rect(Rect2(x,y-8,2,16),UI.ACCENT)
