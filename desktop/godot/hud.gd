extends CanvasLayer

signal action(command: String, index: int)
const UI = preload("res://ui/style.gd")
const EDGE_INSET := 36
const IDLE_DELAY := 3.0
const RETRACT := 0.24

# Only the small strips sample a softened copy of the concert. The scene and
# the lens shader are untouched. Fully retracted strips skip the copy entirely.
const FROST := """
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D backdrop : hint_screen_texture, repeat_disable, filter_linear;
void fragment() {
	vec2 d = 1.65 * SCREEN_PIXEL_SIZE;
	vec3 soft = (texture(backdrop, SCREEN_UV+d).rgb + texture(backdrop, SCREEN_UV-d).rgb
		+ texture(backdrop, SCREEN_UV+vec2(d.x,-d.y)).rgb
		+ texture(backdrop, SCREEN_UV+vec2(-d.x,d.y)).rgb) * 0.25;
	COLOR.rgb = mix(soft,COLOR.rgb,0.83);
}
"""

var canvas := Control.new()
var title: Label
var transport: Button
var repeat: Button
var lens: Button
var listen: Button
var home: Button
var studio_button: Button
var mode: Button
var menu := VBoxContainer.new()
var menu_id := ""
var receivers := ["跟随镜头"]
var fixed: Array
var moves: Array
var clean := false
var idle := 0.0
var is_playing := false
var _frost := ShaderMaterial.new()
var _intro: Tween
var _elapsed := 0.0
var _tempo: Label
var _meter: Label
var _distance: Label
var _position: ProgressBar
var _moving := true
var _shot := 0
var _mic := -1


func _ready() -> void:
	layer = 5
	_frost.shader = Shader.new()
	_frost.shader.code = FROST
	canvas.theme = UI.ui_theme()
	UI.full(self,canvas)
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := _strip(Control.PRESET_TOP_LEFT,Vector2(500,54))
	var identity := UI.row(UI.margin(top,14,6),12)
	UI.brand(identity)
	UI.divider(identity)
	title = UI.label(identity,"",17,UI.PAPER,true)
	var selector := _strip(Control.PRESET_TOP_LEFT,Vector2(220,54))
	selector.anchor_left = 0.5
	selector.anchor_right = 0.5
	selector.offset_left = -80
	selector.offset_right = 140
	mode = UI.performance(UI.margin(selector,5,6),_pressed.bind("mode",0))
	var navigation := UI.row(UI.margin(_strip(Control.PRESET_TOP_RIGHT,Vector2(430,54)),6,6),3)
	navigation.alignment = BoxContainer.ALIGNMENT_CENTER
	home = _button(navigation,"返回大厅","home","ESC")
	studio_button = _button(navigation,"工作台","studio","TAB")
	_button(navigation,"纯享","clean","H")

	var data := _strip(Control.PRESET_BOTTOM_LEFT,Vector2(336,72))
	var stack := UI.column(data,0)
	var values := UI.row(UI.margin(stack,16,7),12)
	values.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tempo = UI.metric(values,"BPM","—",23)
	UI.divider(values,32)
	_meter = UI.metric(values,"拍号","—",23)
	UI.divider(values,32)
	_distance = UI.metric(values,"机位距离   m","—",23)
	_position = ProgressBar.new()
	_position.show_percentage = false
	_position.max_value = 1.0
	_position.step = 0.001
	_position.custom_minimum_size.y = 2
	_position.add_theme_stylebox_override("background",UI.box(UI.EDGE))
	_position.add_theme_stylebox_override("fill",UI.box(UI.ACCENT))
	stack.add_child(_position)

	var dock := _strip(Control.PRESET_BOTTOM_RIGHT,Vector2(838,54))
	var row := UI.row(UI.margin(dock,6,6),4)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	transport = _button(row,"播放","play","SPACE")
	repeat = _button(row,"循环","loop","L")
	UI.divider(row)
	lens = _button(row,"运镜","lens","C")
	lens.custom_minimum_size.x = 208
	var shot_count: int = get_parent().session.cameras.shots.size()
	_button(row,"机位","lens","1-%d" % shot_count if shot_count>1 else "1")
	UI.divider(row)
	listen = _button(row,"听音位","listen","M")
	listen.custom_minimum_size.x = 223
	listen.clip_text = true
	var popup := UI.panel(canvas,UI.DOCK,UI.EDGE)
	popup.add_child(menu)
	menu.add_theme_constant_override("separation",1)
	popup.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	popup.grow_vertical = Control.GROW_DIRECTION_BEGIN
	popup.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	popup.offset_top = -93
	popup.offset_bottom = -93
	popup.hide()
	visibility_changed.connect(_mode_changed)


func _strip(anchor: Control.LayoutPreset, extent: Vector2) -> PanelContainer:
	var strip := UI.panel(canvas,Color.TRANSPARENT)
	strip.set_anchors_preset(anchor)
	var right := anchor in [Control.PRESET_TOP_RIGHT,Control.PRESET_BOTTOM_RIGHT]
	var bottom := anchor in [Control.PRESET_BOTTOM_LEFT,Control.PRESET_BOTTOM_RIGHT]
	strip.grow_horizontal = Control.GROW_DIRECTION_BEGIN if right else Control.GROW_DIRECTION_END
	strip.grow_vertical = Control.GROW_DIRECTION_BEGIN if bottom else Control.GROW_DIRECTION_END
	strip.offset_left = -EDGE_INSET-extent.x if right else EDGE_INSET
	strip.offset_top = -28-extent.y if bottom else 28
	strip.offset_right = strip.offset_left+extent.x
	strip.offset_bottom = strip.offset_top+extent.y
	var shade := ColorRect.new()
	shade.color = UI.GLASS
	shade.material = _frost
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(shade)
	UI.ticks(strip,6)
	return strip


func _button(parent: Control, label: String, cmd: String, key := "", index := 0) -> Button:
	return UI.button(parent,label,_pressed.bind(cmd,index),"plain",key)


func _choice(text: String, cmd: String, n: int, active: bool) -> void:
	var b := _button(menu,text,cmd,"",n)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	if active:
		b.add_theme_stylebox_override("normal",UI.rail(Color("ffffff0f"),SIDE_LEFT,10))
		b.add_theme_color_override("font_color",UI.ACCENT)


func _pressed(cmd: String, n: int) -> void:
	wake()
	if cmd == menu_id:
		close_menu()
		return
	close_menu()
	if cmd != "lens" and cmd != "listen":
		action.emit(cmd,n)
		return
	menu_id = cmd
	var frame := menu.get_parent() as PanelContainer
	for child in menu.get_children():
		child.free()
	if cmd == "lens":
		for i in moves.size():
			_choice("运镜    /    "+moves[i],"move",i,_moving and i==_shot)
		for i in fixed.size():
			_choice(str(i+1)+"    /    "+fixed[i],"fixed",i,not _moving and i==_shot)
	else:
		for i in receivers.size():
			_choice(receivers[i],"receiver",i-1,i-1==_mic)
	frame.offset_right = -EDGE_INSET-(256 if cmd=="lens" else 0)
	frame.offset_left = frame.offset_right-246
	frame.offset_bottom = -93
	frame.offset_top = -93
	frame.show()


func close_menu() -> void:
	menu.get_parent().hide()
	menu_id = ""


func configure(session) -> void:
	title.text = session.entry.title
	if not session.resolver.missing.is_empty():
		title.text += "    ·    部分外观缺失"
		title.tooltip_text = "、".join(session.resolver.missing.keys())
	for item in session.mics:
		receivers.append({"near":"近场 · near","mid":"中场 · mid","far":"远场 · far"}.get(item.id,item.id))
	_tempo.text = str(session.bpm)
	_meter.text = session.meter


func refresh(rig, mic: int, playing: bool, looping: bool, expressive: bool) -> void:
	UI.show_performance(mode,expressive)
	fixed = rig.titles
	moves = rig.MOVES
	_moving = rig.film
	_shot = rig.index
	_mic = mic
	is_playing = playing
	transport.text = "暂停" if playing else "播放"
	lens.text = "运镜  /  "+moves[_shot] if _moving else "固定  /  "+fixed[_shot]
	listen.text = "听音位  /  "+receivers[mic+1]
	listen.tooltip_text = receivers[mic+1]
	repeat.text = "循环" if looping else "单次"
	repeat.add_theme_color_override("font_color",UI.ACCENT if looping else UI.DIM)
	wake()


func toggle_clean() -> void:
	clean = not clean
	close_menu()
	canvas.visible = not clean
	if not clean:
		_reveal(0.0)


func _mode_changed() -> void:
	if visible and not clean:
		_reveal(0.0)


func _reveal(alpha: float) -> void:
	if _intro:
		_intro.kill()
	idle = 0
	canvas.visible = true
	canvas.modulate.a = alpha
	canvas.position.y = 12.0*(1.0-alpha)
	_intro = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro.tween_property(canvas,"position:y",0.0,UI.SNAP)
	_intro.tween_property(canvas,"modulate:a",1.0,UI.SNAP)


func wake() -> void:
	if not clean and visible and (idle>IDLE_DELAY or not canvas.visible):
		_reveal(canvas.modulate.a)
	idle = 0.0


func _process(dt: float) -> void:
	if clean or not visible or not canvas.visible:
		return
	var hover := get_viewport().gui_get_hovered_control()
	if is_playing and menu_id.is_empty() and (not hover or not canvas.is_ancestor_of(hover)):
		idle += dt
	if idle > IDLE_DELAY:
		if _intro and _intro.is_running():
			_intro.kill()
		var t := smoothstep(IDLE_DELAY,IDLE_DELAY+RETRACT,idle)
		canvas.modulate.a = 1.0-t
		canvas.position.y = t*10.0
		if t >= 1.0:
			canvas.hide()
			return
	_elapsed += dt
	if _elapsed < 1.0/24.0:
		return
	_elapsed = 0.0
	var concert = get_parent()
	if not concert.session:
		return
	# Always follow the active score, including edits applied in Studio.
	_tempo.text = str(concert.session.bpm)
	_meter.text = concert.session.meter
	_distance.text = "%.2f" % concert.camera.position.distance_to(concert.venue.source)
	var data: Dictionary = concert.audio.meter()
	if data.get("rate",0)>0:
		_position.value = clampf(float(data.frame)/data.rate/concert.session.duration,0,1)
