extends SceneTree

const Lexicon = preload("res://scripts/course_lexicon.gd")

var checks := 0
var failures := 0
var fixture_dir := ""
var fixtures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	checks += 1
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1


func _fixture(name: String, contents: String) -> String:
	var path := fixture_dir.path_join(name)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Unable to create test fixture")
		return ""
	file.store_string(contents)
	fixtures.append(path)
	return path


func _run() -> void:
	fixture_dir = "user://course-lexicon-test-%d" % Time.get_ticks_usec()
	var create_result := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(fixture_dir))
	if create_result != OK:
		push_error("Unable to create test fixture directory")
		quit(2)
		return

	var english_csv := "\uFEFF\"English\";\"Russian\";\"Streak\"\r\n"
	english_csv += "\"To pick up (verb)\";\"взять; поднять\";3\r\n"
	english_csv += "To turn;повернуть;4\r\n"
	english_csv += "To carry / lift (helper);нести;2\r\n"
	english_csv += "blue / red box;коробка;1\r\n"
	english_csv += "Cat (pet);кот;0\r\n"
	english_csv += "To pick up;взять;1\r\n"
	english_csv += "To sit;сидеть;5\r\n"
	english_csv += "Unrelated;другое;3\r\n"
	english_csv += "invalid;неверно;abc\r\nnegative;неверно;-1\r\n"
	var allowed := ["pick up", "turn", "carry", "lift", "blue", "red box", "blue box", "cat", "sit", "paint"]
	var result: Dictionary = Lexicon.read_d24(_fixture("english.csv", english_csv), allowed)
	_check(result.get("total", -1) == 8, "valid rows count even when outside allowed terms")
	var matched: Dictionary = result.get("matched", {})
	_check(matched == {"pick up": 3, "turn": 4, "carry": 2, "lift": 2, "blue": 1, "red box": 1, "cat": 0, "sit": 5}, "quoted BOM, notes, alternatives and newest duplicate")
	_check(not matched.has("blue box") and not matched.has("unrelated"), "alternatives are not recombined and other words stay out")
	var russian_csv := "Английский;Русский;Верно подряд\nTo borrow / lend;занять;2\n"
	var russian: Dictionary = Lexicon.read_d24(_fixture("russian.csv", russian_csv), ["borrow", "lend"])
	_check(russian == {"total": 1, "matched": {"borrow": 2, "lend": 2}}, "Russian D24 headers")
	_check(Lexicon.read_d24(_fixture("empty.csv", ""), allowed).is_empty(), "empty file rejected")
	_check(Lexicon.read_d24(_fixture("bad_header.csv", "English;Streak\ncat;1\n"), allowed).is_empty(), "missing Russian column rejected")
	_check(Lexicon.read_d24(_fixture("bad_rows.csv", "English;Russian;Streak\ncat;кот;no\n"), allowed).is_empty(), "file with no valid rows rejected")
	var without_streak: Dictionary = Lexicon.read_d24(_fixture("old.csv", "Английский;Русский\nCat;кот\n"), ["cat"])
	_check(without_streak == {"total": 1, "matched": {"cat": 0}}, "older CSV without streak defaults to zero")
	_check(Lexicon.read_d24(fixture_dir.path_join("missing.csv"), allowed).is_empty(), "missing file rejected")
	_check(Lexicon.read_d24(_fixture("no_matches.csv", "English;Russian;Streak\ncat;кот;0\n"), []).get("total", 0) == 1, "empty allowed list still reports valid file size")
	_check(Lexicon.normalized_term(" To PICK up (verb) ") == "pick up", "normalization removes the infinitive marker and notes")
	_check(Lexicon.normalized_term("BLUE / red box") == "blue / red box", "normalization preserves alternatives")
	_check(Lexicon.normalized_term("to the corner") == "to the corner", "destination preposition is retained")

	var positives := [
		["Hello, class!", "hello"], ["Hi, Leo!", "hi"], ["Open the door.", "open"],
		["She closes the windows.", "close"], ["She closes the windows.", "window"],
		["Please speak slowly.", "slow"], ["The cube is colorful.", "colourful"],
		["Carry the box carefully.", "careful"],
		["I opened the door.", "open"], ["What is the question?", "question"],
		["What's this?", "what is"], ["What is this?", "is"],
		["Pick it up.", "pick up"], ["I picked it up.", "pick up"],
		["Pick the blue box up!", "pick up"], ["He picked the big blue cardboard box up.", "pick up"],
		["They turned the cube.", "turn"], ["Please repeat.", "repeat"],
		["He carried the boxes.", "carry"], ["They are trying today.", "try"],
		["Put the box in this corner.", "corner"], ["Two tools and three questions.", "tool"],
		["Two tools and three questions.", "question"], ["These batteries are new.", "battery"],
		["These boxes are blue.", "box"], ["She gave it to me.", "give"],
		["He took the box.", "take"], ["They sat down.", "sit"],
		["Leo said hello.", "say"], ["He brought the box.", "bring"],
		["He put it down.", "put"], ["We built a robot today.", "build"],
		["She left the box.", "leave"], ["Put the red box on my desk.", "red box"],
		["The teacher's desk.", "teacher"], ["I got it.", "get"],
	]
	for case in positives:
		_check(Lexicon.matches(case[0], case[1]), "match: %s / %s" % [case[0], case[1]])
	var negatives := [
		["High five.", "hi"], ["This is fine.", "his"], ["This helps.", "is"],
		["A toolbox.", "tool"], ["Unquestionable.", "question"],
		["Boxing today.", "box"], ["box2", "box"], ["a blue_box", "blue"],
		["red box", "blue box"], ["blue or red box", "blue box"],
		["Pick the box and stand up.", "pick up"], ["Pick it. Up you go.", "pick up"],
		["Pick the box that is up there.", "pick up"], ["turn around", "turn on"],
		["", "hello"], ["hello", ""],
	]
	for case in negatives:
		_check(not Lexicon.matches(case[0], case[1]), "no match: %s / %s" % [case[0], case[1]])

	_check(Lexicon.word_count("Um, uh, mhm! Hello, hello. Hi hi!") == 2, "count ignores fillers and consecutive repetitions")
	_check(Lexicon.word_count("Hello um hello, Leo!") == 2, "fillers do not make a repeated word new")
	_check(Lexicon.word_count("I'm going to the desk.") == 5, "count contractions as one word")
	_check(Lexicon.word_count("123 ... uh") == 0, "count only English words")
	for question in ["Leo, what is this", "What?", "Could you open the door", "Max, how old are you", "Where's the box", "Is box blue", "Any questions", "Any other questions", "This is the box?"]:
		_check(Lexicon.is_question(question), "question: " + question)
	for statement in ["", "?", "I can open the box", "He asked what to do", "Whatsoever is okay", "The door is open."]:
		_check(not Lexicon.is_question(statement), "not question: " + statement)

	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--d24-path="):
			var actual: Dictionary = Lexicon.read_d24(argument.trim_prefix("--d24-path="), ["door", "window", "question", "pick up", "turn", "repeat", "carry", "today", "try", "corner", "tool", "battery", "box", "cardboard box"])
			_check(actual.get("total", 0) > 0 and not actual.get("matched", {}).is_empty(), "read-only check of supplied D24 export")
			print("D24_READ_ONLY ", JSON.stringify(actual, "", true))

	for path in fixtures:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture_dir))
	print("TOTAL ", checks, " FAIL ", failures)
	quit(0 if failures == 0 else 1)
