extends Node

const TEST_COMMANDS := preload("res://scripts/offline.gd")
const SLIDES := preload("res://scripts/slides.gd")
const HISTORY_FILE := "user://lesson-history.json"
const HISTORY_LIMIT := 150
const SCENE_ACTIONS := ["open", "close", "next_slide", "previous_slide"]
const PUPIL_ACTIONS := ["take", "place", "give", "move", "look", "point", "turn", "sit", "stand", "raise_hand", "stop"]

var active_student := "leo"
var history: Array = []
var options: Dictionary = {}
var world
var player
var students
var slides
var ui
var voice
var interaction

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
	voice.availability.connect(_voice_available)
	voice.turn_received.connect(_receive_turn)
	voice.analysis_received.connect(_receive_analysis)
	voice.speech_started.connect(_speech_started)
	voice.speech_ended.connect(_speech_ended)
	voice.failed.connect(_voice_failed)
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
	var mode := "with_hint" if _has_hint else "independent"
	_has_hint = false
	_remember("teacher", text, active_student, mode, "text")
	if _test_mode:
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
	voice.start_recording(pointer)


func finish_recording() -> void:
	if not voice.recording:
		return
	var context := get_context()
	_queued_turn = {"kind": "audio", "actor": active_student}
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


func tick() -> void:
	if _replies.is_empty() or _awaiting_voice():
		return
	var next: Dictionary = _replies.pop_front()
	_deliver_now(str(next["actor"]), str(next["text"]), str(next["mode"]))


func give_floor() -> void:
	if not _accept_input():
		return
	if not _test_mode and not _require_service():
		return
	var actor := active_student
	var page: Dictionary = slides.context()
	students.set_hand(actor, true)
	if not _test_mode:
		if bool(page.get("active", false)):
			var image: String = slides.image_base64()
			if image.is_empty():
				ui.notify("Не удалось подготовить изображение слайда.", 5.0)
				return
			var index := int(page.get("index", 1))
			_slide_request = {"actor": actor, "index": index, "revision": int(slides.get("deck_revision"))}
			voice.analyze_slide(image, index)
		else:
			_send_text("Ask me one short question about the current lesson.", get_context(), "question")
		return
	_test_question(actor, page)


func _test_question(actor: String, page: Dictionary) -> void:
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


func hint() -> void:
	if not _accept_input():
		return
	if not _test_mode:
		if _require_service():
			_send_text("Give me one short hint so I can answer in English. Please wait for my answer.", get_context(), "hint")
		return
	var cue := "Начать объяснение можно с «We use it to…»."
	var pending: Dictionary = _clarifications.get(active_student, {})
	if not pending.is_empty():
		cue = "Уточните цвет коробки или укажите на нужную коробку."
		if str(pending.get("slot", "")) == "target":
			cue = "Укажите на нужное место ЛКМ или опишите, где оно."
	_has_hint = true
	_remember("hint", cue, active_student, "hint")
	ui.notify(cue, 6.0)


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
	return not _speech.is_empty() or not _queued_turn.is_empty() or not _slide_request.is_empty() or students.is_busy(active_student)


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
	return {
		"active_student": active_student,
		"items": world.describe_items(), "targets": world.describe_targets(), "students": actors,
		"holding": world.held_by(active_student), "teacher_holding": world.held_by("teacher"),
		"teacher_position": world.vector_json(player.global_position), "teacher_seated": player.seated,
		"pointed": interaction.pointed, "selected": interaction.selected(), "showing": interaction.showing,
		"visible_items": visible, "slide": slides.context(), "history": _current_lesson.duplicate(),
		"pending": _clarifications.get(active_student, {}), "recent_event": _last_teacher_event,
	}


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
	voice.send_text(text, context, image)


func _accept_input() -> bool:
	if not _queued_turn.is_empty() or not _slide_request.is_empty() or voice.recording:
		ui.notify("Дождитесь ответа на предыдущую реплику.")
		return false
	return true


func _called_student(text: String) -> String:
	var lower := text.to_lower().strip_edges()
	for actor in ["leo", "max"]:
		if lower == actor or lower.begins_with(actor + ",") or lower.begins_with(actor + " ") or lower.begins_with(actor + ":"):
			return actor
	return ""


func _about_slide(text: String) -> bool:
	if not bool(slides.context().get("active", false)):
		return false
	var phrase := text.to_lower()
	return phrase.contains("this slide") or phrase.contains("on the slide") or phrase.contains("on the screen") or phrase.contains("this picture")


func _receive_turn(data: Dictionary) -> void:
	if _queued_turn.is_empty():
		return
	var request := _queued_turn.duplicate()
	_queued_turn.clear()
	var actor := str(data.get("actor", request["actor"]))
	if not students.actors.has(actor):
		actor = str(request["actor"])
	active_student = actor
	var transcribed := str(request["kind"]) == "audio"
	var uncertain := bool(data.get("uncertain", false))
	var input := str(data.get("transcript", request.get("text", ""))).strip_edges()
	if transcribed and (uncertain or input.is_empty()):
		_remember("recognition", "Реплика не распознана.", actor, "uncertain", "voice")
		ui.notify("Речь не удалось распознать. Повторите или нажмите Enter.", 5.0)
		return
	if transcribed:
		_remember("teacher", input, actor, "with_hint" if _has_hint else "independent", "voice")
		_has_hint = false
	var spoken := str(data.get("speech", "")).strip_edges()
	var kind := str(request["kind"])
	if kind == "hint" or kind == "question":
		if not spoken.is_empty() and kind == "hint":
			_has_hint = true
		_deliver(actor, spoken, kind)
		return
	var actions: Variant = data.get("actions", [])
	if actions is Array and actions.is_empty() and spoken.ends_with("?"):
		_clarifications[actor] = {"question": spoken, "request": input}
	else:
		_clarifications.erase(actor)
	_respond(actor, spoken, actions, "cloud")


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
	if students.is_busy(actor) and not only_stop:
		ui.notify("Ученик ещё выполняет предыдущее действие.", 5.0)
		return
	_plans[actor] = {"actions": actions.duplicate(true), "remaining": actions.duplicate(true), "speech": speech, "mode": mode}
	_continue_plan(actor)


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
			var actor_pos: Vector3 = students.actors[actor].global_position
			if actor_pos.distance_to(world.target_position(handle)) > 0.62:
				students.execute(actor, [{"verb": "move", "object": "", "target": handle}])
				return
		remaining.pop_front()
		var error := _scene_action(first)
		if not error.is_empty():
			_finish_plan(actor, false, error)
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
	if success or _test_mode:
		_deliver(actor, phrase, str(plan["mode"]))
	else:
		var report := "Действие не выполнено."
		if not message.is_empty():
			report += " " + message
		ui.notify(report, 5.0)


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
		and int(slides.context().get("index", 0)) == int(request["index"])


func _deliver(actor: String, raw_text: String, mode: String) -> void:
	var text := raw_text.strip_edges()
	if text.is_empty():
		ui.notify("Сервер не вернул реплику.", 5.0)
		return
	if _awaiting_voice() or not _replies.is_empty():
		_replies.push_back({"actor": actor, "text": text, "mode": mode})
		return
	_deliver_now(actor, text, mode)


func _awaiting_voice() -> bool:
	return voice.recording or voice.busy or voice.playing_speech() or not _speech.is_empty() or not _queued_turn.is_empty()


func _deliver_now(actor: String, text: String, mode: String) -> void:
	_latest_reply.clear()
	ui.hide_speech()
	_remember("hint" if mode == "hint" else "student", text, actor, mode)
	var spoken: bool = bool(options.get("voice", true)) and using_ai() and voice.can_speak
	if spoken:
		_speech = {"actor": actor, "text": text}
		voice.speak(actor, text, clampf(float(options.get("speed", 0.62)), 0.25, 1.5))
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
		ui.say(actor, text, maxf(5.0, voice.speech_length() + 1.0))


func _speech_ended(actor: String) -> void:
	students.set_speaking(actor, false)
	_speech.clear()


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
	if role in ["teacher", "recognition"]:
		_attempts.push_back(row)
	history.push_back(row)
	if history.size() > HISTORY_LIMIT:
		history.pop_front()
	if role in ["teacher", "student"] and mode != "recognition":
		_current_lesson.push_back(row)
		if _current_lesson.size() > 12:
			_current_lesson.pop_front()
	if not _test_mode:
		var file := FileAccess.open(HISTORY_FILE, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(history))


func _load_history() -> void:
	if not FileAccess.file_exists(HISTORY_FILE):
		return
	var loaded: Variant = JSON.parse_string(FileAccess.get_file_as_string(HISTORY_FILE))
	if loaded is Array:
		for entry: Variant in loaded.slice(maxi(0, loaded.size() - HISTORY_LIMIT)):
			if entry is Dictionary and entry.get("text") is String and entry.get("role") is String:
				history.push_back(entry)
