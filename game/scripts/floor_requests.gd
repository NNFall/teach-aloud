extends RefCounted

## Consent to speak is always the teacher's. An offer animates the pupil,
## but sends no audio, text or slide until the teacher presses Q.
const ASK_AFTER := 5.0
const WAIT := 9.0

var _game: Node
var _source := ""
var _seen := {}
var _quiet := 0.0
var _waiting := 0.0
var _observed := false
var actor := ""


func setup(game: Node) -> void:
	_game = game


func _target() -> String:
	if not _game._options.questions or _game.robot_demo.active:
		return ""
	if _game.robot_demo.projecting:
		var run = _game.robot_demo.run
		if run.state == "finished":
			return "rover-%s-%s" % [run.route, run.fast]
		return ""
	if _game.slides.active:
		return "slide-%s-%s" % [_game.slides.deck_revision, _game.slides.context().index]
	return ""


func dismiss(used: bool = false) -> void:
	if used:
		_seen[_source] = true
	if not actor.is_empty():
		_game.ui.set_volunteer("")
		_game.students.set_hand(actor, false)
		actor = ""
	_waiting = 0.0
	_quiet = 0.0


func tick(delta: float) -> void:
	var source := _target()
	if source != _source:
		dismiss()
		_source = source
		_observed = false
	if _source == "" or (_seen.has(_source) and actor == ""):
		return
	var session = _game.session
	var person: String = session.active_student
	var blocked: bool = not _game._in_focus or _game._import_dialog or _game.ui.is_editing() \
		or _game.ui.is_menu() or _game.course_map.visible or _game.voice.recording \
		or _game.voice.playing_speech() or session.busy() or not session._plans.is_empty() \
		or not session._clarifications.is_empty() or _game.world.held_by("teacher") != "" \
		or not _game.students.actors[person].is_seated() or _game.world.held_by(person) != "" \
		or (not _game._test_mode and (not session.using_ai() or not _game.voice.connected))
	if blocked or (actor != "" and actor != person):
		dismiss()
		return
	if actor != "":
		_waiting -= delta
		if _waiting <= 0.0:
			dismiss()
		return
	if not _observed:
		_game.students.observe(_game.world.target_position("board"))
		_observed = true
	_quiet += delta
	if _quiet < ASK_AFTER:
		return
	actor = person
	_seen[_source] = true
	_waiting = WAIT
	_game.students.set_hand(actor, true)
	_game.students.actors[actor].raise_hand(WAIT)
	_game.ui.set_volunteer(actor)
