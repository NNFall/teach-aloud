extends RefCounted

# A relay belongs to one run of the free practice. Never move a prop, switch
# the addressee or manufacture a pupil's answer on the teacher's behalf.
const LEXICON = preload("res://scripts/course_lexicon.gd")
const PUPILS := ["leo", "max"]
const BOX := "blue_box"
const BLUE := "(?:(?:the|a|this|that) )?blue (?:parts )?(?:box|one)"
const REFERENCE := "(?:it|" + BLUE + "|(?:the|this|that) (?:parts )?box|this one|that one)"

var _game
var _receiver := ""
var _requests := {}
var _asked := ""
var _question := ""


func _init(game: Node) -> void:
	_game = game


func _holder() -> String:
	return _game.world.items[BOX].holder


func clear_pending() -> void:
	_requests.clear()
	_asked = ""
	_question = ""


func teacher(step: int, actor: String, text: String, already_delivered := false) -> void:
	if actor not in PUPILS or _game.session._plans.has(actor):
		return
	_requests.erase(actor)
	_asked = ""
	_question = ""
	var phrase := LEXICON.normalized_term(text)
	if step == 1:
		if _holder() == _receiver and LEXICON.is_question(text):
			_question = _question_kind(actor, phrase)
			if not _question.is_empty():
				_asked = actor
		return

	# A short answer to "Which one?" is part of the original request.
	if LEXICON.matches(phrase, "not / never / cannot / red"):
		return
	var clarified: bool = not _game.session._clarifications.get(actor, {}).is_empty()
	if step == 0 and _holder() in ["", actor]:
		if LEXICON.matches(phrase, "give me / pass me / hand me / bring me / to me / to the teacher / to my desk"):
			return
		if clarified or LEXICON.matches(phrase, "pass / give / hand / carry / bring / take / deliver / share"):
			_requests[actor] = "give"
	elif step == 2 and actor == _receiver and not already_delivered and _holder() in ["", _receiver]:
		# The same pupil can take it off a wrong desk and deliver it in one plan.
		if clarified or LEXICON.matches(phrase, "put / place / leave / bring / move / set / take / carry / return / deliver / drop / desk / table"):
			_requests[actor] = "place"


func handoff(sender: String, target: String, item: String) -> bool:
	if item != BOX or target not in PUPILS or sender == target or _holder() != target or _requests.get(sender) != "give":
		return false
	# This runs at hand contact, before the sender finishes stepping away.
	for action: Dictionary in _game.session._plans.get(sender, {}).get("actions", []):
		if action.verb == "give" and action.object == BOX and action.target == target:
			_receiver = target
			clear_pending()
			return true
	return false


func action_finished(actor: String, action: Dictionary, success: bool) -> bool:
	if _game.session._plans.has(actor):
		return false
	if not success:
		_requests.erase(actor)
		return false
	if action.get("object") != BOX or action.get("verb") not in ["give", "place"]:
		return false
	var requested: bool = _requests.get(actor) == "place"
	_requests.erase(actor)
	return requested and actor == _receiver and action.verb == "place" and action.get("target") == "teacher_desk"


func reply(actor: String, text: String, mode: String) -> bool:
	if mode not in ["test", "cloud"] or _game.session._plans.has(actor):
		return false
	_requests.erase(actor)
	if actor != _asked:
		return false
	_asked = ""
	if _holder() != _receiver or "?" in text:
		return false
	return _confirms(actor, LEXICON.normalized_term(text))


func _question_kind(actor: String, phrase: String) -> String:
	phrase = phrase.trim_prefix(actor + " ").trim_suffix(" right now").trim_suffix(" now").trim_suffix(" at the moment")
	if actor == _receiver and phrase in ["what are you holding", "what do you have", "what have you got", "what is in your hands"]:
		return "object"
	var ref := RegEx.create_from_string(" " + REFERENCE + "$").search(phrase)
	if ref == null:
		return ""
	var question := phrase.left(ref.get_start()).trim_suffix(" now")
	# The shared lexicon expands "who's" to "who is", even in "who's got".
	if LEXICON.matches(question, "who has / who holds / who is holding / who is carrying / who is got / who got / where is / which of you has"):
		return "holder"
	if question in ["do you have", "have you got", "are you holding", "have you received"]:
		return "confirm" if actor == _receiver else "holder"
	for pupil in PUPILS:
		if question in ["does %s have" % pupil, "has %s got" % pupil, "is %s holding" % pupil]:
			return "confirm" if pupil == _receiver else "holder"
	return ""


func _confirms(actor: String, phrase: String) -> bool:
	# A reply must identify the actual recipient, not merely mention a box.
	phrase = phrase.trim_suffix(" right now").trim_suffix(" now")
	if _question == "object":
		return RegEx.create_from_string("^(?:(?:i have|i've got|i am holding|i am carrying|it is) )?" + BLUE + "$").search(phrase) != null
	if _question == "confirm" and phrase in ["yes", "yes i do", "yes i am", "yes he does", "yes he is", "yes i have"]:
		return true
	phrase = RegEx.create_from_string("\\b" + REFERENCE + "\\b").sub(phrase.trim_prefix("yes "), "it")
	if actor == _receiver and phrase in ["me", "i do", "i am", "i have it", "i have got it", "i am holding it",
			"i am carrying it", "i got it", "i've got it", "it is with me", "it is in my hands"]:
		return true
	return phrase.trim_prefix("no ") in [_receiver, _receiver + " has it", _receiver + " has got it", _receiver + " is holding it",
		_receiver + " does", "it is with " + _receiver, "i gave it to " + _receiver, "i passed it to " + _receiver]


func prompt(step: int) -> String:
	var holder := _holder()
	var active: String = _game.session.active_student
	if not _asked.is_empty():
		return "Дождись ответа ученика."
	if step == 1 and _game.students.is_busy(_receiver):
		return "Дождись, пока ребята закончат передачу."
	for actor: String in _requests:
		if _game.session._plans.has(actor):
			return "Дождись, пока ребята передадут коробку." if step == 0 else "Дождись, пока коробка окажется на столе."
	if not _game.session._clarifications.get(active, {}).is_empty():
		if step == 0:
			return "Уточни, какую коробку передать и кому."
		return "Уточни, что речь о синей коробке." if step == 1 else "Уточни, какую коробку поставить и куда."
	if step == 0:
		for actor: String in PUPILS:
			if _game.world.held_by(actor) not in ["", BOX]:
				return "У %s заняты руки. Попроси его поставить предмет на парту." % _name(actor)
		if holder == "teacher":
			return "Синяя коробка у тебя. Подойди к ученику и нажми E, чтобы передать её."
		var sender := active if holder.is_empty() else holder
		return "Попроси %s передать синюю коробку %s." % [_name(sender), _to("max" if sender == "leo" else "leo")]
	if holder != _receiver:
		if holder == "teacher":
			return "Передай синюю коробку %s клавишей E." % _to(_receiver)
		if holder in PUPILS:
			return "Попроси %s вернуть коробку %s." % [_name(holder), _to(_receiver)]
		return "Попроси %s снова взять синюю коробку." % _name(_receiver)
	if step == 1:
		return "Спроси, у кого теперь синяя коробка. Выслушай ответ."
	return "Попроси %s поставить синюю коробку на твой стол." % _name(_receiver)


func _name(actor: String) -> String:
	return "Лео" if actor == "leo" else "Макса"


func _to(actor: String) -> String:
	return "Лео" if actor == "leo" else "Максу"
