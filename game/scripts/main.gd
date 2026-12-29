extends Node3D

const WORLD := preload("res://scripts/world.gd")
const PLAYER := preload("res://scripts/player.gd")
const STUDENTS := preload("res://scripts/students.gd")
const SLIDES := preload("res://scripts/slides.gd")
const HUD := preload("res://scripts/hud.gd")
const VOICE := preload("res://scripts/voice.gd")
const INTERACTION := preload("res://scripts/interaction.gd")
const SESSION := preload("res://scripts/session.gd")
const LESSON_GUIDE := preload("res://scripts/lesson_guide.gd")
const COACH := preload("res://scripts/coach.gd")
const LINE_FEEDBACK := preload("res://scripts/line_feedback.gd")
const SETTINGS_FILE := "user://settings.cfg"
const DEFAULT_OPTIONS := {"ai": true, "voice": true, "subtitles": false, "line_feedback": true, "speed": 1.0,
	"effects": true, "questions": true, "sensitivity": 0.002, "input_device": "", "output_device": ""}

var world
var player
var students
var slides
var ui
var voice
var interaction
var session
var guide
var coach
var line_feedback
var course_map
var classroom_audio
var window_station
var robot_demo
var workstations := preload("res://scripts/workstations.gd").new()
var slide_view
var floor_requests := preload("res://scripts/floor_requests.gd").new()

var _options: Dictionary = {}
var _ready_for_play := false
var _import_dialog := false
var _in_focus := true
var _seat := Vector3.ZERO
var _last_prompt := ""
var _last_slide_key := Vector2i(-1, -1)
var _last_status: Array = []
var _last_listening: Array = []
var _test_mode := false
var _cursor_released := false
var _quick_help := false


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title("Teach Aloud — English Classroom Simulator")
	get_tree().auto_accept_quit = false
	_test_mode = "--no-service" in OS.get_cmdline_user_args()
	_load_options()
	ui = HUD.new()
	ui.name = "HUD"
	ui.submitted.connect(_submitted)
	ui.option.connect(_option)
	ui.command.connect(_command)
	add_child(ui)
	ui.setup()
	ui.set_options(_options)
	world = WORLD.new()
	world.name = "World"
	add_child(world)
	if not world.setup():
		ui.notify("Не удалось загрузить кабинет. Проверьте файлы игры.", 15.0)
		ui.set_menu(true)
		return
	_seat = world.read_vector(world.layout.get("seat"), Vector3(0.34, 0.002, -3.71))
	player = PLAYER.new()
	player.name = "Teacher"
	add_child(player)
	player.setup(_seat)
	player.sensitivity = float(_options["sensitivity"])
	if player.has_signal("seat_blocked"):
		player.seat_blocked.connect(_seat_blocked)
	world.teacher = player
	students = STUDENTS.new()
	students.name = "Students"
	add_child(students)
	students.setup(world, player)
	world.pupils = students.actors
	slides = SLIDES.new()
	slides.name = "Slides"
	slides.changed.connect(_slide_changed)
	slides.feedback.connect(_slides_feedback)
	slides.dialog_open.connect(_dialog_open)
	add_child(slides)
	slides.setup(world.layout.get("screens", {}), not _test_mode)
	interaction = INTERACTION.new()
	interaction.name = "Interaction"
	add_child(interaction)
	interaction.setup(world, player, ui)
	voice = VOICE.new()
	voice.name = "Voice"
	add_child(voice)
	session = SESSION.new()
	session.name = "Lesson"
	add_child(session)
	session.setup({"world": world, "player": player, "students": students, "slides": slides,
		"ui": ui, "voice": voice, "interaction": interaction}, _options, _test_mode)
	classroom_audio = preload("res://scripts/classroom_audio.gd").new()
	classroom_audio.name = "ClassroomAudio"
	add_child(classroom_audio)
	classroom_audio.setup(self)
	window_station = preload("res://scripts/window_station.gd").new()
	window_station.name = "WindowStation"
	add_child(window_station)
	window_station.setup(self)
	session.window_station = window_station
	classroom_audio.set_enabled(bool(_options.effects))
	ui.practice_dictionary_loaded.connect(session.load_practice_dictionary)
	_ready_for_play = true
	guide = LESSON_GUIDE.new()
	guide.name = "LessonGuide"
	ui.add_child(guide)
	guide.setup(self)
	session.practice_guide = guide
	coach = COACH.new()
	coach.name = "Coach"
	ui.add_child(coach)
	coach.setup(self)
	line_feedback = LINE_FEEDBACK.new()
	add_child(line_feedback)
	line_feedback.setup(self)
	course_map = preload("res://scripts/course_map.gd").new()
	ui.add_child(course_map)
	course_map.setup()
	course_map.dismissed.connect(_close_course_map)
	course_map.selected.connect(_select_course)
	course_map.scene_selected.connect(_select_scene)
	course_map.review_requested.connect(_select_course.bind(-1))
	robot_demo = preload("res://scripts/robot_demo.gd").new()
	robot_demo.name = "RobotDemo"
	add_child(robot_demo)
	robot_demo.setup(self)
	add_child(workstations)
	workstations.setup(self)
	robot_demo.broadcast_requested.connect(_broadcast)
	session.robot_demo = robot_demo
	floor_requests.setup(self)
	slide_view = preload("res://scripts/slide_view.gd").new()
	slide_view.name = "SlideView"
	ui.add_child(slide_view)
	ui.move_child(slide_view, 0)
	slide_view.setup(self)
	slide_view.step_requested.connect(_slide_step)
	slide_view.close_requested.connect(_toggle_slide_view)
	slide_view.target_picked.connect(_mark_slide)
	if "--assembly" in OS.get_cmdline_user_args():
		_open_assembly.call_deferred()
	elif "--robot" in OS.get_cmdline_user_args():
		_toggle_demo.call_deferred()
	elif "--scenes" in OS.get_cmdline_user_args():
		open_course_map.call_deferred(true)
	elif "--lessons" in OS.get_cmdline_user_args():
		open_course_map.call_deferred()
	if not _test_mode:
		_restore_audio_devices()
		voice.audio_devices_changed.connect(_audio_devices_changed)
		voice.set_service_enabled(bool(_options["ai"]))
		voice.setup()
		_refresh_audio_devices()
	_sync_mouse()


func _open_assembly() -> void:
	_toggle_demo()
	if _in_demo():
		robot_demo.assembly.toggle()


func _process(delta: float) -> void:
	if not _ready_for_play:
		return
	# Esc and the Back button share the HUD's return-to-pause path.
	if _quick_help and ui._current_page == "pause":
		_set_menu(false)
	interaction.tick(delta, _playing())
	workstations.set_driver(robot_demo.assembly.driver)
	students.showing = interaction.showing
	students.lesson_target = slides.board_focus(world.target_position("board")) if robot_demo.projecting or slides.active else Vector3.INF
	session.tick()
	floor_requests.tick(delta)
	ui.set_teaching_mode(player.seated, robot_demo.projecting, slides.active)
	ui.set_record_remaining(voice.record_remaining())
	var prompt: String = interaction.prompt()
	if slides.active and not robot_demo.projecting and interaction.selected() in ["board", "laptop"] and world.held_by("teacher") == "":
		prompt = "ЛКМ Указка  ·  Q Вопрос по слайду"
	elif robot_demo.projecting and interaction.selected() == "laptop":
		prompt = "F Встать  ·  Q Вопрос о роботе" if player.seated else "Q Вопрос о роботе"
	elif interaction.selected() == "robot_lab" and world.held_by("teacher") == "":
		prompt = "E Полигон робота  ·  ЛКМ указать" if interaction._in_reach() else "Z Открыть полигон робота"
	elif player.seated and str(world.held_by("teacher")).is_empty():
		prompt = "F Встать  ·  Q Вопрос о роботе" if robot_demo.projecting else ("Q Вопрос ученика по слайду" if slides.active else "Q Попросить ученика задать вопрос")
	if prompt != _last_prompt:
		_last_prompt = prompt
		ui.set_prompt(prompt)
	var cloud_confirmed: bool = session.using_ai() and str(voice.cloud_status) == "available"
	var speaker: String = voice.current_speaker()
	var thinking: bool = session.thinking()
	var status := [session.active_student, cloud_confirmed,
		session.busy(), voice.recording, interaction.label(world.held_by("teacher")),
		_voice_status(cloud_confirmed), not speaker.is_empty(), voice.is_replay(), speaker, thinking, cloud_confirmed and voice.can_record]
	if status != _last_status:
		_last_status = status
		ui.set_status(status[0], status[1], status[2], status[3], status[4], status[5], status[6], status[7], status[8], status[9], status[10])
	ui.update_student_markers(player.camera, students.actors)
	var listening: Array = session.listening_state()
	if listening != _last_listening:
		_last_listening = listening
		ui.set_listening(listening[0], listening[1], listening[2])


func _voice_status(cloud_confirmed: bool) -> String:
	if not bool(_options["ai"]) or not bool(_options["voice"]):
		return "disabled"
	if cloud_confirmed and voice.can_record and voice.can_speak:
		return "ready"
	if voice.connected and str(voice.cloud_status) == "unchecked":
		return "waiting"
	if not voice.connected and str(voice.cloud_status) not in ["no_key", "unavailable"]:
		return "no_connection"
	return "unavailable"


func _input(event: InputEvent) -> void:
	if not _ready_for_play:
		return
	if course_map != null and course_map.visible:
		if event is InputEventKey and event.pressed:
			if event.echo or course_map.handle_key(_key(event)):
				get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and _key(event) == KEY_F1:
		if not event.echo and _in_focus and not _import_dialog and not ui.is_editing() and not voice.recording:
			_toggle_help()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and not event.pressed and _key(event) == KEY_SPACE and voice.recording_trigger == "space":
		session.finish_recording()
		get_viewport().set_input_as_handled()
	if event is InputEventMouseButton and not event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			interaction.set_showing(false)
		elif event.button_index == MOUSE_BUTTON_LEFT and voice.recording_trigger == "pointer":
			session.finish_recording()


func _unhandled_input(event: InputEvent) -> void:
	if course_map != null and course_map.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if _key(event) == KEY_ESCAPE and not _import_dialog:
			if ui.is_editing():
				ui.close_text()
			elif is_instance_valid(slide_view) and slide_view.visible:
				_toggle_slide_view()
			elif _in_demo() and robot_demo.assembly.active:
				robot_demo.assembly.toggle()
			elif _in_demo():
				_toggle_demo()
			else:
				_set_menu(not ui.is_menu())
			get_viewport().set_input_as_handled()
			return
		if _ready_for_play and _in_focus and not _import_dialog and not ui.is_menu() and not ui.is_editing() and _shortcut(_key(event)):
			get_viewport().set_input_as_handled()
	if _in_demo() and _in_focus and not ui.is_menu() and not ui.is_editing() and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		robot_demo.click(event.position)
		get_viewport().set_input_as_handled()
		return
	if not _ready_for_play or not _playing():
		return
	if event is InputEventMouseMotion and Input.is_physical_key_pressed(KEY_R):
		interaction.rotate_held(event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if slides.active and not robot_demo.projecting and interaction.selected() in ["board", "laptop"] and world.held_by("teacher") == "":
					if _can_mark() and not slides.point_from_camera(player.camera):
						ui.notify("Наведи прицел на саму картинку или увеличь её клавишей X.")
				else:
					interaction.point()
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				interaction.set_showing(true)
				get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_in_focus = false
			if _ready_for_play:
				session.cancel_recording()
				if session.in_demo():
					robot_demo.pause_motion()
				interaction.set_showing(false)
				_sync_mouse()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_in_focus = true
			if _ready_for_play:
				_sync_mouse()
		NOTIFICATION_WM_CLOSE_REQUEST:
			_quit()


func _in_demo() -> bool:
	return is_instance_valid(robot_demo) and robot_demo.active


func _can_mark() -> bool:
	if voice.recording or session.thinking():
		ui.notify("Сохраняю текущую отметку до ответа.")
		return false
	return true


func _mark_slide(uv: Vector2) -> void:
	if _can_mark() and not ui.is_editing():
		slides.point_at(uv)


func _toggle_slide_view() -> void:
	if ui.is_editing():
		return
	if voice.recording:
		ui.notify("Сначала закончи реплику.")
		return
	if slide_view.visible:
		slide_view.display(false)
	elif not _in_demo() and not robot_demo.projecting:
		if not slides.active:
			slides.set_active(true)
		if slides.picture() == null:
			ui.notify("Не удалось открыть слайд.")
			return
		interaction.set_showing(false)
		_cursor_released = false
		slide_view.display(true)
	_sync_mouse()


func _toggle_demo() -> void:
	if robot_demo.assembly.busy():
		return
	if world.held_by("teacher") != "":
		ui.notify("Сначала положи предмет на стол.")
		return
	if not guide._can_change_practice():
		return
	_cursor_released = false
	interaction.set_showing(false)
	robot_demo.focus(not _in_demo())
	_sync_mouse()


func _broadcast() -> void:
	if robot_demo.assembly.busy():
		return
	if _in_demo():
		if not guide._can_change_practice():
			return
		robot_demo.show_on_board()
		_sync_mouse()
	elif robot_demo.projecting:
		_leave_broadcast()
	else:
		slides.set_active(not slides.active)


func _leave_broadcast() -> bool:
	if not robot_demo.projecting:
		return true
	if robot_demo.assembly.busy():
		return false
	if not guide._can_change_practice():
		return false
	robot_demo.end_broadcast()
	return true


func _shortcut(code: int) -> bool:
	if code == KEY_X and not session.in_demo():
		_toggle_slide_view()
		return true
	if code == KEY_BACKSPACE and slides.active and not session.in_demo():
		_mark_slide(Vector2.INF)
		return true
	if slide_view.visible:
		if code == KEY_P:
			_toggle_slide_view()
			if not slide_view.visible:
				slides.set_active(false)
			return true
		if code not in [KEY_Q, KEY_TAB, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_J, KEY_K,
				KEY_RIGHT, KEY_LEFT, KEY_PAGEUP, KEY_PAGEDOWN, KEY_H, KEY_B]:
			return false
	if code == KEY_Z:
		_toggle_demo()
		return true
	if code == KEY_P and session.in_demo():
		_broadcast()
		return true
	if robot_demo.projecting and not _in_demo():
		if robot_demo.assembly.active and code in [KEY_1, KEY_2, KEY_3, KEY_4, KEY_UP, KEY_V, KEY_BACKSPACE]:
			return robot_demo.key(code)
		if code in [KEY_LEFT, KEY_UP, KEY_RIGHT, KEY_DOWN, KEY_V]:
			return robot_demo.key(code)
		if code in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_G, KEY_N, KEY_L, KEY_I, KEY_PAGEUP, KEY_PAGEDOWN]:
			if not _leave_broadcast():
				return true
	if _in_demo():
		if robot_demo.key(code):
			return true
		if code not in [KEY_Q, KEY_TAB, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_H, KEY_B, KEY_J, KEY_K]:
			return false
	match code:
		KEY_E:
			if interaction.selected() == "robot_lab" and interaction._in_reach() and world.held_by("teacher") == "":
				_toggle_demo()
				return true
			var action: String = interaction.interact()
			match action:
				"present": _broadcast()
				"seat": _seat_toggle()
				"leo", "max": session.active_student = action
		KEY_F:
			_seat_toggle()
		KEY_T:
			interaction.turn_cube()
		KEY_P:
			_broadcast()
		KEY_RIGHT, KEY_PAGEDOWN:
			_slide_step(1)
		KEY_LEFT, KEY_PAGEUP:
			_slide_step(-1)
		KEY_I:
			slides.open_import()
		KEY_Q:
			_ask()
		KEY_TAB:
			session.active_student = "max" if session.active_student == "leo" else "leo"
		KEY_M:
			open_course_map()
		KEY_N:
			guide.continue_course()
		KEY_G:
			guide.toggle()
		KEY_BRACKETLEFT:
			guide.previous_step()
		KEY_BRACKETRIGHT:
			guide.next_step()
		KEY_L:
			guide.cycle_lesson()
		KEY_V:
			guide.pick_words()
		KEY_ENTER, KEY_KP_ENTER:
			_begin_text()
		KEY_SPACE:
			session.start_recording()
		KEY_H:
			coach.hint()
		KEY_B:
			coach.review()
		KEY_J:
			session.repeat()
		KEY_K:
			session.toggle_reply_text()
		KEY_C:
			if voice.recording_trigger == "pointer":
				session.cancel_recording()
			_cursor_released = not _cursor_released
			_sync_mouse()
		_:
			return false
	return true


func open_course_map(show_scenes: bool = false) -> void:
	if not _ready_for_play or _import_dialog or ui.is_editing() or course_map.visible:
		return
	if not guide._can_change_practice():
		return
	robot_demo.end_broadcast()
	if ui.is_menu():
		_set_menu(false)
	interaction.set_showing(false)
	ui.set_course_visible(true)
	var data: Dictionary = guide.course.map_data()
	data.scene = guide.scene_progress()
	data.assembled = robot_demo.assembly.installed.size()
	course_map.present(data)
	if show_scenes:
		course_map._show_scenes(true)
	_sync_mouse()


func _close_course_map() -> void:
	course_map.hide()
	ui.set_course_visible(false)
	_sync_mouse()


func _select_course(index: int) -> void:
	if course_map.visible and guide.start_course(index):
		_close_course_map()


func _select_scene(index: int) -> void:
	if not course_map.visible or index < 0 or index > LESSON_GUIDE.MINI_LESSONS.size():
		return
	if index == LESSON_GUIDE.MINI_LESSONS.size():
		if world.held_by("teacher") != "":
			_close_course_map()
			ui.notify("Для сборки сначала положи предмет на стол.")
			return
		_close_course_map()
		if robot_demo.run.state != "ready":
			robot_demo.run.reset()
			robot_demo.table.refresh(robot_demo.run, 1.0, false)
		_open_assembly()
	elif guide.start_scene(index + 1):
		_close_course_map()


func _command(action: String) -> void:
	match action:
		"quit":
			_quit()
			return
		"reset_room":
			_shutdown_voice()
			get_tree().reload_current_scene()
			return
		"resume":
			_set_menu(false)
			return
	if not _ready_for_play:
		return
	if action in ["import", "reset_slides", "slide_prev", "slide_next"] and not _leave_broadcast():
		return
	match action:
		"text":
			_set_menu(false)
			_begin_text()
		"robot_demo":
			_set_menu(false)
			_toggle_demo()
		"import":
			slides.open_import()
		"reset_slides":
			slides.reset_demo()
			ui.notify("Восстановлены учебные слайды.")
		"present":
			_broadcast()
		"slide_prev":
			_slide_step(-1)
		"slide_next":
			_slide_step(1)
		"ask":
			_ask()
		"help":
			coach.hint()
		"repeat":
			session.repeat()
		"reply_text":
			session.toggle_reply_text()
		"course":
			open_course_map()
		"scenes":
			open_course_map(true)
		"history":
			ui.show_history(session.history.duplicate(true), session.lesson_attempts())
		"mic_start":
			if _in_focus and not _import_dialog and not ui.is_editing() and not ui.is_menu() and not voice.recording:
				session.start_recording(true)
		"mic_stop":
			if voice.recording_trigger == "pointer":
				session.finish_recording()
		"voice_settings":
			if not _in_demo() and not ui.is_editing():
				if slide_view.visible:
					_toggle_slide_view()
				_set_menu(true)
				ui.open_voice_settings()
		"audio_devices":
			_refresh_audio_devices()


func _option(key: String, value: Variant) -> void:
	if key == "editing":
		_sync_mouse()
		return
	if not _options.has(key):
		return
	match key:
		"speed": _options[key] = clampf(float(value), 0.25, 1.5)
		"sensitivity": _options[key] = clampf(float(value), 0.0004, 0.01)
		"input_device", "output_device":
			_select_audio_device(key, str(value))
			return
		_: _options[key] = bool(value)
	if player != null:
		player.sensitivity = float(_options["sensitivity"])
	if key == "effects" and classroom_audio != null:
		classroom_audio.set_enabled(bool(_options.effects))
	if key == "ai" and voice != null and not _test_mode:
		voice.set_service_enabled(bool(_options[key]))
	if session != null and not bool(_options[key]):
		if key == "ai":
			session.cancel_service_requests()
		elif key == "voice":
			session.stop_response_audio(true)
	_save_options()


func _submitted(text: String) -> void:
	if _ready_for_play:
		session.submit_text(text)
	_sync_mouse()


func _begin_text() -> void:
	session.cancel_recording()
	ui.begin_text()
	_sync_mouse()


func _toggle_help() -> void:
	if ui.is_menu():
		if ui._current_page == "controls":
			if _quick_help:
				_set_menu(false)
			else:
				ui._show_page("pause")
			return
		if ui._current_page != "pause":
			return
	else:
		_quick_help = true
		_set_menu(true)
	# Keep the slide, its pointer and the demonstration clock intact.
	var section := "classroom"
	if session.in_demo():
		section = "robot"
	elif slides.active:
		section = "slides"
	elif guide.course.active() or guide._lesson_index != 0:
		section = "lesson"
	ui.show_controls(section)


func _set_menu(value: bool) -> void:
	if not value:
		_quick_help = false
	_cursor_released = false
	if value and _ready_for_play:
		session.cancel_recording()
		# The demo clock stops while the menu is open. Do not press the
		# physical pause button or change the light in the experiment.
		interaction.set_showing(false)
	ui.set_menu(value)
	_sync_mouse()


func _seat_toggle() -> void:
	var distance: float = player.global_position.distance_to(_seat)
	if not player.seated and distance > 1.12:
		ui.notify("Подойдите к стулу за учительским столом.")
		return
	player.set_seated(not player.seated)


func _seat_blocked(message: String) -> void:
	ui.notify(message)


func _ask() -> void:
	floor_requests.dismiss(true)
	session.give_floor()


func _slide_changed(index: int, total: int, title: String) -> void:
	var key := Vector2i(slides.deck_revision, index)
	if key != _last_slide_key:
		_last_slide_key = key
		# Do not leave an old caption below a different illustration. The
		# previous line can always be revealed again using K.
		if _ready_for_play and not voice.playing_speech():
			ui.hide_speech()
	if is_instance_valid(slide_view) and slide_view.visible:
		if slides.active:
			slide_view.refresh()
		else:
			slide_view.display(false)
			_sync_mouse()
	ui.set_slide(slides.active and not (is_instance_valid(robot_demo) and robot_demo.projecting), index, total, title)


func _slides_feedback(message: String) -> void:
	ui.notify(message, 6.0)


func _slide_step(delta: int) -> void:
	if slides.enlarged and (ui.is_editing() or not _can_mark()):
		return
	if slides.active:
		slides.step(delta)
	else:
		ui.notify("Откройте презентацию клавишей P.")


func _dialog_open(value: bool) -> void:
	_import_dialog = value
	if value:
		session.cancel_recording()
	_sync_mouse()


func _restore_audio_devices() -> void:
	if not str(_options["input_device"]).is_empty():
		voice.set_input_device(str(_options["input_device"]))
	if not str(_options["output_device"]).is_empty():
		voice.set_output_device(str(_options["output_device"]))


func _select_audio_device(key: String, device: String) -> void:
	if _test_mode or voice == null or device.is_empty():
		return
	var selected: bool
	if key == "input_device":
		session.cancel_recording()
		selected = voice.set_input_device(device)
	else:
		session.stop_response_audio(true)
		selected = voice.set_output_device(device)
	if selected:
		_options[key] = device
		_save_options()
	_refresh_audio_devices()


func _audio_devices_changed(_inputs: PackedStringArray, _outputs: PackedStringArray) -> void:
	_refresh_audio_devices()


func _refresh_audio_devices() -> void:
	if _test_mode or voice == null:
		return
	var devices: Dictionary = voice.get_audio_devices()
	ui.set_audio_devices(devices["inputs"], devices["outputs"], devices["input"], devices["output"])


func _key(event: InputEventKey) -> int:
	return event.physical_keycode if event.physical_keycode != 0 else event.keycode


func _playing() -> bool:
	return _in_focus and not _in_demo() and not (is_instance_valid(slide_view) and slide_view.visible) and not _cursor_released and not _import_dialog and not ui.is_menu() and not ui.is_editing()


func _sync_mouse() -> void:
	if ui == null or player == null:
		return
	var enabled := _playing()
	player.locked = not enabled
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if enabled else Input.MOUSE_MODE_VISIBLE


func _load_options() -> void:
	_options = DEFAULT_OPTIONS.duplicate()
	if _test_mode:
		_options["ai"] = false
		_options["voice"] = false
		return
	var file := ConfigFile.new()
	if file.load(SETTINGS_FILE) != OK:
		return
	for key: String in _options:
		var value: Variant = file.get_value("lesson", key, _options[key])
		if typeof(value) == typeof(_options[key]):
			_options[key] = value
	_options["speed"] = clampf(float(_options["speed"]), 0.25, 1.5)
	_options["sensitivity"] = clampf(float(_options["sensitivity"]), 0.0004, 0.01)


func _save_options() -> void:
	if _test_mode:
		return
	var file := ConfigFile.new()
	for key: String in _options:
		file.set_value("lesson", key, _options[key])
	file.save(SETTINGS_FILE)


func _quit() -> void:
	_shutdown_voice()
	get_tree().quit()


func _shutdown_voice() -> void:
	if is_instance_valid(line_feedback):
		line_feedback.reset()
	if voice != null:
		voice.shutdown()
