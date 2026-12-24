extends RefCounted

const ROUTE = preload("res://scripts/course_lessons.gd")
const LEXICON = preload("res://scripts/course_lexicon.gd")
const REVIEW = preload("res://scripts/course_review.gd")
const CONTEXT = preload("res://scripts/course_context.gd")
const LESSONS = ROUTE.LESSONS
const CHAPTER_SIZE := 3

var profile = REVIEW.new()
var index := -1
var repeat_task: Dictionary = {}
var step := 0
var assisted := false
var revealed := false
var used_hint := false
var message := ""
var last_label := ""
var _performed := false
var _spoken := false
var _step_help := false
var _matched: Array[String] = []
var _recorded_actor := ""
var _pending_scene_request: Dictionary = {}


func setup(persist: bool, old_words: Array) -> void:
	profile.setup(persist, old_words)


func active() -> bool:
	return index >= 0 or not repeat_task.is_empty()


func is_review() -> bool:
	return not repeat_task.is_empty()


func count() -> int:
	return 1 if is_review() else LESSONS[index].steps.size()


func finished() -> bool:
	return active() and step >= count()


func unlocked() -> int:
	var next := 0
	while next < LESSONS.size() and profile.completed.has(LESSONS[next].id):
		next += 1
	return next


func chapter() -> int:
	return mini(4, 1 + floori(unlocked() / float(CHAPTER_SIZE)))


func map_data() -> Dictionary:
	var next := unlocked()
	var current := index if not finished() else -1
	var lessons := []
	for i in LESSONS.size():
		var entry: Dictionary = LESSONS[i]
		var status: String = profile.completed.get(entry.id, "")
		lessons.append({"title": entry.title, "description": entry.description, "turns": entry.steps.size(),
			"done": not status.is_empty(), "assisted": status == "with_hint", "locked": i > next})
	var reviewing := is_review() and not finished()
	var task: Dictionary = repeat_task if reviewing else profile.recommendation(chapter())
	var note := "Открой следующий уровень, чтобы потренировать слова из своего файла."
	if not task.is_empty():
		var prefix := "Новое слово" if task.fresh else ("Пора повторить" if task.due else "Ещё раз")
		if reviewing:
			prefix = "В процессе"
		note = "%s · %s\n%s" % [prefix, task.ru, task.title]
	return {"chapters": ROUTE.CHAPTERS, "lessons": lessons, "total_done": next,
		"active": current, "focus": current if current >= 0 else mini(next, LESSONS.size() - 1),
		"review_count": task.get("eligible", 0), "review_enabled": not task.is_empty(),
		"review_active": reviewing, "review_text": note, "matched": profile.words.size()}


func start_lesson(i: int) -> bool:
	if i < 0 or i >= LESSONS.size() or i > unlocked():
		return false
	leave()
	index = i
	return true


func start_review() -> bool:
	var task: Dictionary = profile.recommendation(chapter())
	if task.is_empty():
		return false
	leave()
	repeat_task = task
	return true


func leave() -> void:
	index = -1
	repeat_task = {}
	step = 0
	assisted = false
	last_label = ""
	_clear_step()


func _clear_step() -> void:
	revealed = false
	used_hint = false
	_performed = false
	_spoken = false
	_step_help = false
	_matched.clear()
	_recorded_actor = ""
	_pending_scene_request.clear()
	message = ""


func title() -> String:
	return str(repeat_task.title) if is_review() else str(LESSONS[index].title)


func description() -> String:
	if is_review():
		return "Повторение в ситуации «%s». %s" % [title(), repeat_task.prompt]
	return str(LESSONS[index].description)


func target() -> Dictionary:
	if finished() or not active():
		return {}
	if not is_review():
		return LESSONS[index].steps[step]
	var length := 1 if repeat_task.scene == 0 else 2
	var groups := [[repeat_task.word]]
	var extra := CONTEXT.extra_words(repeat_task.word, repeat_task.scene)
	if not extra.is_empty():
		groups.append(extra)
	return {"label": title(), "prompt": repeat_task.prompt,
		"need": groups, "min": length,
		"question": "спроси" in repeat_task.prompt.to_lower()}


func words() -> Array[String]:
	var result: Array[String] = []
	for group: Array in target().get("need", []):
		if result.size() < 2:
			result.append(group[0])
	return result


func reveal() -> void:
	if not active() or finished():
		return
	revealed = true
	used_hint = true


func note_hint() -> void:
	if active() and not finished():
		used_hint = true


func submit(row: Dictionary, scene_state: Dictionary = {}) -> bool:
	# A pupil answer, a replay, or rejected speech must never advance a node.
	if not active() or finished() or row.get("role") != "teacher" or row.get("uncertain", false):
		return false
	if row.get("input") not in ["voice", "text"] or row.get("mode") not in ["independent", "with_hint"]:
		return false
	var text := str(row.get("text", "")).strip_edges()
	if text.is_empty():
		return false
	var task := target()
	var helped: bool = used_hint or row.mode == "with_hint"
	used_hint = helped
	var required_action: Dictionary = task.get("scene_action", {})
	if not required_action.is_empty() and _negates_action(text, str(required_action.verb)):
		_pending_scene_request.clear()
		message = "Попроси выполнить действие из задания."
		return false
	var checked_text := text
	if not _pending_scene_request.is_empty():
		if row.get("actor") == _pending_scene_request.get("actor") and _pending_scene_request.get("asked", false) and _matches_any(text, task.need[1]):
			checked_text = str(_pending_scene_request.text) + " " + text
			helped = helped or bool(_pending_scene_request.get("helped", false))
		else:
			_pending_scene_request.clear()
	var matched: Array[String] = []
	for group: Array in task.need:
		var recognized := false
		for option: String in group:
			if LEXICON.matches(checked_text, option):
				recognized = true
				if option in profile.words and option not in matched:
					matched.append(option)
				break
		if not recognized:
			if not required_action.is_empty() and _matches_any(text, task.need[0]) and not _matches_any(text, task.need[1]) and scene_state.get("id") == required_action.object and scene_state.has("open") and bool(scene_state.open) != bool(required_action.open):
				_pending_scene_request = {"actor": row.get("actor", ""), "text": text, "helped": helped, "asked": false}
				message = "Уточни ученику, какой предмет нужен."
				return false
			message = "Добавь деталь из задания." if is_review() and group != task.need.front() else "Попробуй ещё раз. Нужно слово из задания."
			return false
	if LEXICON.word_count(checked_text) < int(task.get("min", 1)):
		message = "Добавь пару слов по ситуации."
		return false
	if task.get("question", false) and not LEXICON.is_question(text):
		message = "Теперь задай вопрос ученику."
		return false
	if not required_action.is_empty():
		if scene_state.get("id") != required_action.object or not scene_state.has("open"):
			message = "Не удалось проверить состояние предмета. Попробуй ещё раз."
			return false
		if bool(scene_state.open) == bool(required_action.open):
			message = "Сначала подготовь предмет, затем повтори просьбу."
			return false
	_spoken = true
	_pending_scene_request.clear()
	_recorded_actor = str(row.get("actor", ""))
	_step_help = helped
	_matched = matched
	return _try_finish()


static func _matches_any(text: String, options: Array) -> bool:
	for option: String in options:
		if LEXICON.matches(text, option):
			return true
	return false


func note_scene_clarification(actor: String, text: String) -> void:
	if _pending_scene_request.is_empty() or actor != _pending_scene_request.get("actor"):
		return
	var question := text.to_lower().strip_edges()
	var reference := RegEx.create_from_string("\\b(which|what|show me)\\b")
	if question.ends_with("?") and reference.search(question) != null:
		_pending_scene_request["asked"] = true
	else:
		_pending_scene_request.clear()


static func _negates_action(text: String, verb: String) -> bool:
	# Do not treat "don't open" as a request to open. Limit this guard to the
	# target verb, so "don't close it; open the window" remains a valid request.
	var target := "open(?:s|ed|ing)?|unlatch(?:es|ed|ing)?" if verb == "open" else "clos(?:e|es|ed|ing)|shut(?:s|ting)?"
	var pattern := "\\b(?:don't|do\\s+not|doesn't|does\\s+not|didn't|did\\s+not|never|not|cannot|can't|without|avoid|no\\s+need\\s+to)(?:\\s+[a-z']+){0,4}\\s+(?:" + target + ")\\b"
	var matcher := RegEx.create_from_string(pattern)
	return matcher.search(text.to_lower().replace("’", "'").replace(",", " ")) != null


func interaction(event: Dictionary) -> bool:
	if not active() or finished() or event.get("actor") != "teacher" or not event.get("ok", false):
		return false
	var task := target()
	if event.get("object") != "cube" or not ((task.get("show", false) and event.get("verb") == "show")
			or (task.get("rotate", false) and event.get("verb") == "turn")):
		return false
	_performed = true
	return _try_finish()


func delivery(actor: String, action: Dictionary, success: bool, on_desk: bool) -> bool:
	if not active() or finished() or not target().get("delivery", false) or not _spoken:
		return false
	if actor != _recorded_actor:
		return false
	if success and action.get("verb") == "place" and action.get("object") == "blue_box" and action.get("target") == "teacher_desk" and on_desk:
		_performed = true
		return _try_finish()
	message = "Уточни, куда отнести синюю коробку."
	return false


func scene_action_result(actor: String, action: Dictionary, success: bool, scene_state: Dictionary) -> bool:
	if not active() or finished() or not _spoken or actor != _recorded_actor:
		return false
	var required: Dictionary = target().get("scene_action", {})
	if required.is_empty() or action.get("verb") != required.verb or action.get("object") != required.object:
		return false
	if success and scene_state.get("id") == required.object and scene_state.has("open") and bool(scene_state.open) == bool(required.open):
		_performed = true
		return _try_finish()
	_spoken = false
	_recorded_actor = ""
	message = "Ученик не смог выполнить просьбу. Попробуй ещё раз."
	return false


func _try_finish() -> bool:
	var task := target()
	if not _spoken:
		message = "Действие выполнено. Теперь скажи фразу."
		return false
	if not _performed:
		for key in ["delivery", "show", "rotate", "scene_action"]:
			if task.get(key, false):
				message = {"delivery": "Жду синюю коробку на твоём столе.", "show": "Теперь покажи кубик правой кнопкой мыши.", "rotate": "Поверни грань кубика на T.", "scene_action": "Жду, пока ученик выполнит просьбу."}[key]
				return false
	assisted = assisted or _step_help
	profile.practice_words(_matched, _step_help, int(repeat_task.scene) if is_review() else -1)
	last_label = "С подсказкой" if _step_help else "Самостоятельно"
	step += 1
	_clear_step()
	if finished() and not is_review():
		profile.complete(LESSONS[index].id, assisted)
	return true
