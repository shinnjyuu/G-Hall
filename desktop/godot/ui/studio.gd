extends Control

signal close
signal leave
signal apply(text: String, save: bool)
signal history(forward: bool)
const UI = preload("res://ui/style.gd")
const Timeline = preload("res://ui/timeline.gd")
const Resolver = preload("res://library/asset_resolver.gd")

var stage
var mode: Button
var registry
var slot := Control.new()
var editor := CodeEdit.new()
var timeline := Timeline.new()
var structure := Tree.new()
var library := Tree.new()
var attrs := Tree.new()
var inspector: Label
var title: Label
var fps: Label
var info: Label
var notice: Label
var play: Button
var loop: Button
var undo: Button
var redo: Button
var save: Button
var check: Button
var lens := OptionButton.new()
var listener := OptionButton.new()
var diagnostic := {}
var _last_error := -1
var _elapsed := 0.0
var _entrance: Tween
var _panels: Array[Control] = []


# Slide the inner panels, not the actual splits. The program monitor and its
# SubViewport remain aligned throughout, including when a handle is dragged.
func _mount_dock(split: SplitContainer, panel: Control, minimum: Vector2) -> void:
	var frame := MarginContainer.new()
	frame.custom_minimum_size = minimum
	frame.clip_contents = true
	split.add_child(frame)
	frame.add_child(panel)
	_panels.append(panel)


func _transition() -> void:
	if _entrance:
		_entrance.kill()
	if not visible:
		return
	_entrance = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	modulate.a = 0.0
	_entrance.tween_property(self,"modulate:a",1.0,UI.SNAP)
	var offsets := [Vector2(-12,0),Vector2(7,0),Vector2(0,-10)]
	for i in _panels.size():
		# A container may perform an initial sort after the panel is shown.
		_entrance.tween_property(_panels[i],"position",Vector2.ZERO,UI.SNAP).from(offsets[i])


func setup(catalog) -> void:
	registry = catalog
	theme = UI.ui_theme(true)
	var layout := UI.column(self,2)
	layout.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var tools := UI.row(UI.margin(UI.panel(layout,UI.DOCK,UI.EDGE),12,6),7)
	UI.button(tools,"返回大厅",leave.emit,"pro","ESC")
	UI.label(tools,"   STUDIO   ",16,UI.PAPER).add_theme_font_override("font",UI.display())
	UI.divider(tools,20)
	title = UI.label(tools,"",15,UI.PAPER,true)
	mode = UI.performance(tools,_transport.bind("mode"))
	undo = UI.button(tools,"撤销",history.emit.bind(false),"pro")
	redo = UI.button(tools,"重做",history.emit.bind(true),"pro")
	save = UI.button(tools,"保存工程",_submit.bind(true),"pro","CTRL+S")
	UI.button(tools,"演出模式",close.emit,"pro","TAB")
	var vertical := VSplitContainer.new()
	vertical.size_flags_vertical = UI.FILL
	layout.add_child(vertical)
	var sides := HSplitContainer.new()
	sides.size_flags_vertical = UI.FILL
	vertical.add_child(sides)
	var left := TabContainer.new()
	_mount_dock(sides,left,Vector2(226,0))
	for tree in [structure,library]:
		tree.name = "项目结构" if tree==structure else "资产库"
		tree.hide_root = true
		tree.item_selected.connect(_select.bind(tree))
		left.add_child(tree)
	var main := HSplitContainer.new()
	main.size_flags_horizontal = UI.FILL
	sides.add_child(main)
	var center := UI.column(main,0)
	center.size_flags_horizontal = UI.FILL
	center.custom_minimum_size.x = 430
	var strip := UI.row(UI.margin(UI.panel(center,UI.DOCK),10,4),8)
	UI.label(strip,"节目监视器",14,UI.SECONDARY)
	UI.divider(strip,16)
	for option in [lens,listener]:
		option.fit_to_longest_item = false
		option.custom_minimum_size.x = 118
		option.focus_mode = FOCUS_NONE
		option.size_flags_horizontal = UI.FILL
		strip.add_child(option)
	lens.item_selected.connect(_camera)
	listener.item_selected.connect(func(i): stage.command("receiver",i-1))
	fps = UI.number(strip,"— FPS",17)
	fps.custom_minimum_size.x = 82
	fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slot.size_flags_vertical = UI.FILL
	slot.custom_minimum_size.y = 180
	center.add_child(slot)
	UI.ticks(slot,11)
	var right := VSplitContainer.new()
	_mount_dock(main,right,Vector2(410,396))
	var properties := UI.column(UI.margin(UI.panel(right,UI.DOCK),8,5),2)
	inspector = UI.label(properties,"属性",14,UI.PAPER,true)
	attrs.columns = 2
	attrs.hide_root = true
	attrs.set_column_expand_ratio(1,2)
	attrs.custom_minimum_size.y = 123
	attrs.size_flags_vertical = UI.FILL
	properties.add_child(attrs)
	_code(right)
	var base := PanelContainer.new()
	base.add_theme_stylebox_override("panel",UI.box(UI.DOCK,UI.EDGE))
	_mount_dock(vertical,base,Vector2(0,174))
	var bottom := UI.column(base,3)
	var transport := UI.row(UI.margin(bottom,9,4))
	UI.label(transport,"时间线",15,UI.PAPER)
	UI.divider(transport,20)
	info = UI.number(transport,"",18,UI.PAPER,true)
	play = UI.button(transport,"暂停",_transport.bind("play"),"pro")
	loop = UI.button(transport,"循环",_transport.bind("loop"),"pro")
	timeline.custom_minimum_size.y = 124
	timeline.size_flags_vertical = UI.FILL
	bottom.add_child(timeline)
	# Preserve useful widths at 1440 px but allow compact split positions.
	sides.split_offset = 26
	main.split_offset = -70
	right.split_offset = 22
	vertical.split_offset = -12
	visibility_changed.connect(_transition)


func _code(right: Control) -> void:
	var dock := UI.panel(right,UI.DOCK)
	dock.size_flags_vertical = UI.FILL
	var code := UI.column(UI.margin(dock,8,6),6)
	var tools := UI.row(code,5)
	UI.label(tools,"AI  /  .ghall",14,UI.PAPER,true)
	UI.button(tools,"复制给 AI",_copy,"pro")
	check = UI.button(tools,"校验并应用",_submit.bind(false),"pro_active")
	code.add_child(editor)
	editor.size_flags_vertical = UI.FILL
	editor.custom_minimum_size.y = 144
	editor.gutters_draw_line_numbers = true
	editor.highlight_current_line = true
	editor.draw_tabs = false
	editor.indent_use_spaces = true
	editor.scroll_past_end_of_file = false
	editor.add_theme_font_override("font",UI.mono())
	editor.add_theme_font_size_override("font_size",15)
	editor.add_theme_color_override("background_color",UI.BASE)
	editor.add_theme_color_override("current_line_color",Color("23303e"))
	editor.add_theme_color_override("line_number_color",UI.DIM)
	editor.add_theme_color_override("font_color",UI.PAPER)
	var highlighter := CodeHighlighter.new()
	highlighter.number_color = Color("c5def2")
	highlighter.symbol_color = UI.DIM
	for keyword in ["ghall","audio","score","mat","room","inst","mic","voice","bar","batch","key","performance","player","conductor"]:
		highlighter.add_keyword_color(keyword,Color("a1bdce"))
	highlighter.add_color_region("//","",UI.DIM,true)
	editor.syntax_highlighter = highlighter
	editor.text_changed.connect(func():
		_clear_error()
		report("未应用的修改   ·   离开前请按 Ctrl+S 保存" if editor.text != stage.session.source else "已同步")
	)
	notice = UI.label(code,"",13,UI.SECONDARY)
	notice.clip_text = true
	notice.custom_minimum_size.y = 22


func _copy() -> void:
	DisplayServer.clipboard_set(editor.text)
	report("已复制当前 .ghall，可粘贴给 AI")


func _submit(write: bool) -> void:
	apply.emit(editor.text,write)


func _transport(cmd: String) -> void:
	stage.command(cmd)
	sync()


func _camera(index: int) -> void:
	if index < stage.rig.MOVES.size():
		stage.command("move",index)
	else:
		stage.command("fixed",index-stage.rig.MOVES.size())


func _select(tree: Tree) -> void:
	var item := tree.get_selected()
	if not item or not item.get_metadata(0) is Dictionary:
		return
	inspector.text = "属性   /   " + item.get_text(0)
	attrs.clear()
	var root := attrs.create_item()
	var values: Dictionary = item.get_metadata(0)
	for prop in values:
		var line := attrs.create_item(root)
		line.set_text(0,prop)
		line.set_custom_color(0,UI.SECONDARY)
		line.set_text(1,str(values[prop]))
		line.set_tooltip_text(1,str(values[prop]))


func _item(tree: Tree, parent: TreeItem, text: String, data: Dictionary) -> TreeItem:
	var line := tree.create_item(parent)
	line.set_text(0,text)
	line.set_tooltip_text(0,text)
	line.set_metadata(0,data)
	return line


func _populate(session) -> void:
	structure.clear()
	var root := structure.create_item()
	var first: TreeItem
	for group in [["场馆",[session.room]],["乐器",session.instruments],["收音机位",session.mics]]:
		var section := _item(structure,root,group[0],{"数量":group[1].size()})
		for obj in group[1]:
			var data := {"资产 ID":obj.visual,"朝向 °":obj.rot}
			if obj.has("model"):
				data["物理模型"] = obj.model
			data["尺寸 m" if group[0]=="场馆" else "位置 m"] = obj.pos
			var line := _item(structure,section,obj.id,data)
			if not first:
				first = line
	for podium in session.conductors:
		_item(structure,root,"指挥 · "+podium.id,{"资产 ID":podium.visual,"位置 m":podium.pos,"朝向 °":podium.rot})
	if not session.players.is_empty():
		var artists := _item(structure,root,"乐手",{"数量":session.players.size()})
		for artist in session.players:
			_item(structure,artists,artist.id,{"资产 ID":artist.visual,"乐器":session.instruments[artist.source].id})
	var tracks := _item(structure,root,"声部",{"速度":session.bpm,"小节":session.bars,"拍号":session.meter})
	for voice in session.voices:
		_item(structure,tracks,voice,{"编排":session.voices[voice].detail,"小节":session.bars})
	first.select(0)
	library.clear()
	var base := library.create_item()
	for key in registry.assets:
		var entry: Dictionary = registry.assets[key]
		var resolver := Resolver.new(registry)
		resolver.resolve([entry])
		var state := "已引用" if session.resolver.packs.has(key) else "可用"
		if not resolver.missing.is_empty() or session.resolver.missing.has(key):
			state = "依赖缺失"
		var line := _item(library,base,entry.id,{"包名":entry.title,"版本":entry.version,"状态":state,"类型":entry.kind})
		_item(library,line,"v"+entry.version+"   ·   "+state,line.get_metadata(0))
	for key in session.resolver.missing:
		if not registry.assets.has(key):
			var line := _item(library,base,key,{"状态":session.resolver.missing[key],"显示":"占位模型"})
			line.set_custom_color(0,UI.ALERT)


func bind(concert) -> void:
	stage = concert
	var session = stage.session
	_clear_error()
	editor.text = session.source
	_populate(session)
	lens.clear()
	for label in stage.rig.MOVES:
		lens.add_item("电影 / "+label)
	for label in stage.rig.titles:
		lens.add_item("固定 / "+label)
	listener.clear()
	for label in stage.hud.receivers:
		listener.add_item(label)
	timeline.bind(stage)
	sync()
	report("内置示范 · 保存时创建本地副本" if session.entry.origin=="builtin" else "本地工程")


func sync() -> void:
	UI.show_performance(mode,stage.expressive)
	title.text = stage.session.entry.title + ("   ·   暂停" if not stage.playing else "")
	lens.select(stage.rig.index + (0 if stage.rig.film else stage.rig.MOVES.size()))
	listener.select(stage.receiver+1)
	play.text = "暂停" if stage.playing else "播放"
	loop.text = "循环" if stage.music.looping else "单次"
	loop.add_theme_color_override("font_color",UI.ACCENT if stage.music.looping else UI.SECONDARY)


func controls(busy: bool, history_stack: UndoRedo) -> void:
	undo.disabled = busy or not history_stack.has_undo()
	redo.disabled = busy or not history_stack.has_redo()
	save.disabled = busy
	check.disabled = busy
	editor.editable = not busy


func _clear_error() -> void:
	if _last_error >= 0 and _last_error < editor.get_line_count():
		editor.set_line_background_color(_last_error,Color.TRANSPARENT)
	_last_error = -1
	diagnostic.clear()


func report(message: String, error := false) -> void:
	notice.text = message
	notice.tooltip_text = message
	notice.add_theme_color_override("font_color",UI.ALERT if error else UI.SECONDARY)
	if not error:
		return
	_clear_error()
	var regex := RegEx.create_from_string("^([0-9]+):([0-9]+) \\[(E_[A-Z_]+)\\]")
	var result := regex.search(message)
	if not result:
		return
	diagnostic = {"line":int(result.get_string(1)),"column":int(result.get_string(2)),"code":result.get_string(3)}
	_last_error = clampi(diagnostic.line-1,0,editor.get_line_count()-1)
	editor.set_line_background_color(_last_error,Color("592e3b"))
	editor.set_caret_line(_last_error)
	editor.set_caret_column(diagnostic.column-1)
	editor.center_viewport_to_caret()


func _process(dt: float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(stage):
		return
	_elapsed += dt
	if _elapsed < 0.1:
		return
	_elapsed = 0
	sync()
	fps.text = "%d FPS" % Engine.get_frames_per_second()
	var session = stage.session
	var bar := mini(session.bars,1+floori(timeline.playhead*session.bars))
	info.text = "%d BPM    |    %s    |    BAR %02d / %02d    |    %s / %s" % [
		session.bpm,session.meter,bar,session.bars,UI.timecode(timeline.playhead*session.duration),UI.timecode(session.duration)]
