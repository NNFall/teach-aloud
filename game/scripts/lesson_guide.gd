extends Control

enum Step { GREET, PRESENT, ASK, ANSWER, BOX, CUBE, EXPLAIN, FREE }
enum TalkMode { VOICE, TEXT, DISABLED, NO_CONNECTION }

const PAPER := Color(0.985, 0.975, 0.935, 0.98)
const INK := Color(0.12, 0.22, 0.19)
const MUTED := Color(0.31, 0.39, 0.35)
const GREEN := Color(0.14, 0.40, 0.30)
const LINE := Color(0.83, 0.86, 0.78)
const SPEAK := "Пробел — держать и говорить.\nEnter — написать."
const COURSE_LEXICON = preload("res://scripts/course_lexicon.gd")
const RELAY = preload("res://scripts/relay_lesson.gd")

const STEPS := [
	["Поздоровайся", "Скажи пару слов по-английски всему классу.", SPEAK],
	["Открой презентацию", "Посмотри, с чего начинается урок.", "P — включить слайды."],
	["Вопрос ученика", "Послушай вопрос по слайду.", "Tab — выбрать ученика.\nQ — попросить его задать вопрос."],
	["Ответь своими словами", "Достаточно одной фразы по-английски.", "J — повтор. K — текст. H — подсказка."],
	["Дай поручение", "Попроси перенести синюю коробку на учительский стол. Дождись результата.", SPEAK],
	["Покажи кубик", "Кубик лежит на парте. Возьми его и повернись к ученикам.", "E — взять. Зажми ПКМ, чтобы показать."],
	["Объясни предмет", "Скажи, что это за предмет или как им пользоваться.", SPEAK],
]

const MINI_LESSONS := [
	{
		"title": "Начало урока",
		"topic": "hello",
		"lesson": "Поприветствуй ученика и спроси, чем вы сегодня займётесь.",
		"prompts": [
			["Поздоровайся", "Скажи пару слов по-английски выбранному ученику."],
			["Начни разговор", "Спроси ученика, чем вы сегодня займётесь."],
		],
	},
	{
		"title": "Синяя коробка",
		"topic": "box",
		"lesson": "Попроси ученика перенести синюю коробку и задай вопрос о поручении.",
		"prompts": [
			["Дай поручение", "Попроси ученика перенести синюю коробку на учительский стол."],
			["Задай вопрос", "Спроси ученика, куда он поставил коробку или трудно ли было её нести."],
		],
	},
	{
		"title": "Кубик",
		"topic": "cube",
		"lesson": "Покажи ученику кубик и объясни, что можно повернуть.",
		"prompts": [
			["Покажи кубик", "Возьми его на E и зажми ПКМ. Скажи, что это за предмет."],
			["Объясни поворот", "Поверни грань на T и скажи, что сделал."],
		],
	},
	{
		"title": "Проветри класс",
		"topic": "window",
		"lesson": "Попроси открыть окно, спроси о воздухе или температуре и попроси закрыть окно.",
		"prompts": [
			["Впусти свежий воздух", "Попроси ученика открыть окно."],
			["Как в классе?", "Спроси, не холодно ли ученику. Можно спросить о воздухе или температуре."],
			["Пора закрыть окно", "Попроси ученика закрыть окно."],
		],
	},
	{
		"title": "Передай дальше",
		"topic": "relay",
		"lesson": "Попроси одного ученика передать синюю коробку другому. Узнай, у кого она, и попроси поставить её на твой стол.",
		"prompts": [
			["Из рук в руки", "Попроси одного ученика передать синюю коробку другому."],
			["У кого коробка?", "Спроси, у кого теперь синяя коробка. Выслушай ответ."],
			["На твой стол", "Попроси того, кто получил коробку, поставить её на твой стол."],
		],
	},
]

var course = preload("res://scripts/course.gd").new()
var _game
var _talk_mode := TalkMode.TEXT
var _step := Step.GREET
var _completed: Array[bool] = [false, false, false, false, false, false, false]
var _collapsed := false
var _question_actor := ""
var _box_poll := 0.0
var _lesson_index := 0
# Brackets change the preview; only completed tasks change the earned count.
var _mini_step := 0
var _mini_turns := 0
var _box_requests := {}
var _box_carrier := ""
var _cube_demonstrated := false
var _cube_explained := false
var _previous_cube_turn: Tween
var _window_actor := ""
var _window_blocked := false
var _relay: RELAY
var _practice_id := 0
var _practice_turns: Array[Dictionary] = []
var _recent_turns: Array[Dictionary] = []
var _awaiting_last_reply := false
var _word_offset := 0
var _words: Array[String] = []
var _exposed_words: Array[String] = []
var _words_used: Dictionary = {}
var _card: PanelContainer
var _badge: PanelContainer
var _heading: Label
var _title: Label
var _progress: Label
var _body: Label
var _controls: Label
var _word_report: Label
var _footer: Label
var _segments: Array[Panel] = []
var _bold: FontVariation


func setup(game: Node) -> void:
	_game = game
	_talk_mode = _current_talk_mode()
	course.setup(not game._test_mode, game.session._practice_pool)
	_game.ui.practice_dictionary_loaded.connect(import_course_words)
	name = "FirstLessonGuide"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	_practice_id = Time.get_ticks_usec()
	_build()
	_game.session.turn_recorded.connect(_turn_recorded)
	_game.session.pupil_action_finished.connect(_pupil_action_finished)
	_game.students.handed_over.connect(_handed_over)
	_game.interaction.event_happened.connect(_interaction_event)
	get_viewport().size_changed.connect(_resize)
	_resize()
	_render()


func mark_course_hint() -> void:
	if _game.session.in_demo():
		return
	course.note_hint()


func has_course_hint() -> bool:
	if _game.session.in_demo():
		return false
	return course.active() and course.used_hint


func exposed_practice_word(text: String) -> bool:
	if _game.session.in_demo():
		return _game.session.robot_demo.exposed_word(text)
	# In free practice V discloses the selected words for the whole scene. A
	# collapsed card cannot undo that exposure; course hints are tracked there.
	if course.active() or _exposed_words.is_empty():
		return false
	for word in _exposed_words:
		if COURSE_LEXICON.matches(text, word):
			return true
	return false


func course_cue() -> String:
	if _game.session.in_demo():
		return _game.session.robot_demo.cue()
	if not course.active() or course.finished():
		return ""
	return str(course.target().get("prompt", ""))


func continue_course() -> void:
	if not course.finished():
		_game.ui.notify("M — карта занятий. Сначала закончи текущее задание." if course.active() else "M — карта занятий.")
		return
	if course.is_review():
		if not start_course(-1) and course.profile.words.is_empty():
			_game.open_course_map()
	elif course.index + 1 < course.LESSONS.size():
		start_course(course.index + 1)
	else:
		_game.open_course_map()


func start_course(choice: int) -> bool:
	var reviewing := choice < 0
	if not _can_change_practice():
		return false
	if course.active() and not course.finished() and (course.is_review() if reviewing else course.index == choice):
		_reveal_card()
		return true
	if not (course.start_review() if reviewing else course.start_lesson(choice)):
		return false
	_lesson_index = 0
	_reset_practice()
	_course_refresh()
	return true


func import_course_words(path: String) -> void:
	var found: int = course.profile.import_csv(path)
	_game.ui.show_course_import(found)
	if found >= 0 and course.is_review() and not course.finished():
		course.leave()
		_step = Step.GREET
		_completed.fill(false)
		_reset_practice()
		_render()


func _course_refresh() -> void:
	_words = course.words()
	_game.session.set_practice_words(_words)
	_reveal_card()


func _course_change(advanced: bool) -> void:
	if advanced:
		_course_refresh()
		if course.profile.save_failed:
			_game.ui.notify("Не удалось сохранить прогресс карты.", 5.0)
	else:
		_render_course()


func _current_talk_mode() -> TalkMode:
	var ui = _game.ui
	if ui._options.ai and ui._recognition_ready:
		return TalkMode.VOICE
	# Only the isolated test runner has a local text interpreter.
	if _game._test_mode or (ui._options.ai and ui._connected):
		return TalkMode.TEXT
	return TalkMode.NO_CONNECTION if ui._options.ai else TalkMode.DISABLED


func _talk_controls(compact := false) -> String:
	match _talk_mode:
		TalkMode.VOICE:
			return "Пробел / Enter" if compact else SPEAK
		TalkMode.DISABLED:
			return "Esc → Настройки звука и ИИ. Включи ИИ для разговора."
		TalkMode.NO_CONNECTION:
			return "Для разговора нужна связь с ИИ."
		_:
			return "Enter — написать."


func _render_course() -> void:
	var task: Dictionary = course.target()
	var finished: bool = course.finished()
	var repeating: bool = course.is_review()
	_heading.text = "Повторение D24" if repeating else "Занятие %d из 12" % [course.index + 1]
	_progress.text = "%d / %d" % [course.step, course.count()]
	_title.text = "Слово засчитано" if repeating and finished else ("Занятие пройдено" if finished else str(task.label))
	_body.text = str(task.get("prompt", ""))
	_word_report.hide()
	_controls.show()
	_footer.text = "M  Карта     V  Слово     H  Подсказка\nG  Свернуть     L  Свободные сценки"
	var tip := _talk_controls()
	if finished:
		var result := "С подсказкой" if course.assisted else "Самостоятельно"
		if repeating:
			_body.text = result + " · " + str(course.repeat_task.word) + "\nВ другой раз ситуация изменится."
		elif course.profile.completed.size() == course.LESSONS.size():
			_body.text = result + ". Все 12 занятий пройдены. Потренируй слова в новых ситуациях."
		else:
			_body.text = result + ". Выбери следующее занятие или повтори слова."
		tip = "N  Дальше     M  Карта     B  Разбор"
		_footer.text = "G  Свернуть     L  Другие сценки"
	else:
		if repeating:
			_word_report.text = "Вспомни · " + str(course.repeat_task.ru)
			_word_report.show()
		if course.revealed:
			_word_report.text = "С подсказкой · " + _words[0]
			_word_report.show()
		var scene_action: Dictionary = task.get("scene_action", {})
		var scene_state := _course_scene_state(scene_action)
		if not scene_action.is_empty() and not course._spoken and scene_state.has("open") and bool(scene_state.open) == bool(scene_action.open):
			tip = "Окно уже открыто. Подойди и нажми E, чтобы закрыть его, затем попроси ученика открыть." if scene_action.object == "window" else "Дверь уже закрыта. Подойди и нажми E, чтобы открыть её, затем попроси ученика закрыть."
		elif task.get("delivery", false) and _box_on_teacher_desk():
			tip = "Коробка уже на столе. На E перенеси её на парту перед поручением."
		elif not course.message.is_empty():
			tip = course.message
		elif course.step > 0:
			tip = "✓ " + course.last_label + "  ·  " + _talk_controls(true)
	_controls.text = tip
	for i in _segments.size():
		var bar := _segments[i]
		bar.visible = i < course.count()
		if bar.visible:
			var tint := GREEN if i < course.step else (Color(0.82, 0.63, 0.34) if i == course.step else LINE)
			bar.add_theme_stylebox_override("panel", _rounded(tint, 2))
	_fit_card()


func toggle() -> void:
	_collapsed = not _collapsed
	_card.visible = not _collapsed
	_badge.visible = _collapsed


func previous_step() -> void:
	if course.active():
		_game.ui.notify("M — карта занятий. На карте шаги засчитываются по твоей фразе.")
		return
	if _lesson_index != 0:
		_mini_step = maxi(_mini_step - 1, 0)
		_render()
		return
	_open_step(maxi(_step - 1, Step.GREET))


func next_step() -> void:
	if course.active():
		_game.ui.notify("M — карта занятий. На карте шаги засчитываются по твоей фразе.")
		return
	if _lesson_index != 0:
		if _mini_step >= _mini_preview_limit():
			if not _practice_finished():
				_mini_step = _mini_turns
				_render()
				_game.ui.notify("Сначала выполни задание на карточке.")
			return
		_mini_step += 1
		_render()
		return
	_open_step(mini(_step + 1, Step.FREE))


func cycle_lesson() -> void:
	start_scene((_lesson_index + 1) % (MINI_LESSONS.size() + 1))


func start_scene(index: int) -> bool:
	if index < 0 or index > MINI_LESSONS.size() or not _can_change_practice():
		return false
	if index > 0 and index == _lesson_index and not course.active() and not _practice_finished():
		_mini_step = _mini_turns
		_reveal_card()
		return true
	course.leave()
	_lesson_index = index
	_step = Step.GREET
	_completed.fill(false)
	_question_actor = ""
	_word_offset = 0
	_reset_practice()
	_reveal_card()
	return true


func scene_progress() -> Dictionary:
	if course.active() or _lesson_index == 0:
		return {}
	return {"index": _lesson_index, "steps": _mini_turns, "completed": _practice_finished()}


func _can_change_practice() -> bool:
	if is_instance_valid(_game.robot_demo) and _game.robot_demo.assembly.busy():
		_game.ui.notify("Дождись установки детали.")
		return false
	if _game.voice.recording or _game.voice.busy or _game.voice.playing_speech() or _game.session.busy() or not _game.session._replies.is_empty() or not _game.session._plans.is_empty():
		_game.ui.notify("Дождись конца текущей реплики или действия.")
		return false
	if is_instance_valid(_game.coach) and is_instance_valid(_game.coach._request):
		_game.ui.notify("Дождись ответа помощника.")
		return false
	for actor: String in _game.students.actors:
		if _game.students.is_busy(actor):
			_game.ui.notify("Дождись, пока ученик закончит действие.")
			return false
	return true


func _reset_practice() -> void:
	_mini_step = 0
	_mini_turns = 0
	_box_requests.clear()
	_box_carrier = ""
	_cube_demonstrated = false
	_cube_explained = false
	_previous_cube_turn = null
	_window_actor = ""
	_window_blocked = false
	_relay = RELAY.new(_game) if _lesson_index != 0 and MINI_LESSONS[_lesson_index - 1].topic == "relay" else null
	_practice_id = Time.get_ticks_usec()
	_practice_turns.clear()
	_recent_turns.clear()
	_awaiting_last_reply = false
	_words.clear()
	_exposed_words.clear()
	_words_used.clear()
	_game.session.begin_practice()


func pick_words() -> void:
	if course.active():
		if course.finished():
			_game.open_course_map()
		elif _can_change_practice():
			course.reveal()
			_game.session.mark_hint_used()
			_reveal_card()
		return
	var replay := _lesson_index != 0 and _practice_finished()
	if not _can_change_practice():
		return
	var topic: String = "lesson" if _lesson_index == 0 else MINI_LESSONS[_lesson_index - 1]["topic"]
	var picked: Array = _game.session.practice_pair(topic, _word_offset).slice(0, 2)
	if picked.is_empty():
		_game.ui.notify("Для этой темы нет тренировочных слов.")
		return
	if replay:
		_reset_practice()
	elif picked == _words:
		_reveal_card()
		return
	_word_offset += 1
	_words.assign(picked)
	for word: String in _words:
		if word not in _exposed_words:
			_exposed_words.append(word)
	_words_used.clear()
	_game.session.set_practice_words(_words)
	_reveal_card()


func practice_context() -> Dictionary:
	if _game.session.in_demo():
		return _game.session.robot_demo.practice_context()
	var lesson: String = "Первый урок. Приветствие, ответ ученику, поручение с коробкой и объяснение про кубик."
	if course.active():
		lesson = course.description()
	elif _lesson_index != 0:
		lesson = MINI_LESSONS[_lesson_index - 1]["lesson"]
	return {
		"lesson": lesson, "prompt": _body.text, "words": _words.duplicate(),
		"turns": _practice_turns.duplicate(true), "recent_turns": _recent_turns.duplicate(true),
		"id": _practice_id, "run_id": _practice_id, "completed": _practice_finished(), "mini": _lesson_index != 0 or course.active(), "hidden_words": course.active() and not course.revealed,
	}


func _practice_finished() -> bool:
	if course.active():
		return course.finished()
	return _step == Step.FREE if _lesson_index == 0 else _mini_turns >= _mini_prompts().size()


func _mini_prompts() -> Array:
	return MINI_LESSONS[_lesson_index - 1]["prompts"]


func _mini_preview_limit() -> int:
	# The next instruction depends on who actually carried or received the box.
	if _box_scene() or _relay != null:
		return _mini_turns
	return _mini_prompts().size() if _practice_finished() else _mini_prompts().size() - 1


func _box_scene() -> bool:
	return _lesson_index != 0 and MINI_LESSONS[_lesson_index - 1].topic == "box"


func _cube_scene() -> bool:
	return _lesson_index != 0 and MINI_LESSONS[_lesson_index - 1].topic == "cube"


func _window_scene() -> bool:
	return _lesson_index != 0 and MINI_LESSONS[_lesson_index - 1].topic == "window"


func _handed_over(sender: String, target: String, item: String) -> void:
	if _relay == null or _game.session.in_demo() or _mini_turns != 0:
		return
	if _relay.handoff(sender, target, item):
		_complete_mini_step()


func _refresh_relay() -> void:
	if _mini_step != _mini_turns or _practice_finished():
		return
	var message := _relay.prompt(_mini_turns)
	if _body.text != message:
		_body.text = message
		_fit_card()


func _window_ready(opened: bool) -> bool:
	var state := _course_scene_state({"object": "window"})
	return state.get("open") == opened and not _game.world.opening_in_motion("window")


func _window_turn(actor: String, text: String) -> void:
	# Don't let an aside to the other pupil cancel a walk already in progress.
	if _game.session._plans.has(_window_actor):
		return
	_mini_step = _mini_turns
	_window_actor = ""
	_window_blocked = false
	if _window_ready(_mini_turns != 0):
		if _mini_turns == 1:
			if COURSE_LEXICON.is_question(text) and COURSE_LEXICON.matches(text,
				"cold / colder / warm / warmer / cool / cooler / hot / chilly / fresh / air / temperature / degrees / draft / draught / breeze / wind / windy / freezing / comfortable"):
				_window_actor = actor
		else:
			var verb := "open" if _mini_turns == 0 else "close"
			var intent := "open / let in / air out / ventilate" if _mini_turns == 0 else "close / shut"
			var pending: Dictionary = _game.session._clarifications.get(actor, {})
			var clarified := not pending.is_empty() and COURSE_LEXICON.matches(text, "window")
			if (COURSE_LEXICON.matches(text, intent) or clarified) and not course._negates_action(text, verb):
				_window_actor = actor
	_render()


func _window_reply(actor: String, text: String, mode: String) -> void:
	if actor != _window_actor or mode not in ["test", "cloud"] or _game.session._plans.has(actor):
		return
	_window_actor = ""
	# Do not count Q, a replay, a clarification or a request to repeat.
	if _mini_turns == 1 and _window_ready(true) and not text.ends_with("?") and not COURSE_LEXICON.matches(text, "repeat / say that again"):
		_complete_mini_step()
	else:
		_refresh_window()


func _window_action(actor: String, action: Dictionary, success: bool) -> void:
	if actor != _window_actor or _mini_turns == 1 or action.get("object") != "window":
		return
	var opening := _mini_turns == 0
	if action.get("verb") != ("open" if opening else "close"):
		return
	_window_actor = ""
	_window_blocked = not success
	if success and action.get("changed", false) and _window_ready(opening):
		_complete_mini_step()
	else:
		_refresh_window()


func _refresh_window() -> void:
	if _mini_step != _mini_turns or _practice_finished():
		return
	var message: String = _mini_prompts()[_mini_turns][1]
	if _game.world.opening_in_motion("window"):
		message = "Дождись, пока створка остановится."
	elif not _window_ready(_mini_turns != 0):
		message = "Окно уже открыто. Закрой его клавишей E, затем дай поручение." if _mini_turns == 0 else "Окно закрыто. Подойди и открой его клавишей E, чтобы продолжить."
	elif not _window_actor.is_empty():
		if _mini_turns == 1:
			message = "Дождись ответа ученика."
		elif _game.session._plans.has(_window_actor):
			message = "Ученик идёт к окну. Дождись результата."
	elif not _game.session._clarifications.get(_game.session.active_student, {}).is_empty():
		message = "Уточни, что речь об окне."
	elif _window_blocked:
		message = "Ученик не справился. Если у окна стоит другой ученик, попроси его. Tab — сменить ученика."
	if _body.text != message:
		_body.text = message
		_fit_card()


func _complete_mini_step() -> void:
	_mini_turns += 1
	_mini_step = _mini_turns
	_render()


func _cube_turn_recorded(text: String) -> void:
	if _game.world.held_by("teacher") == "cube" or _cube_demonstrated:
		# Accept short descriptions and inflected forms without prescribing a sentence.
		var topic := "cube / rubik / puzzle / toy / block / square / shape / color / colour / colorful / colourful / face / side / red / green / blue / white / yellow / orange"
		if _mini_turns == 1:
			topic = "turn / twist / rotate / spin / spun / move / flip / top / upper / layer / row / face / side / left / right / around / round"
		if COURSE_LEXICON.matches(text, topic):
			_cube_explained = true
	_update_cube_task()


func _cube_interaction(event: Dictionary) -> void:
	if event.get("actor") != "teacher" or event.get("object") != "cube" or not event.get("ok", false):
		return
	if _game.world.held_by("teacher") == "cube":
		if _mini_turns == 0 and event.get("verb") == "show" and _game.interaction.showing:
			_cube_demonstrated = true
		elif _mini_turns == 1 and event.get("verb") == "turn":
			# The interaction emits turn only after the animated layer has settled.
			var motion: Tween = _game.interaction._cube_turn
			if motion != null and motion != _previous_cube_turn and not motion.is_running():
				_cube_demonstrated = true
	_update_cube_task()


func _update_cube_task() -> void:
	if _cube_demonstrated and _cube_explained:
		# A turn already underway when the second task opens belongs to the first.
		_previous_cube_turn = _game.interaction._cube_turn if _mini_turns == 0 else null
		_cube_demonstrated = false
		_cube_explained = false
		_complete_mini_step()
	else:
		_mini_step = _mini_turns
		_render()


func _refresh_mini_cube() -> void:
	if _mini_step != _mini_turns or _practice_finished():
		return
	var message: String
	var held: String = _game.world.held_by("teacher")
	var holder: String = _game.world.items.get("cube", {}).get("holder", "")
	if _cube_demonstrated:
		message = "Назови предмет по-английски или опиши его." if _mini_turns == 0 else "Скажи по-английски, что ты повернул."
	elif not held.is_empty() and held != "cube":
		message = "Освободи руки. Положи предмет на парту (E), затем возьми кубик."
	elif holder in ["leo", "max"]:
		message = "Кубик у %s. Попроси его передать кубик тебе." % ("Лео" if holder == "leo" else "Макса")
	elif held != "cube":
		message = "Подойди к кубику, наведи на него прицел и нажми E."
	elif _mini_turns == 0:
		message = "Кубик у тебя. Зажми ПКМ, чтобы показать его ученикам."
	elif _game.interaction._cube_turn != null and _game.interaction._cube_turn.is_running():
		message = "Дождись окончания поворота."
	else:
		message = "Нажми T, чтобы повернуть верхнюю грань кубика."
	if _body.text != message:
		_body.text = message
		_fit_card()


func _box_turn(actor: String, text: String) -> void:
	if _mini_turns == 0:
		# The pupil's actual placement determines whether this was a request.
		# It can be a short answer ("The blue one.") to an earlier question.
		if not _box_on_teacher_desk():
			_box_requests[actor] = true
		return
	if _mini_turns != 1:
		return
	_mini_step = 1
	if actor != _box_carrier:
		_game.ui.notify("Обратись к тому, кто перенёс коробку. Tab — сменить ученика.")
	elif not COURSE_LEXICON.is_question(text) or not _about_delivery(text):
		_game.ui.notify("Задай вопрос о коробке или о том, как прошло поручение.")
	else:
		_complete_mini_step()
		return
	_render()


func _about_delivery(text: String) -> bool:
	# Keep short and elliptical A2 questions, including "Where?" and "Too heavy?".
	var words := COURSE_LEXICON.normalized_term(text).split(" ", false)
	if "where" in words and (words.size() <= 2 or "it" in words):
		return true
	if "how" in words and "it" in words and words.size() <= 5:
		return true
	return COURSE_LEXICON.matches(text,
		"box / blue / desk / table / here / there / put / place / carry / move / take / bring / deliver / heavy / light / hard / easy / difficult / help / okay / ok / done / finish / tired")


func _refresh_mini_box() -> void:
	if _mini_turns != 0:
		return
	var message: String = _mini_prompts()[0][1]
	var holder: String = _game.world.items.get("blue_box", {}).get("holder", "")
	if _box_on_teacher_desk():
		message = "Коробка уже на столе. Возьми её (E) и поставь на свободную парту (E)."
	elif holder == "teacher":
		message = "Поставь синюю коробку на свободную парту клавишей E. Потом дай поручение."
	elif not holder.is_empty():
		if _game.students.is_busy(holder):
			message = "Ученик несёт синюю коробку. Дождись, пока он поставит её на стол."
		else:
			message = "Коробка у %s. Попроси его поставить её на учительский стол." % ("Лео" if holder == "leo" else "Макса")
	else:
		var active: String = _game.session.active_student
		if not _game.session._clarifications.get(active, {}).is_empty():
			message = "Уточни, какую коробку взять и куда её поставить."
		for actor: String in _box_requests:
			for action: Dictionary in _game.session._plans.get(actor, {}).get("actions", []):
				if action.get("object") == "blue_box":
					message = "Ученик идёт за синей коробкой. Дождись результата."
	if _body.text != message:
		_body.text = message
		_fit_card()


func _reveal_card() -> void:
	if _collapsed:
		toggle()
	_render()


func _process(delta: float) -> void:
	if _game == null:
		return
	if _game.session.in_demo():
		visible = false
		return
	visible = not (get_tree().paused or _game.slides.enlarged or _game.ui.is_menu() or _game.ui.is_editing() or _game._import_dialog)
	var mode := _current_talk_mode()
	if mode != _talk_mode:
		_talk_mode = mode
		_render()
	if course.active():
		if not course.finished() and not course.target().get("scene_action", {}).is_empty():
			_box_poll -= delta
			if _box_poll <= 0.0:
				_box_poll = 0.2
				_render_course()
		return
	if _lesson_index != 0:
		if (_box_scene() and _mini_turns == 0) or ((_cube_scene() or _window_scene() or _relay != null) and not _practice_finished()):
			_box_poll -= delta
			if _box_poll <= 0.0:
				_box_poll = 0.2
				if _relay != null:
					_refresh_relay()
				elif _window_scene():
					_refresh_window()
				elif _cube_scene():
					_refresh_mini_cube()
				else:
					_refresh_mini_box()
		return
	match _step:
		Step.PRESENT:
			if not _completed[Step.PRESENT] and _game.slides.picture() != null:
				_complete_step()
		Step.BOX:
			_box_poll -= delta
			if _box_poll <= 0.0:
				_box_poll = 0.2
				_refresh_instruction()
		Step.ASK, Step.CUBE, Step.EXPLAIN:
			_refresh_instruction()


func _turn_recorded(row: Dictionary) -> void:
	if _game.session.in_demo():
		return
	var text := str(row.get("text", "")).strip_edges()
	if text.is_empty():
		return
	var role := str(row.get("role", ""))
	var actor := str(row.get("actor", ""))
	var accepted_teacher: bool = role == "teacher" and row.get("input") in ["text", "voice"] and row.get("mode") in ["independent", "with_hint"] and not row.get("uncertain", false)
	if accepted_teacher or role == "student":
		_add_turn(_recent_turns, row)
	var finished := _practice_finished()
	if accepted_teacher:
		_awaiting_last_reply = not finished
		if not finished:
			_add_turn(_practice_turns, row)
		if not course.active() and (not finished or _lesson_index == 0):
			_count_words(text)
	elif role == "student" and (not finished or _awaiting_last_reply):
		_add_turn(_practice_turns, row)
		_awaiting_last_reply = false
	if course.active():
		if accepted_teacher and not finished:
			_course_change(course.submit(row, _course_scene_state(course.target().get("scene_action", {}))))
		elif role == "student" and not finished:
			course.note_scene_clarification(actor, text)
		return
	if _lesson_index != 0:
		if _relay != null and not finished:
			if accepted_teacher:
				_mini_step = _mini_turns
				_relay.teacher(_mini_turns, actor, text, _mini_turns == 2 and _box_on_teacher_desk())
				_render()
			elif role == "student":
				if _relay.reply(actor, text, str(row.get("mode", ""))):
					_complete_mini_step()
				else:
					_refresh_relay()
		elif _window_scene() and not finished:
			if accepted_teacher:
				_window_turn(actor, text)
			elif role == "student":
				_window_reply(actor, text, str(row.get("mode", "")))
		elif _box_scene() and not finished:
			if accepted_teacher:
				_box_turn(actor, text)
			elif role == "student" and not _game.session._plans.has(actor):
				# A clarification is a reply, not a delivery. A new turn can
				# resolve it without repeating the original command.
				_box_requests.erase(actor)
				_refresh_mini_box()
		elif accepted_teacher and not finished:
			if _cube_scene():
				_cube_turn_recorded(text)
			else:
				_complete_mini_step()
		return
	if _step == Step.ASK and role == "student" and row.get("mode") == "question":
		# Both ordinary Q and slide Q use the same history mode. The slide
		# analysis updates the current page (or its marked detail) before
		# recording the reply. A queued general question must not earn credit.
		if _completed[Step.ASK] or _game.slides.picture() == null:
			return
		var question: String = _game.slides.context().question
		var first := text.replace("\r", " ").replace("\n", " ").get_slice("?", 0).strip_edges()
		if first.trim_suffix(".") != question.trim_suffix("?").strip_edges().trim_suffix("."):
			return
		_question_actor = actor
		_complete_step()
	elif accepted_teacher:
		match _step:
			Step.GREET, Step.EXPLAIN:
				_complete_step()
			Step.ANSWER:
				if _question_actor.is_empty() or actor == _question_actor:
					_complete_step()


func _add_turn(turns: Array[Dictionary], row: Dictionary) -> void:
	turns.push_back(row.duplicate(true))
	if turns.size() > 12:
		turns.pop_front()


func _count_words(text: String) -> void:
	if _words.is_empty():
		return
	# Count the same word forms that exposed_practice_word marks as assisted.
	for word in _words:
		if COURSE_LEXICON.matches(text, word):
			_words_used[word] = true
	_render_words()


func _pupil_action_finished(actor: String, action: Dictionary, success: bool) -> void:
	if _game.session.in_demo():
		return
	if course.active():
		if course.target().get("delivery", false):
			_course_change(course.delivery(actor, action, success, _box_on_teacher_desk()))
		elif not course.target().get("scene_action", {}).is_empty():
			var required: Dictionary = course.target().scene_action
			# The session emits this signal after the physical movement has settled.
			# Opening an already open window counts as a no-op, not a second action.
			var performed := success and bool(action.get("changed", false))
			_course_change(course.scene_action_result(actor, action, performed, _course_scene_state(required)))
		return
	if _relay != null and not _practice_finished():
		if _relay.action_finished(actor, action, success) and _mini_turns == 2 and _box_on_teacher_desk():
			_complete_mini_step()
		else:
			_refresh_relay()
		return
	if _window_scene() and not _practice_finished():
		_window_action(actor, action, success)
		return
	if not success or not _game.students.actors.has(actor):
		_box_requests.erase(actor)
		return
	if action.get("verb") == "place" and action.get("object") == "blue_box" and action.get("target") == "teacher_desk" and _box_on_teacher_desk():
		if _box_scene() and _mini_turns == 0 and _box_requests.has(actor):
			_box_carrier = actor
			_box_requests.clear()
			_complete_mini_step()
		elif _lesson_index == 0 and _step == Step.BOX:
			_complete_step()


func _interaction_event(event: Dictionary) -> void:
	if _game.session.in_demo():
		return
	if course.active():
		if event.get("object") in ["cube", "blue_box"] and not course.finished():
			_course_change(course.interaction(event))
		return
	if _relay != null and event.get("object") == "blue_box" and event.get("ok", false) and event.get("verb") in ["take", "place", "give"]:
		_relay.clear_pending()
		_refresh_relay()
		return
	if _window_scene() and event.get("object") == "window" and event.get("verb") == "toggle" and event.get("ok", false):
		_window_actor = ""
		_refresh_window()
		return
	if _box_scene() and event.get("object") == "blue_box" and event.get("ok", false) and event.get("verb") in ["take", "place", "give"]:
		_box_requests.clear()
		_refresh_mini_box()
	if _cube_scene() and not _practice_finished():
		_cube_interaction(event)
		return
	if _lesson_index == 0 and _step == Step.CUBE and event.get("actor") == "teacher" and event.get("verb") == "show" and event.get("object") == "cube" and event.get("ok", false):
		if _game.world.held_by("teacher") == "cube":
			_complete_step()


func _open_step(index: int) -> void:
	_step = index as Step
	_render()


func _complete_step() -> void:
	if _completed[_step]:
		return
	_completed[_step] = true
	_open_step(_step + 1)


func _box_on_teacher_desk() -> bool:
	for item: Dictionary in _game.world.describe_items():
		if item["id"] == "blue_box":
			return item["holder"] == "" and item["surface"] == "teacher_desk"
	return false


func _course_scene_state(required_action: Dictionary) -> Dictionary:
	if required_action.is_empty():
		return {}
	for target: Dictionary in _game.world.describe_targets():
		if target.get("id") == required_action.get("object") and target.has("open"):
			return {"id": target.id, "open": bool(target.open)}
	return {}


func _build() -> void:
	_bold = FontVariation.new()
	_bold.base_font = ThemeDB.fallback_font
	_bold.variation_embolden = 0.38

	_card = _paper_panel()
	_card.name = "FirstLessonCard"
	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 6)
	_card.add_child(rows)

	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(header)
	_heading = _label("Первый урок", 14, GREEN, true)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_heading)
	_progress = _label("", 13, MUTED)
	header.add_child(_progress)

	var track := HBoxContainer.new()
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_constant_override("separation", 4)
	rows.add_child(track)
	for index in STEPS.size():
		var segment := Panel.new()
		segment.mouse_filter = Control.MOUSE_FILTER_IGNORE
		segment.custom_minimum_size.y = 4
		segment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		track.add_child(segment)
		_segments.push_back(segment)

	_title = _label("", 19, INK, true)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_title)
	_body = _label("", 15, INK)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_body)
	_controls = _label("", 13, GREEN)
	_controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_controls)

	_word_report = _label("", 13, GREEN, true)
	_word_report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_word_report)

	var divider := ColorRect.new()
	divider.color = LINE
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.custom_minimum_size.y = 1
	rows.add_child(divider)
	_footer = _label("", 12, MUTED)
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_footer)
	_card.minimum_size_changed.connect(_fit_card)

	_badge = _paper_panel()
	_badge.name = "FirstLessonBadge"
	_badge.add_child(_label("G  Урок    M  Карта", 13, GREEN, true))
	_badge.hide()


func _paper_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := _rounded(PAPER, 9)
	style.set_border_width_all(1)
	style.border_color = Color(0.74, 0.79, 0.69, 0.94)
	style.content_margin_left = 11
	style.content_margin_right = 11
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	style.shadow_color = Color(0.12, 0.18, 0.15, 0.18)
	style.shadow_size = 3
	style.shadow_offset = Vector2(0, 2)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	return panel


func _rounded(tint: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(radius)
	return style


func _label(text: String, font_size: int, tint: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	if bold:
		label.add_theme_font_override("font", _bold)
	return label


func _resize() -> void:
	var viewport_width := get_viewport_rect().size.x
	var top_left := Vector2(16, 82)
	_card.position = top_left
	_badge.position = top_left
	_card.custom_minimum_size.x = clampf(viewport_width * 0.27, 216.0, 264.0)
	_fit_card()


func _fit_card() -> void:
	_card.set_deferred("size", Vector2(_card.custom_minimum_size.x, 0))


func _render() -> void:
	if course.active():
		_render_course()
		return
	if _lesson_index != 0:
		_render_mini_lesson()
		return
	var finished := _practice_finished()
	_heading.text = "Первый урок"
	_progress.text = "%d из %d" % [_completed.count(true), STEPS.size()] if finished else "%d / %d" % [_step + 1, STEPS.size()]
	_title.text = "Свободный урок" if finished else STEPS[_step][0]
	for index in _segments.size():
		_segments[index].show()
		var tint := GREEN if _completed[index] else LINE
		if index == _step and not _completed[index]:
			tint = Color(0.62, 0.74, 0.62)
		_segments[index].add_theme_stylebox_override("panel", _rounded(tint, 2))
	_render_footer()
	_render_words()
	_refresh_instruction()


func _render_mini_lesson() -> void:
	var prompts := _mini_prompts()
	var finished := _mini_step >= prompts.size()
	_heading.text = MINI_LESSONS[_lesson_index - 1]["title"]
	var unit := "Шаги" if _box_scene() or _cube_scene() or _window_scene() or _relay != null else "Реплики"
	_progress.text = "%s %d / %d" % [unit, _mini_turns, prompts.size()]
	_title.text = "Сценка окончена" if finished else prompts[_mini_step][0]
	_body.text = "Попробуй спросить ученика о другом предмете." if finished else prompts[_mini_step][1]
	_controls.text = "B — разобрать реплики." if finished else _talk_controls()
	if _mini_step < _mini_turns:
		_controls.text = "✓ Выполнено.  ] — дальше."
	elif _mini_step > _mini_turns:
		_controls.text = "Просмотр.  [ — к текущему шагу."
	elif _relay != null:
		if finished:
			_body.text = "Оба ученика справились. Синяя коробка на твоём столе."
		else:
			_controls.text = "Tab — сменить ученика.\n" + _talk_controls()
			_refresh_relay()
	elif _box_scene():
		if _mini_turns == 1:
			var pupil := "Лео" if _box_carrier == "leo" else "Макса"
			_body.text = "Спроси %s, куда он поставил коробку или трудно ли было её нести." % pupil
		else:
			_refresh_mini_box()
	elif _cube_scene():
		_refresh_mini_cube()
	elif _window_scene():
		if finished:
			_body.text = "Класс проветрен. Окно снова закрыто."
		else:
			_refresh_window()
	_controls.show()
	for index in _segments.size():
		_segments[index].visible = index < prompts.size()
		if index >= prompts.size():
			continue
		var tint := GREEN if index < _mini_turns else LINE
		if index == _mini_step and index >= _mini_turns:
			tint = Color(0.62, 0.74, 0.62)
		_segments[index].add_theme_stylebox_override("panel", _rounded(tint, 2))
	_render_footer()
	_render_words()
	_fit_card()


func _render_words() -> void:
	_word_report.visible = not _words.is_empty()
	if _word_report.visible:
		_word_report.text = "Слова %d / %d   ·   %s" % [_words_used.size(), _words.size(), "  ·  ".join(_words)]


func _render_footer() -> void:
	var navigation := "G  Свернуть    [  Назад    ]  Дальше"
	if _lesson_index != 0 and not _practice_finished() and _mini_step >= _mini_preview_limit():
		navigation = "G  Свернуть" if _mini_step == 0 else "G  Свернуть    [  Назад"
	if _practice_finished() and (_lesson_index == 0 or _mini_step >= _mini_prompts().size()):
		navigation = "G  Свернуть    [  К шагам"
	var words_key := "V  Слова" if _words.is_empty() else "V  Сменить слова"
	if _lesson_index != 0 and _practice_finished():
		words_key = "V  Ещё раз со словами"
	_footer.text = navigation + "\nM  Карта    L  Сценки    " + words_key + "\nZ  Полигон робота"


func _refresh_instruction() -> void:
	var text := ""
	var keys := ""
	if _step == Step.FREE:
		text = "Спроси ученика о другом предмете или дай ему новое поручение."
		if not _words.is_empty():
			text = "Употреби эти слова в новом вопросе или поручении."
		keys = "B — разобрать реплики."
	else:
		text = STEPS[_step][1]
		keys = STEPS[_step][2]
		if keys == SPEAK:
			keys = _talk_controls()
	match _step:
		Step.ASK:
			if _game.slides.picture() == null:
				text = "Показ выключен. Включи слайды снова, чтобы ученик задал вопрос по картинке."
				keys = "P — включить презентацию."
		Step.ANSWER:
			keys = _talk_controls(true) + "\n" + keys
			match _question_actor:
				"leo": text = "Ответь Лео одной фразой по-английски."
				"max": text = "Ответь Максу одной фразой по-английски."
		Step.BOX:
			var holder: String = _game.world.items.get("blue_box", {}).get("holder", "")
			if holder == "teacher":
				text = "Положи коробку на свободное место клавишей E и дай поручение."
			elif not holder.is_empty():
				if _game.students.is_busy(holder):
					text = "Коробка у ученика. Дождись результата."
					keys = ""
				else:
					text = "Коробка у ученика. Попроси его поставить её на учительский стол."
			elif _box_on_teacher_desk() and not _completed[Step.BOX]:
				text = "Коробка уже на столе. Переставь её для поручения или нажми ]."
		Step.CUBE:
			if _game.world.held_by("teacher") == "cube":
				text = "Кубик у тебя. Повернись к ученикам."
				keys = "Зажми ПКМ, чтобы показать."
		Step.EXPLAIN:
			if _game.world.held_by("teacher") == "cube":
				text = "Скажи, что это за кубик или как с ним играть."
	if _body.text != text or _controls.text != keys:
		_body.text = text
		_controls.text = keys
		_controls.visible = not keys.is_empty()
		_fit_card()
