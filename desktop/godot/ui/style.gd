extends RefCounted

const BASE := Color("0e131a")
const DOCK := Color("161d26")
const PANEL := Color("161d26c7")
const GLASS := Color("0e131abf")
const EDGE := Color("ffffff1f")
const PAPER := Color("f4f7fa")
const DIM := Color("8f9caa")
const SECONDARY := Color("bac5d0")
const ACCENT := Color("ff7a1a")
const FOCUS := Color("f28c28")
const ALERT := Color("ff9099")
const FILL := Control.SIZE_EXPAND_FILL
const SNAP := 0.16

static var _mono: SystemFont
static var _display: SystemFont


static func mono() -> Font:
	if not _mono:
		_mono = SystemFont.new()
		_mono.font_names = ["Consolas", "Cascadia Mono", "DejaVu Sans Mono"]
	return _mono


static func display() -> Font:
	if not _display:
		_display = SystemFont.new()
		_display.font_names = ["Bahnschrift", "DIN Next LT Pro", "Segoe UI"]
		_display.font_weight = 600
	return _display


static func ui_theme(pro := false) -> Theme:
	var design := Theme.new()
	var font := SystemFont.new()
	font.font_names = ["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"]
	design.default_font = font
	design.default_font_size = 14 if pro else 16
	for control in ["Label","Button","LineEdit","OptionButton","Tree","TabContainer","PopupMenu","CodeEdit"]:
		design.set_color("font_color",control,PAPER)
		design.set_color("font_hover_color",control,PAPER)
		design.set_color("font_selected_color",control,PAPER)
		design.set_color("font_pressed_color",control,PAPER)
		design.set_color("font_disabled_color",control,DIM)
	for control in ["LineEdit","CodeEdit","OptionButton","Button"]:
		var pad := 6 if pro else 8
		design.set_stylebox("normal",control,box(BASE,EDGE,0,pad))
		design.set_stylebox("focus",control,box(Color.TRANSPARENT,ACCENT))
		design.set_stylebox("hover",control,box(Color("293442"),EDGE,0,pad))
		design.set_stylebox("pressed",control,box(Color("202a35"),ACCENT,0,pad))
		design.set_color("selection_color",control,Color("425668"))
		design.set_color("caret_color",control,PAPER)
	for control in ["TabContainer","TabBar"]:
		design.set_stylebox("panel",control,box(DOCK))
		design.set_stylebox("tab_selected",control,rail(DOCK,SIDE_BOTTOM,9))
		design.set_stylebox("tab_unselected",control,box(BASE,Color.TRANSPARENT,0,9))
		design.set_stylebox("tab_hovered",control,box(Color("242e39"),Color.TRANSPARENT,0,9))
		design.set_color("font_unselected_color",control,DIM)
	design.set_stylebox("panel","Tree",box(DOCK,Color.TRANSPARENT,0,5))
	design.set_stylebox("focus","Tree",StyleBoxEmpty.new())
	design.set_stylebox("panel","PopupMenu",box(DOCK,EDGE,0,5))
	design.set_stylebox("panel","Panel",box(DOCK,EDGE))
	design.set_stylebox("panel","PanelContainer",box(DOCK))
	for state in ["selected","selected_focus","hovered_selected","hovered_selected_focus"]:
		design.set_stylebox(state,"Tree",rail(Color("313740"),SIDE_LEFT))
	design.set_stylebox("hovered","Tree",box(Color("232e39")))
	design.set_stylebox("hover","PopupMenu",rail(Color("303943"),SIDE_LEFT))
	design.set_color("guide_color","Tree",EDGE)
	design.set_constant("v_separation","Tree",9)
	design.set_constant("separation","SplitContainer",6)
	for control in ["HScrollBar","VScrollBar"]:
		design.set_stylebox("scroll",control,box(BASE))
		for state in ["grabber","grabber_highlight","grabber_pressed"]:
			design.set_stylebox(state,control,box(Color("465360") if state=="grabber" else DIM,Color.TRANSPARENT,0,4))
	return design


static func rail(fill: Color, side: Side, padding := 0) -> StyleBoxFlat:
	var style := box(fill,Color.TRANSPARENT,0,padding)
	style.set_border_width(side,2)
	style.border_color = ACCENT
	return style


static func box(color: Color, edge := Color.TRANSPARENT, corner := 0, padding := 0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_content_margin_all(padding)
	if edge.a > 0:
		style.set_border_width_all(1)
		style.border_color = edge
	style.set_corner_radius_all(corner)
	return style


static func full(parent: Node, child: Control) -> void:
	parent.add_child(child)
	child.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


static func margin(parent: Control, x: int, y: int) -> MarginContainer:
	var m := MarginContainer.new()
	for side in ["left","right","top","bottom"]:
		m.add_theme_constant_override("margin_"+side,x if side in ["left","right"] else y)
	parent.add_child(m)
	return m


static func row(parent: Control, gap := 10) -> HBoxContainer:
	var c := HBoxContainer.new()
	c.add_theme_constant_override("separation",gap)
	parent.add_child(c)
	return c


static func column(parent: Control, gap := 10) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.add_theme_constant_override("separation",gap)
	parent.add_child(c)
	return c


static func panel(parent: Control, color: Color, border := Color.TRANSPARENT, radius := 0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel",box(color,border,radius))
	parent.add_child(p)
	return p


static func spacer(parent: Control) -> void:
	var item := Control.new()
	item.size_flags_horizontal = FILL
	item.size_flags_vertical = FILL
	parent.add_child(item)


static func rule(parent: Control, color := EDGE) -> void:
	var r := ColorRect.new()
	r.custom_minimum_size.y = 1
	r.color = color
	parent.add_child(r)


static func label(parent: Control, text: String, size := 15, ink := PAPER, expand := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size",size)
	l.add_theme_color_override("font_color",ink)
	if expand:
		l.size_flags_horizontal = FILL
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = text
	parent.add_child(l)
	return l


static func number(parent: Control, text: String, size := 20, ink := PAPER, expand := false) -> Label:
	var value := label(parent,text,size,ink,expand)
	value.add_theme_font_override("font",mono())
	return value


static func metric(parent: Control, caption: String, value: String, points := 25) -> Label:
	var group := column(parent,0)
	group.size_flags_horizontal = FILL
	label(group,caption,12,SECONDARY)
	return number(group,value,points)


static func divider(parent: Control, height := 24) -> void:
	var center := CenterContainer.new()
	parent.add_child(center)
	var line := ColorRect.new()
	line.color = EDGE
	line.custom_minimum_size = Vector2(1,height)
	center.add_child(line)


static func button(parent: Control, title: String, action: Callable, kind := "plain", key := "") -> Button:
	var b := Button.new()
	b.text = title
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_NONE
	var pro := kind.begins_with("pro")
	var primary := kind in ["primary","pro_active"]
	var ink := BASE if primary else PAPER
	var base := Color.TRANSPARENT
	if kind in ["dark","pro"]:
		base = Color("ffffff09")
	var inset := 0
	if not key.is_empty():
		var cap := keycap(b,key)
		cap.set_anchors_preset(Control.PRESET_CENTER_LEFT)
		cap.offset_left = 9
		cap.offset_right = 9 + cap.custom_minimum_size.x
		cap.offset_top = -11
		cap.offset_bottom = 11
		inset = int(cap.custom_minimum_size.x) + 7
	for state in ["normal","pressed","hover","disabled"]:
		var bg := base
		var edge := EDGE if kind in ["dark","pro"] else Color.TRANSPARENT
		if state in ["hover","pressed"]:
			bg = Color("ffffff15")
			edge = FOCUS
		if primary:
			bg = ACCENT if state=="normal" else Color("ff984c")
			edge = Color.TRANSPARENT
		if state=="disabled":
			bg = Color("ffffff05")
			edge = Color.TRANSPARENT
		var style := box(bg,edge,0,6 if pro else 9)
		style.content_margin_left += 3+inset
		style.content_margin_right += 3
		b.add_theme_stylebox_override(state,style)
	for state in ["font_color","font_hover_color","font_pressed_color"]:
		b.add_theme_color_override(state,ink)
	b.add_theme_font_size_override("font_size",14 if pro else 15)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


static func keycap(parent: Control, key: String) -> PanelContainer:
	var badge := panel(parent,Color("f4f7fa0e"),Color("e0edfa99"),1)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.custom_minimum_size = Vector2(maxi(22,ceili(mono().get_string_size(key,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x)+11),22)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var legend := number(badge,key,14)
	legend.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	legend.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return badge


static func photo(parent: Control, texture: Texture2D) -> TextureRect:
	var view := TextureRect.new()
	view.texture = texture
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	full(parent,view)
	return view


static func wash(parent: Control, colors: Array, stops: Array, to := Vector2.DOWN) -> void:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array(stops)
	gradient.colors = PackedColorArray(colors)
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_to = to
	var view := photo(parent,texture)
	view.stretch_mode = TextureRect.STRETCH_SCALE


# Hairlines are drawn only when the control is resized or redrawn.
static func grid(parent: Control) -> void:
	var plane := Control.new()
	plane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	full(parent,plane)
	plane.draw.connect(func():
		var spacing := 36
		var tint := Color("e0f1ff08")
		for x in range(0,ceili(plane.size.x),spacing):
			plane.draw_line(Vector2(x,0),Vector2(x,plane.size.y),tint)
		for y in range(0,ceili(plane.size.y),spacing):
			plane.draw_line(Vector2(0,y),Vector2(plane.size.x,y),tint)
			if y % (spacing*4) == 0:
				for x in range(0,ceili(plane.size.x),spacing*4):
					var p := Vector2(x,y)
					plane.draw_line(p-Vector2(3,0),p+Vector2(3,0),EDGE)
					plane.draw_line(p-Vector2(0,3),p+Vector2(0,3),EDGE)
	)


static func ticks(parent: Control, length := 8) -> void:
	var frame := Control.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	full(parent,frame)
	frame.draw.connect(func():
		for x in [0,1]:
			for y in [0,1]:
				var p := (frame.size-Vector2.ONE)*Vector2(x,y)+Vector2(0.5,0.5)
				var ink := Color("e1effe80")
				frame.draw_line(p,p+Vector2((1-2*x)*length,0),ink,1)
				frame.draw_line(p,p+Vector2(0,(1-2*y)*length),ink,1)
	)


static func brand(parent: Control) -> void:
	var mark := Control.new()
	mark.custom_minimum_size = Vector2(34,34)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(mark)
	mark.draw.connect(func():
		var c := (mark.size * 0.5).round()
		for i in 7:
			var h: int = [5,13,22,14,26,16,7][i]
			mark.draw_rect(Rect2(c.x-13+4*i,c.y-floorf(h*0.5),2,h),PAPER)
	)
	var word := label(parent,"G-HALL",22)
	word.add_theme_font_override("font",display())


static func timecode(seconds: float) -> String:
	var duration := roundi(seconds)
	return "%02d:%02d" % [floori(duration/60.0),duration%60]


# Shared by both interfaces. P auditions the other performance without
# writing to the score or losing the user's pending CodeEdit changes.
static func performance(parent: Control, toggle: Callable) -> Button:
	var b := button(parent,"",toggle,"pro","P")
	b.custom_minimum_size.x = 208
	b.tooltip_text = "实时对照两种演奏，工程默认值由 performance mode 指定"
	var items := row(b,8)
	items.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	items.offset_left = 42
	items.offset_right = -8
	items.alignment = BoxContainer.ALIGNMENT_CENTER
	for name in ["LIVE 仿真","LAB 科学"]:
		var option := label(items,name,14)
		option.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items.name = "Choices"
	return b


static func show_performance(b: Button, live: bool) -> void:
	if b.get_meta("live",-1) == int(live):
		return
	b.set_meta("live",int(live))
	var items := b.get_node("Choices")
	for i in 2:
		var option := items.get_child(i) as Label
		var active := i == int(not live)
		option.add_theme_color_override("font_color",ACCENT if active else SECONDARY)
		option.add_theme_stylebox_override("normal",rail(Color.TRANSPARENT,SIDE_BOTTOM,2) if active else box(Color.TRANSPARENT,Color.TRANSPARENT,0,2))
