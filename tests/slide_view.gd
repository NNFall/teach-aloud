extends SceneTree

# Enlarged slides, marking and the scope of image attachments.

var game
var hud
var checks := 0
var failures := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		printerr("The slide view test requires --headless and --no-service.")
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _frames(count := 3) -> void:
	for i in count:
		await process_frame


func _press(code: int) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = true
	root.push_input(key)
	await process_frame
	key.pressed = false
	root.push_input(key)
	await _frames(2)


func _click(point: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	# Deliver real window pixels, including the game's canvas scale. Input
	# routing must undo that scale exactly once before picking the table.
	click.position = (root.get_final_transform() * point).round()
	click.global_position = click.position
	click.pressed = true
	root.push_input(click)
	await process_frame
	click.pressed = false
	root.push_input(click)
	await _frames(2)


func _type(text: String) -> void:
	await _press(KEY_ENTER)
	if not hud.is_editing():
		_check(false, "Enter opens the text field")
		return
	hud._text_input.text = text
	await _press(KEY_ENTER)


func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	current_scene = game
	game._in_focus = true
	game.classroom_audio.set_enabled(false)
	hud = game.ui
	await _frames(8)
	var slides = game.slides
	var view = game.slide_view
	var lesson = game.session
	await _press(KEY_X)
	_check(view.visible and slides.active and slides.enlarged and game.player.locked, "X focuses a slide and frees the pointer")
	_check(not hud._crosshair.visible and not game.guide.visible, "no classroom overlays on the slide")
	var original: String = slides.image_base64()
	var old_note: String = slides.context().description
	_check(not game.session._pointed_slide(), "no attachment for ordinary speech before a mark")
	_check(slides.picture() == view._screen.texture, "teacher and pupils see the same texture")
	var frame: Rect2 = view._screen.get_global_rect()
	await _click(frame.position + Vector2(.12, .55) * frame.size)
	_check(lesson._pointed_slide() and lesson._about_slide("What is it?"), "voice and text can refer to the highlighted area")
	_check(lesson.get_context().slide.pointer == [12, 55], "top-left percentage coordinates in scene context")
	var marked: String = slides.image_base64()
	_check(original != marked and marked != "", "temporary ring included")
	var bytes: int = JSON.stringify({"type":"commit", "context":lesson.get_context(), "slide_image":marked}).to_utf8_buffer().size()
	_check(bytes < 120 * 1024, "diagram fits a live message with room for dialogue")
	_check(lesson.get_context().pointed == "" and lesson.get_context().selected == "" and not lesson.get_context().showing, "the ring takes precedence over classroom props")
	var pending := {"revision": slides.deck_revision, "index": slides.context().index, "actor": "leo",
		"focus": slides.focus_revision}
	_check(lesson._current_slide_request(pending), "Q applies only to current marker")
	game.voice.recording_trigger = "synthetic"
	game.voice.recording = true
	await _click(frame.get_center())
	await _press(KEY_RIGHT)
	await _press(KEY_ESCAPE)
	_check(view.visible and marked == slides.image_base64(), "a recording locks the image")
	game.voice.cancel_recording()
	slides.set_analysis(1, "A wheel.", "What is that?")
	_check(slides.context().description == "A wheel.", "detail analysis available for follow-up")
	await _press(KEY_BACKSPACE)
	_check(not lesson._current_slide_request(pending), "an earlier marker cannot update the slide")
	_check(slides.image_base64() == original and slides.context().description == old_note, "deleting the marker restores picture and general description")
	frame = view._screen.get_global_rect()
	await _click(frame.get_center())
	await _press(KEY_X)
	_check(not view.visible and not game.player.locked and slides.pointer_visible(), "X returns to the classroom with the marker visible")
	_check(not lesson._pointed_slide() and not lesson._about_slide("Good morning."), "returning to class disarms marked voice and ordinary text")
	await _press(KEY_X)
	await _press(KEY_ENTER)
	_check(hud.is_editing(), "teacher can type over a slide")
	await _frames(6)
	_check(not view._paper.get_global_rect().intersects(hud._text_panel.get_global_rect()), "picture stays above input")
	hud._text_input.text = "What is this?"
	var first: String = slides.image_base64()
	for button in [view._next, view._close, view._clear]:
		_check(button.disabled, "slide controls disabled while writing")
		await _click(button.get_global_rect().get_center())
	_check(view.visible and lesson._pointed_slide() and slides.image_base64() == first and hud._text_input.text == "What is this?", "clicks cannot change the image attached to a draft")
	await _press(KEY_ESCAPE)
	_check(view.visible and not hud.is_editing(), "Esc first closes text")
	await _press(KEY_RIGHT)
	_check(slides.context().index == 2 and not slides.pointer_visible(), "new slide clears the pointer")
	await _click(view._next.get_global_rect().get_center())
	_check(slides.context().index == 3 and view._next.disabled, "clicking next reaches the last slide")
	await _press(KEY_Q)
	await _frames(6)
	_check(hud.has_speech_text() and not view._paper.get_global_rect().intersects(hud._speech_panel.get_global_rect()), "reply clears slide and instructions")
	await _press(KEY_P)
	_check(not view.visible and not slides.active and not slides.enlarged, "P ends enlarged presentation")
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	game.queue_free()
	await _frames(3)
	quit(1 if failures else 0)
