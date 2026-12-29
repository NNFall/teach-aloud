extends Node

signal turn_recorded(row: Dictionary)
signal practice_started
signal pupil_action_finished(actor: String, action: Dictionary, success: bool)

const TEST_COMMANDS := preload("res://scripts/offline.gd")
const SLIDES := preload("res://scripts/slides.gd")
const HISTORY_FILE := "user://lesson-history.json"
const WORDS_FILE := "user://practice-words.json"
const PRACTICE_TOPICS := {
	"hello": ["today", "question", "answer", "try", "first", "greet", "start", "ready", "name"],
	"box": ["pick up", "cardboard box", "corner", "tool", "first", "bring", "put", "desk", "box", "move"],
	"relay": ["pass", "give", "hold", "box", "put", "desk", "pick up", "hand"],
	"window": ["window", "open", "close", "cold", "warm", "air", "room", "temperature"],
	"cube": ["turn", "colourful", "try", "mean", "first", "hold", "show", "side", "colour", "color"],
	"lesson": ["question", "answer", "first", "tool", "try", "turn", "pick up", "corner", "today"],
}
const HISTORY_LIMIT := 150
const SCENE_ACTIONS := ["open", "close", "next_slide", "previous_slide"]
const PUPIL_ACTIONS := ["take", "place", "give", "move", "look", "point", "turn", "sit", "stand", "raise_hand", "stop"]

var active_student := "leo"
var history: Array = []
var _history_writer := preload("res://scripts/history_writer.gd").new(HISTORY_FILE)
var options: Dictionary = {}
var world
var player
var students
var slides
var ui
var voice
var interaction
var practice_guide: Node
var robot_demo: Node
var window_station: Node
var _saved_lesson: Dictionary = {}

var _test_commands
var _clarifications: Dictionary = {}
var _queued_turn: Dictionary = {}
var _plans: Dictionary = {}
var _last_teacher_event: Dictionary = {}
var _latest_reply: Dictionary = {}
var _speech: Dictionary = {}
var _replies: Array[Dictionary] = []
var _slide_request: Dictionary = {}
var _has_hint := false
var _practice_pool: Array[String] = []
var _practice_words: Array[String] = []
var _current_lesson: Array = []
var _attempts: Array = []
var _test_mode := false
var _connection_message := "Связь с сервером игры пока недоступна."
var _last_connection_notice := -10000


func setup(dependencies: Dictionary, initial_options: Dictionary, test_mode: bool = false) -> void:
	world = dependencies["world"]
	player = dependencies["player"]
	students = dependencies["students"]
	slides = dependencies["slides"]
	ui = dependencies["ui"]
	voice = dependencies["voice"]
	interaction = dependencies["interaction"]
	options = initial_options
	_test_mode = test_mode
	if _test_mode:
		_test_commands = TEST_COMMANDS.new()
	else:
		_load_history()
		if FileAccess.file_exists(WORDS_FILE):
			var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(WORDS_FILE))
			if data is Array:
				_select_practice_pool(data)
	voice.availability.connect(_voice_available)
	voice.turn_received.connect(_receive_turn)
	voice.analysis_received.connect(_receive_analysis)
	voice.speech_started.connect(_speech_started)
	voice.speech_ended.connect(_speech_ended)
	voice.failed.connect(_voice_failed)
	if voice.has_signal("retrying"):
		voice.connect("retrying", _voice_retrying)
	students.finished.connect(_actions_finished)
	interaction.event_happened.connect(on_interaction)


func submit_text(input: String) -> void:
	var text := input.strip_edges().left(1000)
	if text.is_empty():
		return
	if not _accept_input():
		return
	if not _test_mode and not _require_service():
		return
	var addressee := _called_student(text)
	if not addressee.is_empty():
		active_student = addressee
	var context := get_context()
	if _test_mode:
		_remember("teacher", text, active_student, _attempt_mode(text), "text")
		_has_hint = false
		_test_text(text, context, active_student)
		return
	_send_text(text, context, "text", slides.image_base64() if _about_slide(text) else "")


func start_recording(pointer: bool = false) -> void:
	if voice.recording:
		return
	if not _require_service():
		return
	if voice.get("can_record") == false:
		ui.notify("Распознавание голоса пока недоступно. Нажмите Enter.", 4.0)
		return
	if not _accept_input():
		return
	stop_response_audio()
	if voice.has_method("set_next_speech_settings"):
		var speaker := active_student if bool(options.get("voice", true)) and voice.can_speak else ""
		voice.set_next_speech_settings(speaker, clampf(float(options.get("speed", 1.0)), 0.25, 1.5))
	voice.start_recording(pointer)


func finish_recording() -> void:
	if not voice.recording:
		return
	var context := get_context()
	_queued_turn = {"kind": "audio", "actor": active_student}
	if _pointed_slide():
		voice.finish_recording(context, slides.image_base64())
	else:
		voice.finish_recording(context)
	if voice.recording:
		_queued_turn.clear()


func cancel_recording() -> void:
	if voice.recording and voice.has_method("cancel_recording"):
		voice.cancel_recording()


func stop_response_audio(show_interrupted: bool = false) -> void:
	if show_interrupted and not _speech.is_empty():
		_show_text_reply(str(_speech["actor"]), str(_speech["text"]))
	_speech.clear()
	voice.stop_audio()


func cancel_service_requests() -> void:
	cancel_recording()
	stop_response_audio()
	_queued_turn.clear()
	_slide_request.clear()
	_replies.clear()
	if voice.has_method("cancel_service_requests"):
		voice.cancel_service_requests()


func tick() -> void:
	_history_writer.tick(history)
	for actor: String in _plans.keys():
		var plan: Dictionary = _plans.get(actor, {})
		if plan.has("waiting_for") and not world.opening_in_motion(plan.waiting_for):
			plan.erase("waiting_for")
			_continue_plan(actor)
	if _replies.is_empty() or _awaiting_voice():
		return
	var next: Dictionary = _replies.pop_front()
	_deliver_now(str(next["actor"]), str(next["text"]), str(next["mode"]), next.get("repeat_previous", false))


func give_floor() -> void:
	if not _accept_input():
		return
	if not _test_mode and not _require_service():
		return
	var actor := active_student
	# Asking the pupil a new question ends any earlier request for a reference.
	_clarifications.erase(actor)
	var page: Dictionary = {} if in_demo() else slides.context()
	students.set_hand(actor, true)
	if not _test_mode:
		if bool(page.get("active", false)):
			var image: String = slides.image_base64()
			if image.is_empty():
				ui.notify("Не удалось подготовить изображение слайда.", 5.0)
				return
			var index := int(page.get("index", 1))
			_slide_request = {"actor": actor, "index": index, "revision": int(slides.get("deck_revision")), "focus": _focus_revision()}
			voice.analyze_slide(image, index)
		else:
			var context := get_context()
			context["request_kind"] = "student_question"
			if is_instance_valid(practice_guide):
				var exercise: Dictionary = practice_guide.practice_context()
				if not exercise.get("completed", false):
					context["practice_goal"] = str(exercise.get("prompt", "")).left(160)
			_send_text("Ask me a question about our lesson.", context, "question")
		return
	_test_question(actor, page)


func _test_question(actor: String, page: Dictionary) -> void:
	if in_demo():
		_deliver(actor, robot_demo.practice_question(), "question")
		return
	if bool(page.get("active", false)):
		_deliver(actor, str(page.get("question", SLIDES.DEFAULT_QUESTION)), "question")
		return
	var held: String = world.held_by("teacher")
	if not held.is_empty() and held in _visible_items(actor):
		_deliver(actor, "What is that for?", "question")
	elif world.items.has(interaction.pointed) and interaction.pointed in _visible_items(actor):
		_deliver(actor, "How do we use that?", "question")
	else:
		_deliver(actor, "What are we making today?", "question")


func _attempt_mode(text: String = "") -> String:
	var exposed: bool = is_instance_valid(practice_guide) and practice_guide.has_method("has_course_hint") and practice_guide.has_course_hint()
	if is_instance_valid(practice_guide) and practice_guide.has_method("exposed_practice_word"):
		exposed = exposed or practice_guide.exposed_practice_word(text)
	return "with_hint" if _has_hint or exposed else "independent"


func mark_hint_used() -> void:
	_has_hint = true
	if is_instance_valid(practice_guide) and practice_guide.has_method("mark_course_hint"):
		practice_guide.mark_course_hint()


func in_demo() -> bool:
	return is_instance_valid(robot_demo) and (robot_demo.active or robot_demo.projecting)


func set_demo_context(entering: bool) -> void:
	# A detour to the test bench mustn't finish a map task or leak a prompt
	# or a pending reference into the next exchange.
	if entering:
		_saved_lesson = {
			"history": _current_lesson.duplicate(true), "hints": _has_hint,
			"event": _last_teacher_event.duplicate(true), "pending": _clarifications.duplicate(true),
			"words": _practice_words.duplicate(), "student": active_student,
			"reply": _latest_reply.duplicate(true),
			"replay": voice.take_replay() if voice.has_method("take_replay") else {}
		}
		_latest_reply.clear()
		begin_practice()
	elif not _saved_lesson.is_empty():
		_current_lesson = _saved_lesson.history
		_has_hint = _saved_lesson.hints
		_last_teacher_event = _saved_lesson.event
		_clarifications = _saved_lesson.pending
		_practice_words.assign(_saved_lesson.words)
		active_student = _saved_lesson.student
		_latest_reply = _saved_lesson.reply
		if not _saved_lesson.replay.is_empty():
			voice.restore_replay(_saved_lesson.replay)
		_saved_lesson.clear()
		ui.hide_speech()
		practice_started.emit()


func clear_references() -> void:
	# A wheel clarification does not apply to a direction on the track.
	_clarifications.clear()
	_last_teacher_event.clear()
	_has_hint = false


func begin_practice() -> void:
	ui.hide_speech()
	# Keep saved attempts and the last recording available for recap and replay.
	# A new exercise has its own conversation and hint attribution.
	_current_lesson.clear()
	_clarifications.clear()
	_last_teacher_event.clear()
	_practice_words.clear()
	_has_hint = false
	practice_started.emit()


func _select_practice_pool(terms: Array) -> void:
	_practice_pool.clear()
	for raw: Variant in terms:
		if not raw is String:
			continue
		var term: String = raw.to_lower().strip_edges().trim_prefix("to ").get_slice("(", 0).strip_edges()
		for topic: Array in PRACTICE_TOPICS.values():
			if term in topic and term not in _practice_pool:
				_practice_pool.append(term)


func load_practice_dictionary(path: String) -> void:
	var recap = preload("res://scripts/recap.gd").new()
	if not recap.load_d24(path):
		return
	_select_practice_pool(recap.english_terms())
	if not _test_mode:
		# Persist only the subset usable by these classroom activities.
		var saved := FileAccess.open(WORDS_FILE, FileAccess.WRITE)
		if saved != null:
			saved.store_string(JSON.stringify(_practice_pool))


func practice_pair(topic: String, offset: int) -> Array:
	var choices: Array = PRACTICE_TOPICS.get(topic, PRACTICE_TOPICS["lesson"])
	var pool: Array = choices.filter(func(word: String) -> bool: return word in _practice_pool)
	if pool.is_empty():
		pool = choices
	var pair: Array = []
	for index in mini(2, pool.size()):
		pair.append(pool[posmod(offset * 2 + index, pool.size())])
	return pair


func set_practice_words(words: Array) -> void:
	_practice_words.clear()
	for word: Variant in words:
		if word is String and not word.is_empty() and word.length() <= 48:
			_practice_words.append(word)
		if _practice_words.size() == 2:
			break


func repeat() -> void:
	if str(voice.last_spoken_actor()).is_empty():
		ui.notify("Пока нечего повторить. Сначала послушайте реплику ученика.")
		return
	if not bool(options.get("voice", true)):
		ui.notify("Включите озвучку в настройках, чтобы повторить реплику.")
		return
	if not _accept_input():
		return
	if not _speech.is_empty() or not voice.replay_last():
		ui.notify("Сейчас звучит или готовится другая реплика. Дождитесь её окончания.")


func toggle_reply_text() -> void:
	if _latest_reply.is_empty():
		ui.notify("Дождитесь реплики ученика. Её текст можно будет открыть клавишей K.")
		return
	if ui.has_speech_text():
		ui.hide_speech()
		return
	ui.say(str(_latest_reply["actor"]), str(_latest_reply["text"]), 0.0)


func listening_state() -> Array:
	var repeat_actor: String = voice.last_spoken_actor()
	var can_repeat: bool = (
		bool(options.get("voice", true)) and not voice.busy and not voice.recording
		and _speech.is_empty() and _queued_turn.is_empty() and _slide_request.is_empty()
	)
	return [repeat_actor, str(_latest_reply.get("actor", "")), can_repeat]


func busy() -> bool:
	return not _speech.is_empty() or not _queued_turn.is_empty() or not _slide_request.is_empty() or students.is_busy(active_student) or _plans.has(active_student)


func thinking() -> bool:
	return not _queued_turn.is_empty() or not _slide_request.is_empty() \
		or (not _speech.is_empty() and not voice.playing_speech())


func using_ai() -> bool:
	return bool(options.get("ai", true)) and voice.connected


func lesson_attempts() -> Array:
	return _attempts.duplicate(true)


func on_interaction(event: Dictionary) -> void:
	_last_teacher_event = event.duplicate()
	var verb := str(event.get("verb", ""))
	if verb == "point" or verb == "show":
		var id := str(event.get("object", ""))
		var pos: Vector3 = world.target_position(id)
		if pos.is_finite():
			students.observe(pos + Vector3.UP * 0.1)


func get_context() -> Dictionary:
	var actors: Array = students.get_state()
	var visible: Array = []
	for entry: Dictionary in actors:
		entry["visible_items"] = _visible_items(str(entry["id"]))
		if str(entry["id"]) == active_student:
			visible = entry["visible_items"]
	var cue := ""
	if is_instance_valid(practice_guide) and practice_guide.has_method("course_cue"):
		cue = practice_guide.course_cue()
	var context := {
		"active_student": active_student,
		"pupil_handoff": true,
		"practice_words": _practice_words.duplicate() if cue.is_empty() else [],
		"practice_goal": cue,
		"items": world.describe_items(), "targets": world.describe_targets(), "students": actors,
		"holding": world.held_by(active_student), "teacher_holding": world.held_by("teacher"),
		"teacher_position": world.vector_json(player.global_position), "teacher_seated": player.seated,
		"pointed": interaction.pointed, "selected": interaction.selected(), "showing": interaction.showing,
		"visible_items": visible, "slide": slides.context(), "history": _current_lesson.duplicate(),
		"pending": _clarifications.get(active_student, {}), "recent_event": _last_teacher_event,
	}
	if is_instance_valid(window_station):
		context["room_air"] = window_station.facts()
	if in_demo():
		if assembling():
			context["robot_assembly"] = robot_demo.assembly.facts()
			context["pointed"] = ""
			context["showing"] = false
			context["selected"] = "robot_lab"
		else:
			context["robot_demo"] = robot_demo.scene_facts()
		context["slide"] = {"active": false}
		if robot_demo.active:
			context["selected"] = "robot_lab"
			context["pointed"] = ""
	elif _pointed_slide():
		# The mouse is over the slide. A prop behind it is not being indicated.
		context["selected"] = ""
		context["pointed"] = ""
		context["showing"] = false
	elif is_instance_valid(robot_demo) and interaction.selected() == "robot_lab":
		context["robot_demo"] = robot_demo.scene_facts()
	# A marker can stay visible behind us. It must not replace the object
	# currently indicated by the teacher in the physical room.
	if not _pointed_slide() and (interaction.showing or interaction.selected() not in ["board", "laptop"]):
		context["slide"].erase("detail")
	return context


func _require_service() -> bool:
	if not bool(options.get("ai", true)) and not _test_mode:
		ui.notify("Включите ИИ в настройках, чтобы поговорить с учениками.", 5.0)
		return false
	if not voice.connected:
		_connection_notice(_connection_message)
		return false
	return true


func _voice_available(connected: bool, message: String) -> void:
	if connected:
		_last_connection_notice = -10000
		return
	if not message.is_empty():
		_connection_message = message
	if not _test_mode and bool(options.get("ai", true)):
		_connection_notice(_connection_message)


func _connection_notice(message: String) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_connection_notice < 2500:
		return
	_last_connection_notice = now
	ui.notify(message, 6.0)


func _send_text(text: String, context: Dictionary, kind: String, image: String = "") -> void:
	stop_response_audio()
	_queued_turn = {"kind": kind, "text": text, "actor": active_student}
	if kind == "text":
		# Only a confirmed turn should advance the exercise. A request to
		# repeat might arrive here before we know that it is a replay.
		_queued_turn["attempt"] = _attempt_mode(text)
	voice.send_text(text, context, image)


func _accept_input() -> bool:
	if assembling() and robot_demo.assembly.busy():
		ui.notify("Дождись установки детали.")
		return false
	if not _queued_turn.is_empty() or not _slide_request.is_empty() or voice.recording:
		ui.notify("Дождитесь ответа на предыдущую реплику.")
		return false
	return true


func _called_student(text: String) -> String:
	var lower := text.to_lower().replace("’", "'").strip_edges()
	# A bare name can be the recipient of an outstanding handoff, rather
	# than the pupil who should now speak.
	var pending: Dictionary = _clarifications.get(active_student, {})
	var recipient := RegEx.create_from_string("^(?:to )?(?:leo|max)(?:,? please)?[.!?]*$")
	if recipient.search(lower) != null and str(pending.get("question", "")).to_lower().begins_with("who "):
		return ""
	var greeting := RegEx.create_from_string("^(?:(?:hi|hello|hey|please|good (?:morning|afternoon|evening))[, ]+)+")
	lower = greeting.sub(lower, "")
	var names := RegEx.create_from_string("^(?:leo|max)(?:\\s*[,]?\\s*(?:and|&)\\s+|,\\s*)(?:leo|max)\\b")
	if names.search(lower) != null:
		return ""
	var prefix := RegEx.create_from_string("^(leo|max)(?:$|[,:!?.]|\\s+)")
	var first := prefix.search(lower)
	if first != null:
		var rest := lower.substr(first.get_string(1).length())
		var narration := RegEx.create_from_string("^\\s+(?:is|was|has|had|wants|says|said|took|opened|closed|holds|told|asked|likes|needs|did|picked|puts|gave|gives|tells|looks|brings|takes|passes|passed|hands|handed|received|got|attached|installed|removed|detached)\\b")
		if narration.search(rest) == null:
			return first.get_string(1)
	var last := RegEx.create_from_string(",\\s*(leo|max)[!?.]*$").search(lower)
	return last.get_string(1) if last != null else ""


func _focus_revision() -> int:
	return int(slides.focus_revision) if slides.has_method("pointer_visible") else -1


func _pointed_slide() -> bool:
	return not in_demo() and slides.has_method("pointer_visible") and slides.active and slides.enlarged and slides.pointer_visible()


func _about_slide(text: String) -> bool:
	if in_demo() or not bool(slides.context().get("active", false)):
		return false
	var phrase := text.to_lower()
	return _pointed_slide() or phrase.contains("this slide") or phrase.contains("on the slide") or phrase.contains("on the screen") or phrase.contains("this picture")


func _receive_turn(data: Dictionary) -> void:
	if _queued_turn.is_empty():
		return
	var request := _queued_turn.duplicate()
	_queued_turn.clear()
	# A reply belongs to the student addressed when the turn began. Tab can
	# already have selected somebody else for the teacher's next utterance.
	var actor := str(request["actor"])
	var transcribed := str(request["kind"]) == "audio"
	var uncertain := bool(data.get("uncertain", false))
	var input := str(data.get("transcript", request.get("text", ""))).strip_edges()
	if transcribed and (uncertain or input.is_empty()):
		_remember("recognition", "Реплика не распознана.", actor, "uncertain", "voice")
		ui.notify("Не удалось разобрать фразу. Скажи ещё раз или напиши через Enter.", 6.0)
		return
	if str(request["kind"]) in ["text", "audio"]:
		var speaker := str(data.get("actor", actor))
		if students.actors.has(speaker):
			if active_student == actor and speaker != actor and input.to_lower().contains(speaker):
				active_student = speaker
			actor = speaker
	if transcribed and data.get("incomplete", false):
		_remember("recognition", "Слышна только часть фразы.", actor, "uncertain", "voice")
		ui.notify("Слышна только часть фразы. Скажи её целиком ещё раз.", 5.0)
		_respond(actor, str(data.get("speech", "Could you finish that?")), [], "cloud")
		return
	var spoken := str(data.get("speech", "")).strip_edges()
	var kind := str(request["kind"])
	if kind == "hint" or kind == "question":
		if not spoken.is_empty() and kind == "hint":
			_has_hint = true
		_deliver(actor, spoken, kind)
		return
	var actions: Variant = data.get("actions", [])
	if data.get("repeat_previous", false) == true:
		# An explicit replay is never an instruction. Keep the last question
		# and the request that led to it together, even across many replays.
		var last: Dictionary = {} if _current_lesson.is_empty() else _current_lesson.back()
		if not actions is Array or not actions.is_empty() or last.get("role") != "student" or last.get("actor") != actor or last.get("text") != spoken:
			ui.notify("Не удалось повторить эту реплику. Нажми J, чтобы переслушать последнюю запись.", 5.0)
			return
		_remember("teacher", input, actor, "repeat", "voice" if transcribed else "text")
		_deliver(actor, spoken, "repeat", true)
		return
	if transcribed:
		_remember("teacher", input, actor, _attempt_mode(input), "voice")
		_has_hint = false
	elif kind == "text":
		_remember("teacher", str(request.get("text", input)), actor, request.get("attempt", "independent"), "text")
		_has_hint = false
	if actions is Array and actions.is_empty() and _needs_reference(input, spoken):
		_clarifications[actor] = {"question": spoken, "request": input}
	else:
		_clarifications.erase(actor)
	_respond(actor, spoken, actions, "cloud")


func _needs_reference(request: String, reply: String) -> bool:
	# A pupil may ask a normal follow-up. Only carry forward an unresolved
	# instruction when the pupil asked which object, person or destination.
	if not reply.ends_with("?"):
		return false
	var ask := reply.strip_edges().to_lower()
	var prompt := RegEx.create_from_string("\\b(which|where|who|what colou?r|what box|what corner|do you mean)\\b")
	if prompt.search(ask) == null:
		return false
	var intent := RegEx.create_from_string("\\b(get|bring|pick|take|move|put|place|carry|hand|give|pass|attach|install|fit|add|remove|mount|connect|insert|detach|disconnect|deliver|turn|look|point|show|set|open|close|go|walk|stand|sit|need|want|this|that|there|one)\\b")
	return intent.search(request.to_lower()) != null


func _test_text(text: String, context: Dictionary, actor: String) -> void:
	var data: Dictionary = _test_commands.parse(text, context, _clarifications.get(actor, {}))
	_clarifications[actor] = data.get("pending", {})
	_respond(actor, str(data.get("reply", "")), data.get("actions", []), "test")


func _respond(actor: String, speech: String, actions: Variant, mode: String) -> void:
	if not _validate_actions(actions):
		ui.notify("Сервер предложил действие, которого нет в сцене.", 5.0)
		return
	if actions.is_empty():
		_deliver(actor, speech, mode)
		return
	var only_stop: bool = actions.size() == 1 and str(actions[0]["verb"]) == "stop"
	if (students.is_busy(actor) or _plans.has(actor)) and not only_stop:
		ui.notify("Ученик ещё выполняет предыдущее действие.", 5.0)
		return
	_plans[actor] = {"actions": actions.duplicate(true), "remaining": actions.duplicate(true), "speech": speech, "mode": mode}
	_continue_plan(actor)
	# Acknowledge acceptance while walking. Claims of success still wait for
	# all the physical actions to finish, and failures keep their own notice.
	if _plans.has(actor) and mode == "cloud" and speech == "Okay." and not only_stop:
		_plans[actor]["acknowledged"] = true
		_deliver(actor, speech, mode)


func assembling() -> bool:
	return in_demo() and robot_demo.get("assembly") != null and robot_demo.assembly.active


func assembly_settled(actor: String, id: String, attached: bool) -> void:
	var plan: Dictionary = _plans.get(actor, {})
	if not plan.has("assembling") or plan.assembling != id:
		return
	var action: Dictionary = plan.actions[0]
	var completed: bool = (action.verb == "attach") == attached
	_finish_plan(actor, completed, "" if completed else "The part isn't in place.")


func _validate_actions(actions: Variant) -> bool:
	if not actions is Array or actions.size() > 4:
		return false
	for entry: Variant in actions:
		if not entry is Dictionary:
			return false
		for key in ["verb", "object", "target"]:
			if not entry.get(key) is String:
				return false
		var verb: String = entry["verb"]
		var id: String = entry["object"]
		var target: String = entry["target"]
		if verb in ["attach", "remove"]:
			return actions.size() == 1 and target.is_empty() and assembling() and robot_demo.assembly.can_apply(id, verb == "attach")
		if assembling():
			return false
		if verb not in PUPIL_ACTIONS and verb not in SCENE_ACTIONS:
			return false
		if (not id.is_empty() and not world.has_target(id)) or (not target.is_empty() and not world.has_target(target)):
			return false
		if verb in ["take", "place", "give"] and not world.items.has(id):
			return false
		if verb in ["place", "move", "give"] and target.is_empty():
			return false
		if verb in ["look", "point", "turn", "open", "close"] and id.is_empty():
			return false
	return true


func _continue_plan(actor: String) -> void:
	var plan: Dictionary = _plans[actor]
	var remaining: Array = plan["remaining"]
	while not remaining.is_empty():
		var first: Dictionary = remaining[0]
		if first.verb in ["attach", "remove"]:
			plan["assembling"] = first.object
			if not robot_demo.assembly.act(first.object, first.verb == "attach", actor):
				_finish_plan(actor, false, "That part isn't available.")
			return
		if str(first["verb"]) not in SCENE_ACTIONS:
			var steps: Array = []
			while not remaining.is_empty() and str(remaining[0]["verb"]) not in SCENE_ACTIONS:
				steps.push_back(remaining.pop_front())
			students.execute(actor, steps)
			return
		var verb := str(first["verb"])
		var id := str(first["object"])
		if verb in ["open", "close"] and world.is_openable(id) and not bool(first.get("approached", false)):
			first["approached"] = true
			var handle: String = world.open_approach_id(id)
			students.execute(actor, [{"verb": "move", "object": "", "target": handle}])
			return
		remaining.pop_front()
		var error := _scene_action(first)
		if not error.is_empty():
			_finish_plan(actor, false, error)
			return
		if verb in ["open", "close"]:
			var action_index: int = plan.actions.size() - remaining.size() - 1
			var moved: bool = world.opening_in_motion(id)
			plan.actions[action_index]["changed"] = moved
			if moved:
				plan["waiting_for"] = id
				return
	_finish_plan(actor, true, "")


func _scene_action(action: Dictionary) -> String:
	var verb := str(action["verb"])
	if verb in ["next_slide", "previous_slide"]:
		if not slides.active:
			return "The presentation is off."
		var before: int = int(slides.context().get("index", 0))
		slides.step(1 if verb == "next_slide" else -1)
		if before == int(slides.context().get("index", 0)):
			return "There isn't another slide."
		return ""
	if world.has_method("set_open") and world.set_open(str(action["object"]), verb == "open"):
		return ""
	return "I can't open it." if verb == "open" else "I can't close it."


func _actions_finished(actor: String, success: bool, message: String) -> void:
	if not _plans.has(actor):
		return
	if success:
		_continue_plan(actor)
	else:
		_finish_plan(actor, false, message)


func _finish_plan(actor: String, success: bool, message: String) -> void:
	var plan: Dictionary = _plans[actor]
	_plans.erase(actor)
	var phrase := str(plan["speech"]) if success else message
	var last: Dictionary = plan["actions"].back()
	_last_teacher_event = {"type": "action_result", "actor": actor, "verb": last["verb"],
		"object": last["object"], "target": last["target"], "ok": success, "reason": message}
	if success:
		for action: Dictionary in plan["actions"]:
			pupil_action_finished.emit(actor, action.duplicate(true), true)
	else:
		pupil_action_finished.emit(actor, last.duplicate(true), false)
	if success and plan.get("acknowledged", false):
		return
	if success:
		_deliver(actor, phrase, str(plan["mode"]))
	elif not message.is_empty():
		# A physical action can fail *after* a valid cloud response. The
		# pupil reports it through the same listening / J / K path. This
		# also keeps an English answer out of the always-visible toast.
		_deliver(actor, message, "action_feedback")
	else:
		ui.notify("Не удалось выполнить поручение.", 5.0)


func _receive_analysis(data: Dictionary) -> void:
	if _slide_request.is_empty():
		return
	var request := _slide_request.duplicate()
	_slide_request.clear()
	var index := int(request["index"])
	if not _current_slide_request(request) or int(data.get("index", index)) != index:
		return
	var question := str(data.get("question", "")).strip_edges()
	if question.is_empty():
		ui.notify("Сервер не вернул вопрос по слайду.", 5.0)
		return
	slides.set_analysis(index, str(data.get("description", "")), question)
	_deliver(str(request["actor"]), question, "question")


func _current_slide_request(request: Dictionary) -> bool:
	return slides.active and int(slides.get("deck_revision")) == int(request["revision"]) \
		and int(slides.context().get("index", 0)) == int(request["index"]) \
		and int(request.get("focus", -1)) == _focus_revision()


func _deliver(actor: String, raw_text: String, mode: String, repeat_previous := false) -> void:
	var text := raw_text.strip_edges()
	if text.is_empty():
		ui.notify("Сервер не вернул реплику.", 5.0)
		return
	if _awaiting_voice() or not _replies.is_empty():
		_replies.push_back({"actor": actor, "text": text, "mode": mode, "repeat_previous": repeat_previous})
		return
	_deliver_now(actor, text, mode, repeat_previous)


func _awaiting_voice() -> bool:
	return voice.recording or voice.busy or voice.playing_speech() or not _speech.is_empty() or not _queued_turn.is_empty()


func _deliver_now(actor: String, text: String, mode: String, repeat_previous := false) -> void:
	if mode == "question":
		students.set_hand(actor, false)
	_latest_reply.clear()
	ui.hide_speech()
	_remember("hint" if mode == "hint" else "student", text, actor, mode)
	var spoken: bool = bool(options.get("voice", true)) and using_ai() and voice.can_speak
	if spoken:
		_speech = {"actor": actor, "text": text}
		var speed := clampf(float(options.get("speed", 1.0)), 0.25, 1.5)
		if repeat_previous and voice.has_method("play_cached_reply") and voice.play_cached_reply(actor, text, speed):
			return
		voice.speak(actor, text, speed)
	else:
		_show_text_reply(actor, text)
		students.set_speaking(actor, true)
		get_tree().create_timer(1.0, false).timeout.connect(students.set_speaking.bind(actor, false))


func _show_text_reply(actor: String, text: String) -> void:
	_latest_reply = {"actor": actor, "text": text}
	ui.say(actor, text, 8.0)


func _speech_started(actor: String) -> void:
	students.set_speaking(actor, true)
	if _speech.is_empty():
		return
	var text := str(_speech["text"])
	_latest_reply = {"actor": actor, "text": text}
	if bool(options.get("subtitles", false)):
		# The duration is unknown while the first audio packets arrive.
		ui.say(actor, text, 0.0)


func _speech_ended(actor: String) -> void:
	students.set_speaking(actor, false)
	if not _speech.is_empty() and bool(options.get("subtitles", false)) and ui.has_speech_text():
		ui.say(actor, str(_speech["text"]), 2.5)
	_speech.clear()


func _voice_retrying(kind: String, _attempt: int) -> void:
	ui.notify("Повторяю запрос озвучки…" if kind == "speak" else "Повторяю запрос…", 1.5)


func _voice_failed(kind: String, message: String) -> void:
	if kind == "turn":
		var request := _queued_turn.duplicate()
		_queued_turn.clear()
		if str(request.get("kind", "")) == "audio":
			_remember("recognition", "Голосовая реплика не обработана.", str(request["actor"]), "unavailable", "voice")
	elif kind == "mic" and str(_queued_turn.get("kind", "")) == "audio":
		_queued_turn.clear()
	elif kind == "speak" and not _speech.is_empty():
		_show_text_reply(str(_speech["actor"]), str(_speech["text"]))
		_speech.clear()
	elif kind == "slide":
		_slide_request.clear()
	if kind == "mic" and not message.is_empty():
		ui.notify(message, 6.0)
	else:
		_connection_notice(message if not message.is_empty() else _connection_message)


func _visible_items(actor: String) -> Array:
	var pupil: Node3D = students.actors.get(actor)
	if pupil == null:
		return []
	var eyes := Transform3D(pupil.global_basis, pupil.global_position + Vector3.UP * 1.30)
	if pupil.has_method("eyes_transform"):
		eyes = pupil.eyes_transform()
	var visible: Array = []
	for id: String in world.items:
		var item: Dictionary = world.items[id]
		if str(item["holder"]) == actor:
			visible.push_back(id)
			continue
		var node: Node3D = item["node"]
		var point := node.global_position + node.global_basis.y * Vector3(item["size"]).y * 0.55
		var direction := eyes.origin.direction_to(point)
		if eyes.basis.z.dot(direction) < 0.25 or eyes.origin.distance_to(point) > 8.5:
			continue
		var query := PhysicsRayQueryParameters3D.create(eyes.origin, point, 1 | 2 | 4)
		if pupil is CollisionObject3D:
			query.exclude = [pupil.get_rid()]
		var ray := pupil.get_world_3d().direct_space_state.intersect_ray(query)
		if ray.is_empty() or (is_instance_valid(ray["collider"]) and str(ray["collider"].get_meta("id", "")) == id):
			visible.push_back(id)
	return visible


func _remember(role: String, text: String, actor: String, mode: String, input: String = "") -> void:
	var row := {"role": role, "text": text, "actor": actor, "mode": mode, "time": int(Time.get_unix_time_from_system())}
	if not input.is_empty():
		row["input"] = input
	if role in ["teacher", "recognition"] and mode != "repeat":
		_attempts.push_back(row)
	history.push_back(row)
	if history.size() > HISTORY_LIMIT:
		history.pop_front()
	if role in ["teacher", "student"] and mode not in ["recognition", "repeat"]:
		_current_lesson.push_back(row)
		if _current_lesson.size() > 12:
			_current_lesson.pop_front()
	turn_recorded.emit(row.duplicate(true))
	if not _test_mode:
		_history_writer.changed()


func _exit_tree() -> void:
	if not _history_writer.close(history):
		push_warning("Lesson history could not be saved on exit.")


func _load_history() -> void:
	if not FileAccess.file_exists(HISTORY_FILE):
		return
	var loaded: Variant = JSON.parse_string(FileAccess.get_file_as_string(HISTORY_FILE))
	if loaded is Array:
		for entry: Variant in loaded.slice(maxi(0, loaded.size() - HISTORY_LIMIT)):
			if entry is Dictionary and entry.get("text") is String and entry.get("role") is String:
				history.push_back(entry)
