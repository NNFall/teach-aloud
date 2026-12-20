extends SceneTree

const LINE_CARD := preload("res://scripts/line_card.gd")


class FixtureHud extends CanvasLayer:
	var _pages: Dictionary
	var _speech_panel: Control
	var _toast_panel: Control
	var _student_panel: Control
	var _top_panel: Control
	var _listening_panel: Control
	var lesson: Control
	var badge: Control
	var guide: Control
	var menu := false
	var editing := false

	func _ready() -> void:
		_guide_nodes()
		_speech_panel = _node_at(self, "Speech", Rect2(360, 555, 560, 60))
		_listening_panel = _node_at(self, "Listening", Rect2(1017, 617, 241, 46))
		_student_panel = _node_at(self, "Student", Rect2(14, 83, 145, 54))
		_top_panel = _node_at(self, "Top", Rect2(390, 18, 445, 52))
		_pages = {"history": _node_at(self, "History", Rect2(200, 150, 880, 400))}
		_pages["history"].hide()

	func _guide_nodes() -> void:
		guide = _node_at(self, "FirstLessonGuide", Rect2())
		lesson = _node_at(guide, "FirstLessonCard", Rect2(14, 168, 264, 242))
		badge = _node_at(guide, "FirstLessonBadge", Rect2(14, 168, 141, 30))
		badge.hide()

	func _node_at(parent: Node, node_name: String, bounds: Rect2) -> Control:
		var control := Control.new()
		control.name = node_name
		control.position = bounds.position
		control.size = bounds.size
		parent.add_child(control)
		return control

	func is_menu() -> bool:
		return menu

	func is_editing() -> bool:
		return editing


class FixtureCoach extends Node:
	var _mode := "hint"

	func visible_bounds() -> Rect2:
		return Rect2(1004, 88, 262, 170)


class FixtureGame extends Node:
	var ui := FixtureHud.new()
	var _in_focus := true
	var _import_dialog := false

	func _ready() -> void:
		add_child(ui)
		var coach := FixtureCoach.new()
		coach.name = "Coach"
		ui.add_child(coach)


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func marked(text: String, indices: Array[Vector2i]) -> Array[String]:
	var result: Array[String] = []
	for span in indices:
		result.push_back(text.substr(span.x, span.y - span.x))
	return result


func run() -> void:
	if "--no-service" not in OS.get_cmdline_user_args():
		printerr("Pass --no-service to keep the scene isolated from the real service and user files.")
		quit(3)
		return
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 720)
	var game := FixtureGame.new()
	root.add_child(game)
	var line := LINE_CARD.new()
	game.ui.add_child(line)
	line.setup(game)
	var original := "I put box in the table."
	var correction := "I put the box on the table."
	var advice := "Добавь артикль и уточни положение коробки."
	var edits := line._changed_words(original, correction)
	check(marked(original, edits[0]) == ["in"] and marked(correction, edits[1]) == ["the", "on"],
		"LCS highlights a deleted word and only the inserted or replaced terms")
	var agreement := line._changed_words("This box are blue.", "This box is blue.")
	check(marked("This box are blue.", agreement[0]) == ["are"] and marked("This box is blue.", agreement[1]) == ["is"],
		"verb agreement colors only are and is")
	var typography := line._changed_words("DON’T turn, Max!", "dont TURN Max.")
	check(typography[0].is_empty() and typography[1].is_empty(), "punctuation and case do not count as word edits")

	line.show_result(original, correction, advice, true)
	await process_frame
	await process_frame
	check(line._original.get_parsed_text() == original and line._correction.get_parsed_text() == correction,
		"both sentences render completely in their original wording")
	check(line._advice.get_parsed_text() == advice and line._advice.size.y >= line._advice.get_content_height(),
		"the short Russian explanation remains readable")
	check(line._original.size.y >= line._original.get_content_height()
		and line._correction.size.y >= line._correction.get_content_height(), "the normal sentence fits in each text row")
	var bounds := line.visible_bounds()
	check(bounds.position.x == game.ui.lesson.position.x and bounds.position.y >= game.ui.lesson.get_global_rect().end.y
		and bounds.end.y < game.ui._speech_panel.position.y + 26.0, "the card fits beneath the expanded guide at 1280 × 720")
	check(not bounds.intersects(game.ui._speech_panel.get_global_rect()) and not bounds.intersects(game.ui._listening_panel.get_global_rect()),
		"sentence feedback clears subtitles and listening buttons")
	check(line.mouse_filter == Control.MOUSE_FILTER_IGNORE and line._original.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and line._original.focus_mode == Control.FOCUS_NONE, "sentence text does not capture gameplay interaction")
	var guide_rect := game.ui.lesson.get_global_rect()

	game.ui.lesson.size.y = 389.0
	await process_frame
	await process_frame
	var moved := line.visible_bounds()
	check(moved.has_area() and not moved.intersects(game.ui.lesson.get_global_rect())
		and not moved.has_point(root.get_visible_rect().get_center()), "a taller guide moves only the feedback card away from the crosshair")
	game.ui.lesson.size = guide_rect.size
	game.ui.lesson.hide()
	game.ui.badge.show()
	await process_frame
	await process_frame
	check(line.visible_bounds().position.y == game.ui.badge.get_global_rect().end.y + line.GAP, "feedback follows the collapsed lesson badge")

	game.ui.menu = true
	line._process(0.0)
	check(not line.visible_bounds().has_area(), "pause hides sentence feedback")
	game.ui.menu = false
	game.ui.editing = true
	line._process(0.0)
	check(not line.visible_bounds().has_area(), "the typing overlay hides sentence feedback")
	game.ui.editing = false
	game.ui._pages["history"].show()
	line._process(0.0)
	check(not line.visible_bounds().has_area(), "history hides sentence feedback")
	game.ui._pages["history"].hide()
	game._in_focus = false
	line._process(0.0)
	check(not line.visible_bounds().has_area(), "losing focus hides sentence feedback")
	game._in_focus = true
	game.ui.get_node("Coach")._mode = "review"
	line._process(0.0)
	check(not line.visible_bounds().has_area(), "the full review suppresses the individual result")
	game.ui.get_node("Coach")._mode = "hint"
	line._process(0.0)
	check(line.visible_bounds().has_area(), "closing review restores an active result")

	line.show_result("This box is blue.", "", "Лишняя похвала.", false)
	check(line._check.visible and not line._correction.visible and not line._advice.visible,
		"a correct sentence displays one row and a simple mark")
	var literal := "Read [color=red]this[/color]!"
	line.show_result(literal, literal, "", false)
	check(not line._original.bbcode_enabled and line._original.get_parsed_text() == literal, "bracketed markup is rendered as literal text")
	line.clear_result()
	check(not line.visible_bounds().has_area(), "clear_result hides the card immediately")
	game.free()

	var scene: Node = load("res://main.tscn").instantiate()
	root.add_child(scene)
	current_scene = scene
	var mounted := scene.ui.get_node_or_null("LineCard") as Control
	if mounted == null:
		mounted = LINE_CARD.new()
		scene.ui.add_child(mounted)
		mounted.setup(scene)
	mounted.show_result("This box are blue.", "This box is blue.", "С одним предметом употреби is.", true)
	for i in 4:
		await process_frame
	var real_guide: Control = scene.ui.get_node("FirstLessonGuide/FirstLessonCard")
	bounds = mounted.visible_bounds()
	check(bounds.has_area() and bounds.position.y > real_guide.get_global_rect().end.y
		and not bounds.intersects(real_guide.get_global_rect()), "actual no-service HUD places feedback under the first exercise")
	scene._shutdown_voice()
	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
