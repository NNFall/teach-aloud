extends SceneTree


class FixtureCoach extends "res://scripts/coach.gd":
	var payloads: Array[Dictionary] = []

	func _send_request(_transport: HTTPRequest, payload: Dictionary) -> Error:
		payloads.push_back(payload.duplicate(true))
		return OK


class FixtureHud extends CanvasLayer:
	signal option(key: String, value: Variant)
	var editing := false
	var menu := false
	var messages: Array[String] = []

	func is_menu() -> bool:
		return menu

	func is_editing() -> bool:
		return editing

	func notify(text: String, _seconds := 3.0) -> void:
		messages.push_back(text)


class FixtureLesson extends RefCounted:
	signal turn_recorded(row: Dictionary)
	var active_student := "max"
	var used := 0
	var history: Array[Dictionary] = [{"role": "teacher", "text": "Stored turn", "actor": "leo", "mode": "independent"}]

	func mark_hint_used() -> void:
		used += 1


class FixtureGuide extends Node:
	var current := {"lesson": "Робот на столе.", "prompt": "Объясни, как поворачивает робот.",
		"words": [], "turns": [], "id": 1, "completed": false, "mini": true}
	var card := Control.new()

	func _ready() -> void:
		card.name = "FirstLessonCard"
		add_child(card)

	func practice_context() -> Dictionary:
		return current.duplicate(true)


class FixtureWorld extends RefCounted:
	func held_by(_actor: String) -> String:
		return "cube"


class FixtureSlides extends RefCounted:
	func context() -> Dictionary:
		return {"active": true, "title": "Схема робота", "image": "TEST_IMAGE_MUST_NOT_LEAVE_SCENE"}


class FixtureInteraction extends RefCounted:
	var pointed := "teacher_desk"
	var showing := true


class FixtureVoice extends RefCounted:
	var _base_url := "https://example.invalid"
	var _blocked := false
	var _closing := false
	var playing := true


class FixtureGame extends Node:
	var _options := {"ai": true}
	var _test_mode := false
	var _import_dialog := false
	var _in_focus := true
	var ui := FixtureHud.new()
	var session := FixtureLesson.new()
	var guide := FixtureGuide.new()
	var world := FixtureWorld.new()
	var slides := FixtureSlides.new()
	var interaction := FixtureInteraction.new()
	var voice := FixtureVoice.new()

	func _ready() -> void:
		add_child(ui)
		ui.add_child(guide)


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	print(("PASS " if condition else "FAIL ") + message)
	if not condition:
		failures += 1


func complete(request: HTTPRequest, data: Dictionary, result: int = HTTPRequest.RESULT_SUCCESS, code: int = 200) -> void:
	request.request_completed.emit(result, code, PackedStringArray(), JSON.stringify(data).to_utf8_buffer())


func labels(node: Node) -> Array[String]:
	var result: Array[String] = []
	if node is Label:
		result.push_back(node.text)
	for child in node.get_children():
		result.append_array(labels(child))
	return result


func teacher(text: String, mode := "independent") -> Dictionary:
	return {"role": "teacher", "text": text, "actor": "max", "mode": mode}


func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 720)
	var game := FixtureGame.new()
	root.add_child(game)
	var coach := FixtureCoach.new()
	game.ui.add_child(coach)
	coach.setup(game)
	var hint_reply := {"ok": true, "source": "cloud", "mode": "hint",
		"clue": "Подумай, в какую сторону движется колесо.", "words": []}
	coach.review()
	check(coach.payloads.is_empty() and not game.ui.messages.is_empty(), "review needs a teacher turn")
	coach.hint()
	var first := coach._request
	check(coach.payloads.size() == 1 and coach.payloads[0]["lesson"].contains(game.guide.current["prompt"]),
		"hint before speaking uses the active task")
	check(coach.payloads[0]["words"].is_empty() and coach.payloads[0]["turns"].is_empty(), "empty selection and empty dialogue stay empty")
	check(coach.payloads[0]["scene"] == {"holding": "cube", "pointed": "teacher_desk",
		"slide": "Схема робота", "active_student": "max", "showing": true}, "request uses only the compact scene description")
	check(first.max_redirects == 0 and first.timeout == 40.0 and first.body_size_limit == 12288, "transport has bounded response, timeout and no redirects")
	check(game.session.used == 0, "loading a hint does not count as using it")
	coach.hint()
	check(coach._request == null and not coach.visible, "H closes a pending hint")
	coach.hint()
	var second := coach._request
	complete(first, hint_reply)
	check(coach._request == second and game.session.used == 0, "the old callback cannot replace the latest request")
	game.ui.editing = true
	complete(second, hint_reply)
	check(not coach.visible and game.session.used == 0, "a hint behind the text entry is not counted")
	game.ui.editing = false
	await process_frame
	await process_frame
	check(coach.visible and game.session.used == 1 and hint_reply["clue"] in labels(coach), "a displayed reply counts as one hint")
	check(not coach.visible_bounds().has_point(root.get_visible_rect().get_center()), "coach card stays beside the center of the scene")
	var hint_bounds := coach.visible_bounds()
	check(hint_bounds.size.x >= 260.0 and hint_bounds.size.x <= 265.0 and hint_bounds.position.y >= 84.0
		and hint_bounds.position.y <= 100.0 and hint_bounds.size.y < 150.0, "a short hint fits snugly at the upper right")
	for i in 4:
		await process_frame
	check(coach.visible_bounds() == hint_bounds, "wrapping settles without successive geometry updates")
	game.session.turn_recorded.emit({"role": "student", "text": "Which way?", "actor": "max", "mode": "question"})
	check(not coach.visible and coach._request == null, "the next pupil reply closes the hint")

	game.guide.current["words"] = [" Pick up ", "", "not a valid four word phrase", "cardboard box", "turn"]
	var current_turns: Array[Dictionary] = []
	for index in 14:
		current_turns.push_back(teacher("Current attempt %d." % index, "with_hint" if index == 13 else "independent"))
	current_turns.push_back({"role": "recognition", "text": "Noise", "actor": "max", "mode": "uncertain"})
	game.guide.current["turns"] = current_turns
	coach.hint()
	var pending := coach._request
	var payload: Dictionary = coach.payloads.back()
	check(payload["words"] == ["pick up", "cardboard box"], "only two chosen short English terms are sent")
	check(payload["turns"].size() == 12 and payload["turns"][0]["text"] == "Current attempt 2."
		and payload["turns"].back()["mode"] == "with_hint", "request includes only the last twelve accepted current turns")
	check(not JSON.stringify(payload).contains("Stored turn") and not JSON.stringify(payload).contains("Noise"), "saved history and failed recognition stay out")
	game.session.turn_recorded.emit(teacher("A new reply."))
	complete(pending, hint_reply)
	check(not coach.visible and game.session.used == 1, "a teacher reply invalidates an in-flight hint")

	coach.hint()
	pending = coach._request
	game.guide.current["id"] = 2
	complete(pending, hint_reply)
	check(not coach.visible and game.session.used == 1, "an older lesson cannot show a late hint")
	coach.hint()
	pending = coach._request
	game.guide.current["words"] = ["wheel"]
	complete(pending, hint_reply)
	check(not coach.visible, "changing the vocabulary invalidates the response")

	coach.hint()
	pending = coach._request
	game.ui.option.emit("ai", false)
	complete(pending, hint_reply)
	check(not coach.visible and game.session.used == 1, "disabling AI cancels pending coach work")
	game._options["ai"] = false
	var request_count := coach.payloads.size()
	coach.hint()
	check(coach.payloads.size() == request_count, "disabled AI issues no request")
	game._options["ai"] = true
	game._test_mode = true
	coach.hint()
	check(coach.payloads.size() == request_count, "demo mode issues no request")
	game._test_mode = false
	coach.hint()
	complete(coach._request, {"ok": true, "source": "offline", "mode": "hint", "clue": "Подсказка."})
	check(not coach.visible and game.session.used == 1, "a response with the wrong source does not become a hint")
	coach.hint()
	complete(coach._request, {}, HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED, 307)
	check(not coach.visible and game.session.used == 1, "a redirect is handled locally without showing raw server details")

	game.guide.current["turns"] = [teacher("Turn left.")]
	request_count = coach.payloads.size()
	coach.review()
	check(coach.payloads.size() == request_count, "an unfinished lesson needs more than one reliable turn")
	var misheard := teacher("It maybe moves.", "with_hint")
	misheard["uncertain"] = true
	game.guide.current["turns"] = [teacher("Turn left."), teacher("It turn its wheel.", "with_hint"),
		misheard, teacher("Noise.", "uncertain"), {"role": "student", "text": "Which wheel?", "actor": "max", "mode": "cloud"}]
	coach.review()
	var review_reply := {"ok": true, "source": "cloud", "mode": "review", "praise": "Ты объяснил направление.",
		"example": "It turn its wheel.", "correction": "It turns its wheel.", "advice": "Попробуй описать другое движение."}
	complete(coach._request, review_reply)
	await process_frame
	await process_frame
	var copied := labels(coach)
	check(coach.visible and coach._heading.text == "Разбор урока" and "It turns its wheel." in copied, "B shows a review of recent reliable turns")
	check("Самостоятельно 1 · С подсказкой 1" in copied, "review counts independent and assisted reliable teacher turns separately")
	var card := coach.visible_bounds()
	var viewport := root.get_visible_rect()
	check(card.position.x > viewport.size.x * 0.60 and card.end.y < viewport.size.y - 165.0,
		"review lies right of the play area and above subtitle and replay controls")
	coach.review()
	check(not coach.visible, "B closes an open review")

	game.guide.current["completed"] = true
	game.guide.current["turns"] = [teacher("It turn its wheel.")]
	game.guide.current["recent_turns"] = [teacher("This is a later free lesson turn.")]
	coach.review()
	check(coach.payloads.back()["turns"][0]["text"] == "It turn its wheel.", "the review of a finished mini-lesson uses its saved snapshot")
	review_reply["example"] = "Invented mistakes."
	complete(coach._request, review_reply)
	check(coach.visible and not "Invented mistakes." in labels(coach) and not "It turns its wheel." in labels(coach),
		"a review does not show a correction for fabricated evidence")
	check(game.voice.playing and game.session.history.size() == 1 and game.session.used == 1,
		"the coach leaves pupil audio and conversation history untouched")

	coach.review()
	game.guide.current["words"] = ["pick up", "cardboard box"]
	coach.hint()
	complete(coach._request, hint_reply)
	await process_frame
	await process_frame
	check(not coach._hint_words_label.is_visible_in_tree(), "the hint leaves the selected words on the expanded guide")
	game.guide.card.hide()
	await process_frame
	await process_frame
	check(coach._hint_words_label.is_visible_in_tree(), "the words return to the hint when the guide is collapsed")
	coach.hint()

	var long_example := "It turn its wheel and then it moves toward the window. ".repeat(6).strip_edges()
	var long_correction := "It turns its wheel and then it moves toward the window. ".repeat(6).strip_edges()
	game.guide.current["turns"] = [teacher(long_example)]
	coach.review()
	review_reply["example"] = long_example
	review_reply["correction"] = long_correction
	review_reply["advice"] = "Попробуй описать другое движение и расскажи, как робот меняет направление. ".repeat(2).strip_edges()
	complete(coach._request, review_reply)
	for i in 4:
		await process_frame
	check(coach.visible_bounds().end.y < 720.0 - 165.0 and long_example in labels(coach), "long examples remain in a bounded review at 1280 × 720")
	root.size = Vector2i(960, 540)
	for i in 6:
		await process_frame
	viewport = root.get_visible_rect()
	card = coach.visible_bounds()
	check(viewport.size == Vector2(960, 540) and viewport.encloses(card) and card.end.y < viewport.size.y - 165.0,
		"the long review stays inside the 960 × 540 viewport and clears replay controls")
	var bar: VScrollBar = coach._scroll.get_v_scroll_bar()
	check(long_correction in labels(coach), "the full correction appears in the review")
	coach._scroll.scroll_vertical = int(bar.max_value - bar.page)
	await process_frame
	await process_frame
	check(coach._scroll.scroll_vertical > 0
		and coach._content.get_global_rect().end.y <= 1.0 + coach._scroll.get_global_rect().end.y,
		"scrolling can reach the end of the review")

	print("QA_RESULT failures=", failures)
	quit(0 if failures == 0 else 1)
