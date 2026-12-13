extends Control
## The outer alpha is owned by the app's synchronized picture / volume fade.
## Only the inner presentation and progress readout animate independently.

signal cancel
const UI = preload("res://ui/style.gd")
var title: Label
var meta: Label
var phase: Label
var percent: Label
var progress: ProgressBar
var photo: TextureRect
var back: Button
var plate: PanelContainer
var _intro: Tween
var _target := 0.0


func _ready() -> void:
	theme = UI.ui_theme()
	var base := ColorRect.new()
	base.color = UI.BASE
	UI.full(self,base)
	photo = UI.photo(self,null)
	photo.modulate = Color("8094b15c")
	UI.wash(self,[Color("0e131ad4"),Color("101a2773"),Color("0e131af5")],[0,0.52,1])
	UI.grid(self)
	var center := CenterContainer.new()
	UI.full(self,center)
	plate = UI.panel(center,UI.GLASS,UI.EDGE)
	plate.custom_minimum_size.x = 616
	var block := UI.column(UI.margin(plate,32,28),12)
	var head := UI.row(block)
	UI.brand(head)
	UI.spacer(head)
	percent = UI.number(head,"",26)
	title = UI.label(block,"",29,UI.PAPER,true)
	meta = UI.label(block,"",15,UI.SECONDARY,true)
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.max_value = 1.0
	progress.step = 0.001
	progress.custom_minimum_size.y = 3
	progress.add_theme_stylebox_override("background",UI.box(Color("ffffff24")))
	progress.add_theme_stylebox_override("fill",UI.box(UI.ACCENT))
	block.add_child(progress)
	phase = UI.label(block,"",15,UI.DIM)
	UI.ticks(plate,10)
	back = UI.button(self,"返回大厅",cancel.emit,"dark","ESC")
	back.position = Vector2(42,32)
	hide()


func present(entry: Dictionary, cover: Texture2D, opening: bool) -> void:
	photo.texture = cover
	title.text = entry.title
	meta.text = "%s     /     %s     /     %s" % [entry.venue,entry.track,UI.timecode(entry.duration_s)]
	back.visible = opening
	modulate.a = 1.0 if opening else 0.0
	show()
	if _intro:
		_intro.kill()
	plate.modulate.a = 0.0 if opening else 1.0
	if opening:
		_intro = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_intro.tween_property(plate,"modulate:a",1.0,UI.SNAP)
	step("正在校验演出乐谱" if opening else "正在结束演出",0.04 if opening else 1.0)
	_set_progress(_target)


func step(text: String, value: float) -> void:
	phase.text = text
	_target = value


func _set_progress(value: float) -> void:
	progress.value = value
	percent.text = "%02d%%" % roundi(progress.value*100)


func _process(dt: float) -> void:
	if visible and not is_equal_approx(progress.value,_target):
		_set_progress(move_toward(progress.value,_target,dt*4.5))


func reset() -> void:
	hide()
	photo.texture = null
