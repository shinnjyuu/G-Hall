extends Control

const Registry = preload("res://library/asset_registry.gd")
const Session = preload("res://project_session.gd")
const Concert = preload("res://concert.tscn")
const Hub = preload("res://ui/hub.gd")
const Curtain = preload("res://ui/curtain.gd")
const Studio = preload("res://ui/studio.gd")
const UI = preload("res://ui/style.gd")

enum State { HUB, IMPORTING, LOADING, LIVE, CLOSING }
var state := State.HUB
var project_root := "user://projects"
var registry: Registry
var hub := Hub.new()
var curtain := Curtain.new()
var studio: Studio
var stage
var screen: SubViewportContainer
var viewport: SubViewport
var history := UndoRedo.new()
var editing := false
var _cancel := false
var _quitting := false
var _updating := false
var _saved := ""


func _ready() -> void:
	get_tree().auto_accept_quit = false
	get_window().gui_embed_subwindows = true
	get_window().files_dropped.connect(_drop)
	registry = Registry.new(project_root)
	var backdrop := ColorRect.new()
	backdrop.color = Color("111214")
	UI.full(self,backdrop)
	UI.full(self,hub)
	hub.setup(registry)
	hub.selected.connect(open_project)
	hub.import_requested.connect(import_project)
	hub.new_requested.connect(new_project)
	UI.full(self,curtain)
	curtain.cancel.connect(return_home)
	history.max_steps = 32


func _exit_tree() -> void:
	history.free()


func _drop(files: PackedStringArray) -> void:
	if state == State.HUB and files.size() == 1:
		import_project(files[0])


func new_project(title: String, template: Dictionary) -> void:
	var source := Registry.score(template)
	var text := source.split("voice ",true,1)[0] + "voice melody inst=harp vel=0.70\n"
	for i in 4:
		text += "bar melody %d | %s:w |\n" % [i+1,["C4","E4","G4","C5"][i]]
	text += "\nbatch " + source.split("batch ",true,1)[1]
	await _import({"title":title,"text":text,"track":"四小节习作","cover":registry.cover(template)})


func import_project(path: String) -> void:
	if state != State.HUB:
		return
	var item := registry.local.read_import(path)
	if item.is_empty():
		hub.notice(registry.local.error,true)
		return
	await _import(item)


func _import(item: Dictionary) -> void:
	if state != State.HUB:
		return
	state = State.IMPORTING
	hub.notice("正在校验工程…")
	var candidate := Session.new()
	var message := await candidate.prepare(get_tree(),registry,item,item.text)
	if not message.is_empty():
		hub.notice(message,true)
	else:
		var cover: PackedByteArray = item.cover
		if not Registry.texture(cover):
			cover = _cover_for(candidate)
		var entry := registry.local.store(candidate.describe(item.title,item.get("track","")),item.text,cover)
		candidate.discard()
		if entry.is_empty():
			hub.notice(registry.local.error,true)
		else:
			registry.refresh()
			hub.show_page(0)
			hub.notice("已加入我的项目   ·   "+entry.title)
	state = State.HUB
	if _quitting:
		get_tree().quit()


func _cover_for(session: Session) -> PackedByteArray:
	var pack: Dictionary = session.resolver.packs.get("venue/"+session.room.visual,{})
	if not pack.is_empty():
		return registry.cover(pack)
	return registry.cover(registry.demos[0]) if not registry.demos.is_empty() else PackedByteArray()


func open_project(entry: Dictionary) -> void:
	if state != State.HUB:
		return
	state = State.LOADING
	_cancel = false
	hub.hide()
	curtain.present(entry,Registry.texture(registry.cover(entry)),true)
	await get_tree().process_frame
	var session := Session.new()
	var message := await session.prepare(get_tree(),registry,entry,Registry.score(entry))
	if not message.is_empty() or _cancel:
		session.discard()
		_home(message)
		return
	_saved = session.source
	curtain.step("正在载入场馆与 Cycles 光照",0.16)
	await session.load_visuals(get_tree(),_progress)
	if _cancel:
		session.discard()
		_home()
		return
	curtain.step("正在布置舞台与收音机位",0.86)
	await get_tree().process_frame
	_build_screen()
	_mount(session)
	studio = Studio.new()
	UI.full(self,studio)
	studio.setup(registry)
	studio.bind(stage)
	studio.hide()
	studio.close.connect(toggle_studio)
	studio.leave.connect(return_home)
	studio.apply.connect(apply_source)
	studio.history.connect(step_history)
	studio.controls(false,history)
	move_child(curtain,-1)
	curtain.step("演出即将开始" if session.resolver.missing.is_empty() else "部分外观以占位模型显示",1.0)
	# Prime the viewport, shaders and one-shot probes behind an opaque curtain.
	for i in 4:
		await get_tree().process_frame
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
	if not _cancel:
		stage.begin()
		await _fade(true,0.52)
	if _cancel:
		await _unload()
		return
	curtain.reset()
	state = State.LIVE


func _progress(amount: float) -> void:
	if not _cancel:
		curtain.step("正在载入场馆与 Cycles 光照",0.16+0.69*amount)


func _build_screen() -> void:
	screen = SubViewportContainer.new()
	screen.name = "Performance"
	screen.stretch = true
	screen.size = size
	add_child(screen)
	move_child(curtain,-1)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.msaa_3d = ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d")
	viewport.use_taa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa")
	viewport.use_debanding = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	screen.add_child(viewport)


func _mount(session: Session) -> void:
	stage = Concert.instantiate()
	viewport.add_child(stage)
	stage.mount(session)
	stage.music.volume_linear = 0.0
	stage.hud.visible = not editing
	stage.leave.connect(return_home)
	stage.edit.connect(toggle_studio)


func _fade(enter: bool, seconds: float) -> void:
	var tween := create_tween().set_parallel()
	tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(curtain,"modulate:a",0.0 if enter else 1.0,seconds)
	tween.tween_property(stage.music,"volume_linear",1.0 if enter else 0.0,seconds)
	if enter:
		while tween.is_running():
			await get_tree().process_frame
			if _cancel:
				tween.kill()
				await _fade(false,0.15)
				return
	else:
		await tween.finished


func return_home() -> void:
	if state == State.LOADING or _updating:
		_cancel = true
		curtain.step("正在结束加载",1.0)
		curtain.back.hide()
		return
	if state != State.LIVE:
		return
	state = State.CLOSING
	curtain.present(stage.session.entry,Registry.texture(registry.cover(stage.session.entry)),false)
	await _fade(false,0.23)
	await _unload()


func _unload() -> void:
	state = State.CLOSING
	stage.stop_audio()
	history.clear_history()
	editing = false
	studio.queue_free()
	screen.queue_free()
	stage = null
	viewport = null
	screen = null
	studio = null
	# Wait for deferred node deletion and AudioServer playback retirement.
	await get_tree().process_frame
	await get_tree().create_timer(maxf(0.10,2.0*AudioServer.get_output_latency())).timeout
	_home()


func _home(message := "") -> void:
	_saved = ""
	_cancel = false
	registry.refresh()
	hub.show_page(0)
	if not message.is_empty():
		hub.notice(message,true)
	hub.show()
	curtain.reset()
	state = State.HUB
	if _quitting:
		get_tree().quit()


func toggle_studio() -> void:
	if state != State.LIVE or _updating:
		return
	editing = not editing
	stage.hud.close_menu()
	stage.hud.visible = not editing
	studio.visible = editing
	if editing:
		studio.sync()
	else:
		studio.editor.release_focus()
		stage.hud.wake()
	_layout_screen()


func _layout_screen() -> void:
	var area := studio.slot.get_global_rect() if editing else Rect2(Vector2.ZERO,size)
	if area.size.x > 0 and area.size.y > 0:
		screen.position = area.position
		screen.size = area.size


func _process(_delta: float) -> void:
	if is_instance_valid(screen):
		_layout_screen()


func _input(event: InputEvent) -> void:
	if state == State.HUB or state == State.IMPORTING:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				return_home()
			KEY_TAB:
				toggle_studio()
			KEY_P:
				if state != State.LIVE or (editing and studio.editor.has_focus()) or event.is_command_or_control_pressed():
					return
				stage.command("mode")
				if editing:
					studio.sync()
			KEY_S:
				if editing and event.is_command_or_control_pressed():
					apply_source(studio.editor.text,true)
				else:
					return
			_:
				if state != State.LIVE or editing:
					return
				stage.handle_input(event)
		get_viewport().set_input_as_handled()
	elif state == State.LIVE and not editing:
		stage.handle_input(event)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_node_ready():
		_quitting = true
		if state == State.HUB:
			get_tree().quit()
		else:
			return_home()


func step_history(forward: bool) -> void:
	if _updating or state != State.LIVE:
		return
	if forward:
		history.redo()
	else:
		history.undo()


func apply_source(text: String, save := false, restoring := false) -> void:
	if state != State.LIVE or _updating:
		return
	_updating = true
	studio.controls(true,history)
	studio.report("正在后台校验…")
	var current: Session = stage.session
	var candidate := Session.new()
	# New references come from the validated DSL. Keep pinned versions of
	# references still used by the score, never stale visual dependencies.
	var message := await candidate.prepare(get_tree(),registry,current.entry,text,true)
	var saved_separately := false
	var changed_venue := message.is_empty() and candidate.rooms != current.rooms
	if changed_venue and not save:
		message = "场馆已变更。请保存为新项目，返回大厅后打开。"
	if message.is_empty() and save and not _cancel:
		var old: Dictionary = current.entry
		var label: String = old.title + (" · 新场馆" if changed_venue else " · 我的版本" if old.origin=="builtin" else "")
		var replace: String = old.id if old.origin=="local" and not changed_venue else ""
		var cover := _cover_for(candidate) if changed_venue else registry.cover(old)
		var stored := registry.local.store(candidate.describe(label,old.track),text,cover,replace)
		if stored.is_empty():
			message = registry.local.error
		elif changed_venue:
			saved_separately = true
			message = "新工程已保存到我的项目，返回大厅后打开"
		else:
			current.entry = stored
			stage.hud.title.text = stored.title
			_saved = text
	if message.is_empty() and text != current.source and not _cancel:
		candidate.entry = current.entry
		if candidate.same_stage(current):
			candidate.visuals = current.visuals.duplicate()
			candidate.cameras = current.cameras
			candidate.resolver.missing = current.resolver.missing.duplicate()
		else:
			await candidate.load_visuals(get_tree())
		if not _cancel:
			if not restoring:
				history.create_action("应用乐谱")
				history.add_do_method(apply_source.bind(text,false,true))
				history.add_undo_method(apply_source.bind(current.source,false,true))
				history.commit_action(false)
			await _commit(candidate)
	else:
		candidate.discard()
	if _cancel and is_instance_valid(candidate.engine) and candidate != stage.session:
		candidate.discard()
	_updating = false
	studio.controls(false,history)
	if _cancel:
		return_home()
	elif not message.is_empty():
		studio.report(message,not saved_separately)
	else:
		studio.sync()
		studio.report("已保存到我的项目" if save else "已应用   ·   未保存" if _saved != text else "已同步")


func _commit(candidate: Session) -> void:
	var run: bool = stage.playing
	var cycle: bool = stage.music.looping
	var mic: int = stage.receiver
	var moving: bool = stage.rig.film
	var index: int = stage.rig.index
	await create_tween().tween_property(stage.music,"volume_linear",0.0,0.065).finished
	if candidate.same_stage(stage.session):
		stage.replace_score(candidate)
	else:
		stage.stop_audio()
		stage.free()
		_mount(candidate)
		stage.command("move" if moving else "fixed",index)
		stage.command("receiver",mic)
	stage.begin(run,cycle)
	studio.bind(stage)
	await create_tween().tween_property(stage.music,"volume_linear",1.0,0.12).finished
