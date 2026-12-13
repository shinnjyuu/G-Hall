extends Control

signal selected(entry: Dictionary)
signal import_requested(path: String)
signal new_requested(title: String, template: Dictionary)

const UI = preload("res://ui/style.gd")
const Registry = preload("res://library/asset_registry.gd")
const Resolver = preload("res://library/asset_resolver.gd")
const CATEGORIES := {"venue":"场馆","instrument":"乐器","mic":"收音","performer":"乐手"}
var registry: Registry
var body: VBoxContainer
var status: Label
var tabs: Array[Button] = []
var cards: Array[Button] = []
var page := 0
var local_count := 0
var scroll: ScrollContainer
var dialog: FileDialog
var new_form: HBoxContainer
var title_field: LineEdit
var template: OptionButton
var underline := ColorRect.new()
var _slide: Tween
var _line_target := Vector2.ZERO
var _previews := {} # Built-in covers and pack thumbnails only.
var _count: Label


# The hit area and type stay still. Only the photograph and focus rail move.
class CoverFocus extends ColorRect:
	var photo: TextureRect
	var motion: Tween

	func attach(hero: Control, view: TextureRect, hit: Button) -> void:
		photo = view
		hero.add_child(self)
		color = UI.ACCENT
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		anchor_bottom = 1
		offset_left = -5
		offset_right = 0
		hit.mouse_entered.connect(focus.bind(true))
		hit.mouse_exited.connect(focus.bind(false))

	func focus(active: bool) -> void:
		if motion:
			motion.kill()
		photo.pivot_offset = photo.size*0.5
		motion = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		motion.tween_property(self,"position:x",0 if active else -5,UI.SNAP)
		motion.tween_property(photo,"scale",Vector2.ONE*(1.035 if active else 1.0),0.28)


func setup(library: Registry) -> void:
	registry = library
	theme = UI.ui_theme()
	UI.wash(self,[Color("1b2734"),UI.BASE,Color("0a0f14")],[0,0.56,1],Vector2(0.37,1))
	UI.grid(self)
	var layout := UI.column(self,0)
	layout.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var header := UI.panel(layout,UI.GLASS)
	var head := UI.row(UI.margin(header,72,16),11)
	UI.brand(head)
	var gap := Control.new()
	gap.custom_minimum_size.x = 42
	head.add_child(gap)
	UI.keycap(head,"Q")
	tabs.append(UI.button(head,"工程项目",show_page.bind(0)))
	tabs.append(UI.button(head,"资产包库",show_page.bind(1)))
	UI.keycap(head,"E")
	UI.spacer(head)
	UI.button(head,"导入 .ghall",_browse.bind(false),"dark")
	UI.button(head,"导入文件夹",_browse.bind(true),"dark")
	UI.button(head,"＋   新建项目",_toggle_form,"primary")
	UI.rule(layout)
	underline.mouse_filter = MOUSE_FILTER_IGNORE
	underline.color = UI.ACCENT
	add_child(underline)
	head.sort_children.connect(_place_line)
	new_form = UI.row(layout,12)
	new_form.alignment = BoxContainer.ALIGNMENT_CENTER
	new_form.hide()
	UI.label(new_form,"项目名称")
	title_field = LineEdit.new()
	title_field.custom_minimum_size.x = 330
	title_field.max_length = 64
	title_field.placeholder_text = "未命名作品"
	new_form.add_child(title_field)
	template = OptionButton.new()
	for i in registry.demos.size():
		var entry: Dictionary = registry.demos[i]
		# One four-bar starter per venue. Longer arrangements can be copied intact.
		if entry.id in ["vienna_recital","studio_session"]:
			template.add_item(entry.venue,i)
	new_form.add_child(template)
	UI.button(new_form,"创建四小节工程",_create,"primary")
	UI.button(new_form,"取消",new_form.hide)
	title_field.text_submitted.connect(func(_s): _create())
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = UI.FILL
	layout.add_child(scroll)
	var inner := UI.margin(scroll,72,25)
	inner.size_flags_horizontal = UI.FILL
	body = UI.column(inner,16)
	UI.rule(layout)
	var footer := UI.row(UI.margin(UI.panel(layout,UI.GLASS),72,11))
	status = UI.label(footer,"",14,UI.DIM,true)
	_count = UI.number(footer,"",14,UI.DIM)
	show_page(0)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or is_instance_valid(dialog) or title_field.has_focus():
		return
	if not event is InputEventKey or not event.pressed or event.echo or event.get_modifiers_mask() != 0:
		return
	if event.keycode in [KEY_Q,KEY_E]:
		show_page(posmod(page+(-1 if event.keycode==KEY_Q else 1),tabs.size()))
		get_viewport().set_input_as_handled()


func _place_line(animate := false) -> void:
	var tab := tabs[page]
	if tab.size.x <= 0:
		return
	var target := tab.global_position-global_position+Vector2(0,tab.size.y+14)
	underline.size = Vector2(tab.size.x,3)
	# A tab color change can re-sort the header mid-flight.
	if target == _line_target:
		return
	_line_target = target
	if _slide:
		_slide.kill()
	if animate and underline.position.y > 0:
		_slide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_slide.tween_property(underline,"position",target,0.18)
	else:
		underline.position = target


func _toggle_form() -> void:
	show_page(0)
	new_form.visible = not new_form.visible
	if new_form.visible:
		title_field.clear()
		title_field.grab_focus()


func _create() -> void:
	var title := title_field.text.strip_edges()
	if template.selected < 0:
		notice("没有可用模板",true)
		return
	new_form.hide()
	new_requested.emit(title if not title.is_empty() else "未命名作品",registry.demos[template.get_selected_id()])


func notice(message: String, error := false) -> void:
	status.text = message
	status.tooltip_text = message
	status.add_theme_color_override("font_color",UI.ALERT if error else UI.DIM)


func show_page(index: int) -> void:
	var switched := page != index
	page = index
	_count.text = "%02d  PROJECTS    /    %02d  PACKS" % [registry.demos.size()+registry.projects.size(),registry.assets.size()]
	_place_line(switched)
	cards.clear()
	for child in body.get_children():
		body.remove_child(child)
		child.queue_free()
	scroll.scroll_vertical = 0
	for i in tabs.size():
		tabs[i].add_theme_color_override("font_color",UI.PAPER if i==page else UI.DIM)
	notice("拖入 .ghall 或工程文件夹   ·   项目保存在本机，外观由独立资产包提供")
	if page == 1:
		new_form.hide()
		_library()
		return
	var title := UI.row(body)
	UI.label(title,"精选演出",26)
	UI.number(title,"%02d" % registry.demos.size(),22,UI.DIM)
	var featured: HBoxContainer
	for i in registry.demos.size():
		if i%3==0:
			featured = UI.row(body,22)
		_featured(featured,registry.demos[i],i)
	var local := UI.row(body,13)
	UI.label(local,"我的项目",22)
	local_count = registry.projects.size()
	UI.number(local,"%02d" % local_count,19,UI.DIM)
	UI.spacer(local)
	UI.label(local,"本地工程",14,UI.DIM)
	if local_count == 0:
		var empty := UI.row(UI.margin(UI.panel(body,UI.PANEL,UI.EDGE),24,13),14)
		UI.label(empty,"复制精选演出，或拖入 AI 编写的 .ghall 工程。",15,UI.DIM,true)
		UI.button(empty,"选择 .ghall   ↗",_browse.bind(false),"dark")
	else:
		for entry in registry.projects:
			_local_row(entry)


# Read only the two summary lines of a built-in score for display. No native
# session or venue is created by browsing the library.
func _stats(entry: Dictionary) -> Dictionary:
	var result := {"bpm":"—","meter":"—","rate":"—"}
	for line in Registry.score(entry).split("\n"):
		var words := line.strip_edges().replace("\t"," ").split(" ",false)
		if words.is_empty() or words[0] not in ["score","audio"]:
			continue
		for word in words:
			var pair := word.split("=",true,1)
			if pair.size()==2 and result.has(pair[0]):
				result[pair[0]] = pair[1]
	return result


func _preview(entry: Dictionary) -> Texture2D:
	var key: String = entry.path
	if not _previews.has(key):
		_previews[key] = Registry.texture(Registry.jpeg(entry),0 if entry.kind=="project" else 400)
	return _previews[key]


func _featured(parent: Control, entry: Dictionary, index: int) -> void:
	var frame := UI.panel(parent,UI.PANEL,UI.EDGE)
	frame.size_flags_horizontal = UI.FILL
	var column := UI.column(frame,0)
	var hero := Control.new()
	hero.custom_minimum_size.y = 300
	hero.clip_contents = true
	column.add_child(hero)
	var photo := UI.photo(hero,_preview(entry))
	UI.wash(hero,[Color("0e131a30"),Color("0e131a00"),Color("090f17f5")],[0,0.49,1])
	var inset := UI.margin(hero,25,20)
	inset.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var text := UI.column(inset,4)
	var tag := UI.row(text)
	UI.number(UI.margin(UI.panel(tag,UI.GLASS,UI.EDGE),10,3),"NO. %02d" % (index+1),15)
	var orchestra := entry.has("desks")
	if orchestra:
		UI.number(UI.margin(UI.panel(tag,UI.GLASS,UI.ACCENT),9,3),"%02d PARTS    /    %02d BARS" % [entry.desks,entry.bars],14,UI.PAPER)
	UI.spacer(text)
	var caption := UI.row(text)
	var block := UI.column(caption,2)
	block.size_flags_horizontal = UI.FILL
	UI.label(block,entry.subtitle if orchestra else entry.track,16,UI.SECONDARY,true)
	UI.label(block,entry.short if orchestra else entry.venue,28,UI.PAPER,true)
	var play := Control.new()
	play.custom_minimum_size = Vector2(46,46)
	play.size_flags_vertical = SIZE_SHRINK_CENTER
	caption.add_child(play)
	UI.ticks(hero,11)
	var hit := _hit(hero,entry)
	play.draw.connect(func():
		var lit := hit.is_hovered()
		play.draw_rect(Rect2(Vector2.ZERO,play.size),UI.ACCENT if lit else UI.GLASS)
		play.draw_rect(Rect2(Vector2.ONE*0.5,play.size-Vector2.ONE),UI.ACCENT if lit else UI.SECONDARY,false,1)
		play.draw_colored_polygon(PackedVector2Array([Vector2(17,13),Vector2(33,23),Vector2(17,33)]),UI.BASE if lit else UI.PAPER)
	)
	hit.mouse_entered.connect(play.queue_redraw)
	hit.mouse_exited.connect(play.queue_redraw)
	CoverFocus.new().attach(hero,photo,hit)
	cards.append(hit)
	var stats := _stats(entry)
	var strip := UI.row(UI.margin(column,15,10),12)
	UI.metric(strip,"速度   BPM",stats.bpm)
	UI.divider(strip,32)
	UI.metric(strip,"拍号",stats.meter)
	UI.divider(strip,32)
	UI.metric(strip,"采样率   Hz",stats.rate)
	UI.divider(strip,32)
	UI.metric(strip,"时长",UI.timecode(entry.duration_s))
	UI.rule(column)
	var tools := UI.row(UI.margin(column,12,3),5)
	UI.label(tools,"   内置示范   /   只读",14,UI.DIM,true)
	_actions(tools,entry)


func _hit(parent: Control, entry: Dictionary) -> Button:
	var b := Button.new()
	b.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	b.tooltip_text = "打开  " + entry.title
	b.focus_mode = FOCUS_NONE
	b.add_theme_stylebox_override("normal",StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover",UI.box(Color("f4f7fa07"),UI.ACCENT))
	b.add_theme_stylebox_override("pressed",UI.box(Color("0000001e")))
	b.pressed.connect(selected.emit.bind(entry))
	UI.full(parent,b)
	return b


func _local_row(entry: Dictionary) -> void:
	var row := UI.row(UI.margin(UI.panel(body,UI.PANEL,UI.EDGE),14,9),20)
	var thumb := Control.new()
	thumb.custom_minimum_size = Vector2(92,52)
	row.add_child(thumb)
	UI.photo(thumb,Registry.texture(registry.cover(entry),224))
	_hit(thumb,entry)
	var open := UI.button(row,entry.title,selected.emit.bind(entry))
	open.alignment = HORIZONTAL_ALIGNMENT_LEFT
	open.clip_text = true
	open.size_flags_horizontal = UI.FILL
	var resolver := Resolver.new(registry)
	resolver.resolve(entry.dependencies)
	UI.label(row,entry.venue.left(24) if resolver.missing.is_empty() else "部分外观缺失",14,UI.DIM)
	UI.number(row,UI.timecode(entry.duration_s),18)
	_actions(row,entry)


func _actions(parent: Control, entry: Dictionary) -> void:
	UI.button(parent,"复制",_duplicate.bind(entry))
	UI.button(parent,"导出",_browse.bind(true,entry))


func _duplicate(entry: Dictionary) -> void:
	var copy := registry.copy_project(entry)
	show_page(0)
	notice("已复制到我的项目  ·  "+copy.title if copy else registry.local.error,not copy)


func _library() -> void:
	UI.label(body,"已安装资产   /   %02d" % registry.assets.size(),25)
	for entry in registry.assets.values():
		var row := UI.row(UI.margin(UI.panel(body,UI.PANEL,UI.EDGE),18,12),24)
		var preview := Control.new()
		preview.custom_minimum_size = Vector2(166,93)
		row.add_child(preview)
		UI.photo(preview,_preview(entry))
		var resolver := Resolver.new(registry)
		resolver.resolve([entry])
		var text := UI.column(row,6)
		text.size_flags_horizontal = UI.FILL
		UI.label(text,CATEGORIES[entry.kind]+"    /    "+entry.title,18,UI.PAPER,true)
		UI.number(text,entry.id+"      v"+entry.version,16,UI.DIM)
		UI.label(row,"已就绪" if resolver.missing.is_empty() else "缺少依赖",15,UI.SECONDARY if resolver.missing.is_empty() else UI.ALERT)


func _browse(folder: bool, exporting := {}) -> void:
	if is_instance_valid(dialog):
		return
	dialog = FileDialog.new()
	dialog.use_native_dialog = false
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR if folder else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "选择导出位置" if exporting else "导入工程文件夹" if folder else "导入乐谱"
	if not folder:
		dialog.add_filter("*.ghall","G-Hall")
		dialog.file_selected.connect(import_requested.emit)
	elif exporting:
		dialog.dir_selected.connect(func(path):
			var saved := registry.copy_project(exporting,path)
			notice("已导出  " + saved.path if saved else registry.local.error,not saved)
		)
	else:
		dialog.dir_selected.connect(import_requested.emit)
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free()
	)
	add_child(dialog)
	dialog.popup_centered_ratio(0.68)
