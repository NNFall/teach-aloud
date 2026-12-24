extends SceneTree

# Fixed utterances exercise the intended route independently of its target data.
# No CSV, network, running game, or default user profile is used by this test.
const Course = preload("res://scripts/course.gd")
const Review = preload("res://scripts/course_review.gd")
const ROUTE_CASES := [
	["hello", ["Hello, Leo!"]],
	["window", ["Window"]],
	["door", ["Door"]],
	["air", ["Please open the window."]],
	["blue", ["A blue box."]],
	["battery", ["A small battery."]],
	["plan", ["Hi, Leo!", "What will we do today?"]],
	["quiet", ["Please close the door.", "Is the door closed?"]],
	["printer", ["We need a printer.", "Where is the printer?"]],
	["delivery", ["I need a blue box.", "Please bring the blue box to my desk.", "The box is on the desk."]],
	["puzzle", ["This is a cube.", "I turn the cube.", "Please try it."]],
	["teacher", ["Today we build a robot.", "First check the battery.", "Any questions?"]],
]

var failures := 0
var checks := 0
var fixture_dir := ""
var fixtures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		print("FAIL ", label)


func fixture_path(name: String) -> String:
	var result := fixture_dir.path_join(name)
	fixtures.append(result)
	return result


func new_course(name: String, terms: Array = []):
	var course = Course.new()
	# Course.setup() uses default paths, so explicitly isolate its review profile.
	course.profile.setup(true, terms, fixture_path(name + "-progress.json"), fixture_path(name + "-vocab.json"))
	return course


func new_review(name: String, terms: Array = []):
	var review = Review.new()
	review.setup(true, terms, fixture_path(name + "-progress.json"), fixture_path(name + "-vocab.json"))
	return review


func teacher(text: String, mode := "independent", input := "text") -> Dictionary:
	return {"role": "teacher", "actor": "leo", "input": input, "mode": mode, "text": text}


func check_invalid_turns(course) -> void:
	var invalid := [
		{},
		{"role": "teacher"},
		{"role": "student", "actor": "leo", "input": "text", "mode": "independent", "text": "Hello"},
		{"role": "recognition", "actor": "leo", "input": "voice", "mode": "uncertain", "text": "Hello"},
		{"role": "teacher", "actor": "leo", "input": "replay", "mode": "independent", "text": "Hello"},
		{"role": "teacher", "actor": "leo", "input": "voice", "mode": "uncertain", "text": "Hello"},
		{"role": "teacher", "actor": "leo", "input": "voice", "mode": "with_hint", "text": "Hello", "uncertain": true},
		teacher(""), teacher("  \t\n  "), teacher("Door"),
	]
	var before_attempts: int = course.profile.attempts
	for i in invalid.size():
		check(not course.submit(invalid[i]), "reject invalid or unrelated turn %d" % i)
		check(course.step == 0 and course.profile.attempts == before_attempts, "invalid turn %d does not advance or record" % i)
	check(not course.used_hint, "an uncertain recognition is not counted as a hint")
	check(course.profile.records.is_empty() and course.profile.completed.is_empty(), "rejected turns leave progress empty")


func route_turn(course, lesson: String, number: int, text: String, mode: String) -> void:
	var before_step: int = course.step
	var before_attempts: int = course.profile.attempts
	var row := teacher(text, mode, "voice" if number % 2 == 0 else "text")
	if lesson in ["air", "quiet"] and number == 0:
		var opening := lesson == "air"
		var object := "window" if opening else "door"
		var verb := "open" if opening else "close"
		var opposite := "close" if opening else "open"
		var initial := {"id": object, "open": not opening}
		var desired := {"id": object, "open": opening}
		var action := {"verb": verb, "object": object, "target": ""}
		check(not course.submit(teacher("Please don't %s the %s." % [verb, object]), initial), "negated %s request is not accepted" % verb)
		check(not course.submit(teacher("I do not want you to %s the %s." % [verb, object]), initial), "indirect negation of %s is not accepted" % verb)
		check(not course.submit(teacher("Please %s the %s." % [opposite, object]), initial), "opposite request cannot complete %s" % lesson)
		check(not course.scene_action_result("leo", action, true, desired), "action without an accepted request does not complete %s" % lesson)
		check(not course.submit(row, desired) and course.step == before_step, "already satisfied state requires preparing %s first" % object)
		check(not course.submit(row) and course.step == before_step, "missing scene state cannot complete %s" % lesson)
		check(not course.submit(row, initial) and course.step == before_step, "%s waits for the physical result" % lesson)
		check(not course.scene_action_result("max", action, true, desired), "a different pupil cannot complete %s" % lesson)
		check(not course.scene_action_result("leo", {"verb": verb, "object": "blue_box"}, true, desired), "wrong object cannot complete %s" % lesson)
		check(not course.scene_action_result("leo", {"verb": opposite, "object": object}, true, desired), "opposite action cannot complete %s" % lesson)
		check(not course.scene_action_result("leo", action, false, desired), "failed action cannot complete %s" % lesson)
		check(not course._spoken and not course.submit(row, initial), "a failed action requires a fresh request")
		check(not course.scene_action_result("leo", action, true, initial), "actual scene state is checked for %s" % lesson)
		check(not course._spoken and not course.submit(row, initial), "a wrong final state requires a fresh request")
		check(course.step == before_step and course.profile.attempts == before_attempts, "incorrect actions do not advance or count %s" % lesson)
		check(course.scene_action_result("leo", action, true, desired), "the correct pupil changes the actual state in %s" % lesson)
	elif lesson == "delivery" and number == 1:
		check(not course.submit(row) and course.step == before_step, "delivery waits for the physical result")
		var placement := {"verb": "place", "object": "blue_box", "target": "teacher_desk"}
		check(not course.delivery("mia", placement, true, true), "delivery rejects a different pupil")
		check(not course.delivery("leo", {"verb": "place", "object": "red_box", "target": "teacher_desk"}, true, true), "delivery rejects the red box")
		check(not course.delivery("leo", {"verb": "place", "object": "blue_box", "target": "other_desk"}, true, true), "delivery rejects the wrong destination")
		check(not course.delivery("leo", placement, false, true), "delivery rejects a failed action")
		check(not course.delivery("leo", placement, true, false), "delivery checks where the box actually is")
		check(course.step == before_step and course.profile.attempts == before_attempts, "incorrect deliveries do not advance or count")
		check(course.delivery("leo", placement, true, true), "correct box delivered to the teacher's desk")
	elif lesson == "puzzle" and number == 0:
		check(not course.interaction({"actor": "student", "verb": "show", "object": "cube", "ok": true}), "pupil cannot perform teacher's show action")
		check(not course.interaction({"actor": "teacher", "verb": "show", "object": "box", "ok": true}), "show rejects the wrong object")
		check(not course.interaction({"actor": "teacher", "verb": "show", "object": "cube", "ok": false}), "show rejects a failed action")
		check(not course.submit(row) and course.step == before_step, "naming the cube waits for showing it")
		check(course.interaction({"actor": "teacher", "verb": "show", "object": "cube", "ok": true}), "show and speech complete the step")
	elif lesson == "puzzle" and number == 1:
		check(not course.interaction({"actor": "teacher", "verb": "show", "object": "cube", "ok": true}), "show does not replace turning")
		check(not course.interaction({"actor": "teacher", "verb": "turn", "object": "cube", "ok": true}), "turning alone waits for speech")
		check(course.step == before_step and course.profile.attempts == before_attempts, "action alone does not count")
		check(course.submit(row), "turning first and speaking afterwards completes the step")
	else:
		check(course.submit(row), "%s turn %d accepted" % [lesson, number + 1])
	check(course.step == before_step + 1 and course.profile.attempts == before_attempts + 1,
		"%s turn %d advances and records exactly once" % [lesson, number + 1])


func test_route() -> void:
	var course = new_course("route", ["window", "door", "small", "battery", "printer", "today", "question"])
	check(Course.LESSONS.size() >= ROUTE_CASES.size(), "the twelve route levels exist")
	if Course.LESSONS.size() < ROUTE_CASES.size():
		return
	check(not course.active() and course.unlocked() == 0, "new route starts at its first level")
	check(not course.start_lesson(-1) and not course.start_lesson(1) and not course.start_lesson(999), "out-of-range and future levels stay locked")
	check(course.start_lesson(0), "first level opens")
	check_invalid_turns(course)
	course.leave()
	check(course.unlocked() == 0 and not course.start_lesson(1), "leaving a level incomplete cannot skip it")
	check(course.profile.completed.is_empty(), "leaving an unfinished level does not complete it")

	for i in ROUTE_CASES.size():
		var id: String = ROUTE_CASES[i][0]
		var turns: Array = ROUTE_CASES[i][1]
		check(Course.LESSONS[i].id == id and course.unlocked() == i, "level %d is the expected next route level" % (i + 1))
		check(course.start_lesson(i), "open level " + id)
		check(not course.is_review() and course.count() == turns.size(), "level %s has the intended number of turns" % id)
		check(not course.start_lesson(i + 1) and course.index == i, "cannot jump over unfinished level " + id)
		if i == 1:
			course.reveal()
			check(course.revealed and course.used_hint and course.step == 0, "revealing a hint does not itself advance")
		elif i == 4:
			course.note_hint()
			check(course.used_hint and course.step == 0, "a separate hint is recorded without advancing")
		for j in turns.size():
			if id == "plan" and j == 1:
				check(not course.submit(teacher("Today we build robots.")) and course.step == j, "a statement cannot replace the requested question")
			if id == "quiet" and j == 1:
				check(not course.submit(teacher("The door is closed.")) and course.step == j, "a second requested question cannot be skipped")
			route_turn(course, id, j, turns[j], "with_hint" if i == 5 else "independent")
			if id == "battery":
				var adjective: Dictionary = course.profile.records.get("small", {})
				var noun: Dictionary = course.profile.records.get("battery", {})
				check(adjective.get("hinted") == 1 and adjective.get("solo") == 0, "the adjective in an assisted answer is counted separately")
				check(noun.get("hinted") == 1 and noun.get("solo") == 0, "the noun in the same assisted answer is also counted")
				check(adjective.get("at", -1) == noun.get("at", -2), "both matched words belong to one practice attempt")
		check(course.finished() and course.unlocked() == i + 1, "finishing %s unlocks exactly the next level" % id)
		var expected := "with_hint" if i in [1, 4, 5] else "independent"
		check(course.profile.completed.get(id) == expected, "level %s keeps its assisted or independent outcome" % id)
		var after_attempts: int = course.profile.attempts
		check(not course.submit(teacher(turns.back())) and course.profile.attempts == after_attempts, "finished level %s cannot count twice" % id)
	check(course.chapter() == 4, "completing the route reaches its fourth chapter")
	check(course.profile.records.get("window", {}).get("solo", 0) >= 1, "route practice is added to the vocabulary profile")
	var before_replay_attempts: int = course.profile.attempts
	var before_replay := {}
	for term in ["small", "battery"]:
		before_replay[term] = course.profile.records.get(term, {}).duplicate(true)
	check(course.start_lesson(5) and course.submit(teacher("A small battery.")), "a two-word assisted lesson can be replayed independently")
	check(course.profile.attempts == before_replay_attempts + 1, "two matched words still count as one spoken attempt")
	for term in ["small", "battery"]:
		var word_result: Dictionary = course.profile.records.get(term, {})
		check(word_result.get("hinted") == before_replay[term].get("hinted")
			and word_result.get("solo", 0) == before_replay[term].get("solo", 0) + 1,
			"both assisted and independent usage are retained for " + term)
	var loaded = Review.new()
	loaded.setup(true, ["window", "door", "small", "battery", "printer", "today", "question"],
		fixture_dir.path_join("route-progress.json"), fixture_dir.path_join("route-vocab.json"))
	check(loaded.records.get("small", {}) == course.profile.records.get("small", {})
		and loaded.records.get("battery", {}) == course.profile.records.get("battery", {}),
		"both matched words survive a profile reload")
	check(course.start_lesson(1) and course.submit(teacher("Window")), "an assisted level can be replayed independently")
	check(course.profile.completed.get("window") == "independent", "independent replay improves the stored level result")
	check(course.start_lesson(1), "a completed level can be replayed")
	course.note_hint()
	check(course.submit(teacher("Window")) and course.profile.completed.get("window") == "independent", "a later hint does not downgrade an independent result")


func test_scene_clarification() -> void:
	var course = new_course("scene-clarification")
	for index in range(3):
		course.profile.completed[course.LESSONS[index].id] = "independent"
	check(course.start_lesson(3), "clarification fixture starts the window lesson")
	var before := {"id": "window", "open": false}
	var after := {"id": "window", "open": true}
	var action := {"verb": "open", "object": "window", "target": ""}
	check(not course.submit(teacher("Please open it.", "with_hint"), before) and not course._spoken,
		"an unnamed object waits for clarification")
	course.note_scene_clarification("max", "Which one?")
	check(not course._pending_scene_request.get("asked", false), "a different pupil cannot clarify the pending request")
	course.note_scene_clarification("leo", "Which one?")
	check(not course.submit(teacher("The window."), before) and course._spoken,
		"the same pupil's clarification joins the action and object without advancing yet")
	check(course.scene_action_result("leo", action, true, after) and course.finished(),
		"the clarified request still requires the correct physical action")
	check(course.profile.completed.get("air") == "with_hint", "clarification preserves help used in the original request")
	check(course.start_lesson(3), "window lesson can be replayed for a different clarification")
	check(not course.submit(teacher("Please open it."), before), "a new partial request is pending")
	course.note_scene_clarification("leo", "I don't know.")
	check(not course.submit(teacher("The window."), before) and not course._spoken,
		"an unrelated response does not invent a clarification")
	check(not course.scene_action_result("leo", action, true, after), "an unrelated response cannot credit an action")
	var quiet = new_course("door-clarification")
	for index in range(7):
		quiet.profile.completed[quiet.LESSONS[index].id] = "independent"
	check(quiet.start_lesson(7), "clarification fixture starts the door lesson")
	var open_door := {"id": "door", "open": true}
	var closed_door := {"id": "door", "open": false}
	check(not quiet.submit(teacher("Please close it."), open_door), "an unnamed door waits for clarification")
	quiet.note_scene_clarification("leo", "Which one?")
	check(not quiet.submit(teacher("The door."), open_door) and quiet._spoken, "door clarification retains the original request")
	check(quiet.scene_action_result("leo", {"verb": "close", "object": "door", "target": ""}, true, closed_door) and quiet.step == 1,
		"the clarified door request advances only after the actual close result")


func test_review() -> void:
	var route = new_course("route-before-review", ["window"])
	var initial: Dictionary = route.profile.recommendation(1, 1700000000)
	check(initial.get("word") == "window", "fixture has a review recommendation")
	check(route.start_lesson(0) and not route.is_review(), "the route starts a lesson, not a random review")
	check(route.submit(teacher("Hello, Leo!")) and route.unlocked() == 1, "fixed first route lesson completes")
	check(route.start_lesson(1) and not route.is_review(), "the second route level stays in sequence")
	check(route.submit(teacher("Window")), "the route accepts the second level")
	var from_route: Dictionary = route.profile.recommendation(1, 1700000000)
	check(from_route.get("word") == "window" and not from_route.get("fresh", true) and from_route.get("scene") != initial.get("scene"), "route practice leads to a different review situation")

	var repeat = new_course("review-course", ["window"])
	check(repeat.start_review() and repeat.is_review(), "review opens only when explicitly selected")
	var first_scene: int = repeat.repeat_task.get("scene", -1)
	check(first_scene == 0 and repeat.submit(teacher("Window")), "first review accepts an independent answer")
	check(repeat.finished(), "a one-turn review completes")
	check(repeat.start_review(), "a new review can be started")
	var second_scene: int = repeat.repeat_task.get("scene", -1)
	check(second_scene != first_scene, "the next review uses another situation")
	check(not repeat.submit(teacher("Window")) and repeat.step == 0, "the next situation requires more than one word")
	repeat.note_hint()
	check(repeat.submit(teacher("A big window.")), "a description of a big window completes the assisted situation")
	var observed: Dictionary = repeat.profile.records.get("window", {})
	check(observed.get("solo") == 1 and observed.get("hinted") == 1, "independent and hinted answers have separate counters")
	check(repeat.start_review() and repeat.repeat_task.get("scene") == 2, "the third review opens a question situation")
	var before_question: int = repeat.profile.attempts
	check(not repeat.submit(teacher("The window is open.")) and repeat.step == 0 and repeat.profile.attempts == before_question,
		"a statement cannot complete a review that asks for a question")
	check(repeat.submit(teacher("Is the window open?")), "a question completes the review situation")

	var wrong_description = new_course("review-missing-adjective", ["window"])
	check(wrong_description.start_review() and wrong_description.submit(teacher("Window")), "open the first review before the adjective check")
	check(wrong_description.start_review() and wrong_description.repeat_task.get("scene") == 1, "open the big-window situation")
	var before_wrong: int = wrong_description.profile.attempts
	check(not wrong_description.submit(teacher("A window")) and wrong_description.step == 0 and wrong_description.profile.attempts == before_wrong,
		"naming a window without describing its size does not complete the situation")
	check(not wrong_description.submit(teacher("Please open the window")) and wrong_description.step == 0,
		"asking to open a window does not describe its size")
	check(wrong_description.submit(teacher("A big window")) and wrong_description.finished(),
		"describing a big window completes the situation independently")

	var button_question = new_course("review-button-question", ["button"])
	check(button_question.start_review() and button_question.submit(teacher("Button")), "finish the single-word button review")
	check(button_question.start_review() and button_question.repeat_task.get("scene") == 1, "open the button question situation")
	var accepted_statement: bool = button_question.submit(teacher("There is a button."))
	check(not accepted_statement and button_question.step == 0, "a question remains required when the instruction starts with scene context")
	if not accepted_statement:
		check(button_question.submit(teacher("Is there a button?")), "a question completes the button situation")

	var review = new_review("schedule", ["window", "battery"])
	var now := 1700000000
	review.practice("window", false, 0, now)
	var first: Dictionary = review.records.get("window", {})
	check(first.get("solo") == 1 and first.get("hinted") == 0 and first.get("scene") == 1, "independent recall schedules the next situation")
	var chosen: Dictionary = review.recommendation(1, now + 1)
	check(chosen.get("word") == "battery" and chosen.get("fresh") == true, "a fresh eligible word precedes an early repeat")
	var next_at: int = first.get("next", 0)
	var advances := 0
	while review.attempts < next_at and advances < 100:
		review.practice("outside-bank", false, -1, now + 1)
		advances += 1
	check(review.attempts >= next_at, "the next scheduled review is reached within the test limit")
	chosen = review.recommendation(1, now + 1)
	check(chosen.get("word") == "window" and chosen.get("due") == true, "a due word takes precedence over a fresh word")
	check(not review.records.has("outside-bank"), "unmatched route attempts do not create a vocabulary record")
	review.practice("window", true, chosen.get("scene", -1), now + 2)
	var assisted: Dictionary = review.records.get("window", {})
	check(assisted.get("solo") == 1 and assisted.get("hinted") == 1 and assisted.get("level") == 0, "a hint resets the review level without erasing independent recall")
	check(assisted.get("scene") != chosen.get("scene"), "an assisted recall also rotates the situation")
	var later: Dictionary = review.recommendation(1, now + 10 * 86400)
	check(later.get("word") == "window" and later.get("due") == true, "elapsed time can make a review due")

	var chapter = new_review("chapter", ["question"])
	check(chapter.recommendation(1, now).is_empty(), "future-chapter vocabulary is not selected early")
	check(chapter.recommendation(2, now).get("word") == "question", "vocabulary becomes eligible in its chapter")
	var empty = new_review("no-words")
	check(empty.recommendation(1, now).is_empty(), "empty vocabulary has no recommendation")
	var no_words = new_course("no-review")
	check(not no_words.start_review() and not no_words.active(), "empty vocabulary cannot start a review")


func put_text(path: String, content: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(content)
	file.close()
	return true


func test_persistence() -> void:
	var progress := fixture_path("persist-progress.json")
	var vocab := fixture_path("persist-vocab.json")
	var original = Review.new()
	original.setup(true, ["window", "door"], progress, vocab)
	original.practice("window", false, 0, 1700000000)
	original.practice("window", true, 1, 1700000010)
	original.complete("hello", true)
	check(not original.save_failed and FileAccess.file_exists(progress), "progress saves to the explicitly supplied test file")
	var restored = Review.new()
	restored.setup(true, ["window", "door"], progress, vocab)
	check(restored.words == original.words and restored.attempts == original.attempts, "loaded profile preserves its vocabulary and attempt count")
	check(restored.records == original.records and restored.completed == original.completed and restored.last_word == original.last_word, "loaded profile preserves records, completion and last word")
	restored.complete("hello", false)
	restored.complete("hello", true)
	var improved = Review.new()
	improved.setup(true, ["window", "door"], progress, vocab)
	check(improved.completed.get("hello") == "independent", "improved completion survives reload and cannot be downgraded")

	var broken := fixture_path("broken-progress.json")
	var broken_vocab := fixture_path("broken-vocab.json")
	check(put_text(broken, "{ this is not JSON"), "create a malformed test profile")
	print("QA_NOTE Two JSON parse errors below are expected from deliberately corrupted test fixtures.")
	var recovered = Review.new()
	recovered.setup(true, ["window"], broken, broken_vocab)
	check(recovered.attempts == 0 and recovered.completed.is_empty() and recovered.records.is_empty(), "malformed progress starts safely without invented results")
	check(recovered.recommendation(1, 1700000000).get("word") == "window", "vocabulary remains available after malformed progress")

	var backup := fixture_path("backup-progress.json")
	var backup_vocab := fixture_path("backup-vocab.json")
	check(Review.write_profile(backup, {"version": 1, "attempts": 2, "completed": {"hello": "independent"}}), "write initial backup fixture")
	check(Review.write_profile(backup, {"version": 1, "attempts": 3, "completed": {"hello": "with_hint"}}), "write replacement and backup fixture")
	check(put_text(backup, "[ broken"), "damage only the fixture's primary file")
	var from_backup = Review.new()
	from_backup.setup(true, ["window"], backup, backup_vocab)
	check(from_backup.attempts == 2 and from_backup.completed.get("hello") == "independent", "a malformed primary falls back to the valid backup")

	var bad_values := fixture_path("bad-values-progress.json")
	var bad_values_vocab := fixture_path("bad-values-vocab.json")
	var dirty := {"version": 1, "attempts": -4, "last": "not-in-the-bank",
		"completed": {"hello": "invalid", "window": "independent"},
		"records": {"window": {"solo": -3, "hinted": "42", "level": 9999, "next": -1, "time": -1, "scene": 9999, "at": -2},
			"not-in-the-bank": {"solo": 3}}}
	check(put_text(bad_values, JSON.stringify(dirty)), "create a profile with invalid values")
	var sanitized = Review.new()
	sanitized.setup(true, ["window"], bad_values, bad_values_vocab)
	var cleaned: Dictionary = sanitized.records.get("window", {})
	check(sanitized.attempts == 0 and sanitized.last_word.is_empty() and not sanitized.completed.has("hello"), "invalid attempt, last word and completion are ignored")
	check(cleaned.get("solo") == 0 and cleaned.get("hinted") == 0 and cleaned.get("next") == 0 and cleaned.get("time") == 0 and cleaned.get("at") == 0, "negative or non-numeric counters are clamped")
	check(cleaned.get("level") == Review.GAP.size() and cleaned.get("scene") == 2 and not sanitized.records.has("not-in-the-bank"), "levels and scenes are bounded and unknown vocabulary is ignored")
	check(sanitized.recommendation(1, 1700000000).get("word") == "window", "sanitized data remains usable for a recommendation")

	var wrong_version := fixture_path("wrong-version-progress.json")
	var wrong_version_vocab := fixture_path("wrong-version-vocab.json")
	check(put_text(wrong_version, JSON.stringify({"version": 999, "attempts": 50, "completed": {"hello": "independent"}})), "create unsupported-version profile")
	var unsupported = Review.new()
	unsupported.setup(true, ["window"], wrong_version, wrong_version_vocab)
	check(unsupported.attempts == 0 and unsupported.completed.is_empty(), "unsupported profile version is not treated as progress")

	var inaccessible := fixture_dir.path_join("missing-parent/progress.json")
	var inaccessible_vocab := fixture_path("inaccessible-vocab.json")
	var unsaved = Review.new()
	unsaved.setup(true, ["window"], inaccessible, inaccessible_vocab)
	unsaved.complete("hello", false)
	check(unsaved.save_failed and unsaved.completed.get("hello") == "independent", "an unavailable destination reports failure and retains the in-memory result")
	check(not FileAccess.file_exists(inaccessible), "a failed write does not create an unintended profile")


func cleanup() -> void:
	for path in fixtures:
		for suffix in ["", ".bak", ".tmp"]:
			var absolute := ProjectSettings.globalize_path(path + suffix)
			if FileAccess.file_exists(path + suffix):
				check(DirAccess.remove_absolute(absolute) == OK, "remove own fixture " + path.get_file() + suffix)
	check(DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture_dir)) == OK, "remove own unique fixture directory")


func _run() -> void:
	fixture_dir = "user://course-progress-qa-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(fixture_dir)) != OK:
		print("FAIL create isolated fixture directory")
		print("QA_RESULT failures=1")
		quit(1)
		return
	test_route()
	test_scene_clarification()
	test_review()
	test_persistence()
	cleanup()
	print("QA_RESULT failures=", failures, " checks=", checks)
	quit(0 if failures == 0 else 1)
