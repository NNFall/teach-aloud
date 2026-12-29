extends RefCounted

# D24 is read-only. This profile contains classroom terms and short counters,
# never the CSV path, translations from the file or recordings.
const VOCAB := "user://course-vocabulary-v1.json"
const PROGRESS := "user://course-progress-v1.json"
const BANK = preload("res://scripts/course_situations.gd").BANK
const LEXICON = preload("res://scripts/course_lexicon.gd")
const GAP := [1, 4, 10, 20]
const DAYS := [1, 2, 4, 7]

var words: Dictionary = {}
var completed: Dictionary = {}
var records: Dictionary = {}
var attempts := 0
var storage := true
var save_failed := false
var last_word := ""
var _path := PROGRESS


func setup(persist: bool, old_words: Array = [], progress_path := PROGRESS, vocab_path := VOCAB) -> void:
	storage = persist
	_path = progress_path
	if not persist:
		for term in old_words:
			if term is String and BANK.has(term):
				words[term] = 0
		return
	var imported := read_profile(vocab_path)
	if imported.get("matched") is Dictionary:
		_load_terms(imported.matched)
	else:
		for term in old_words:
			if term is String and BANK.has(term):
				words[term] = 0

	var saved := read_profile(_path)
	if saved.get("version") != 1:
		return
	attempts = _number(saved.get("attempts"))
	if saved.get("last") is String and BANK.has(saved.last):
		last_word = saved.last
	if saved.get("completed") is Dictionary:
		for id in saved.completed:
			if saved.completed[id] in ["independent", "with_hint"]:
				completed[id] = saved.completed[id]
	if saved.get("records") is Dictionary:
		for term in saved.records:
			var record: Variant = saved.records[term]
			if not BANK.has(term) or not record is Dictionary:
				continue
			var clean := {}
			for field in ["solo", "hinted", "level", "next", "time", "scene", "at"]:
				clean[field] = _number(record.get(field))
			clean.scene = clampi(clean.scene, 0, 2)
			clean.level = clampi(clean.level, 0, GAP.size())
			records[term] = clean


static func _number(x: Variant) -> int:
	return maxi(0, int(x)) if (x is int or x is float) and is_finite(float(x)) else 0


static func read_profile(path: String) -> Dictionary:
	for suffix in ["", ".bak"]:
		if not FileAccess.file_exists(path + suffix):
			continue
		var file := FileAccess.open(path + suffix, FileAccess.READ)
		if file == null or file.get_length() > 262144:
			continue
		var parser := JSON.new()
		if parser.parse(file.get_as_text()) == OK and parser.data is Dictionary:
			return parser.data
	return {}


static func write_profile(path: String, data: Dictionary) -> bool:
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data))
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	if not ok:
		return false
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(path + ".bak") and DirAccess.remove_absolute(absolute + ".bak") != OK:
			return false
		if DirAccess.rename_absolute(absolute, absolute + ".bak") != OK:
			return false
	if DirAccess.rename_absolute(absolute + ".tmp", absolute) == OK:
		return true
	if FileAccess.file_exists(path + ".bak"):
		DirAccess.rename_absolute(absolute + ".bak", absolute)
	return false


func _load_terms(terms: Dictionary) -> void:
	words.clear()
	for term in BANK:
		if term in terms:
			words[term] = clampi(_number(terms[term]), 0, 5)


func import_csv(path: String, destination := VOCAB) -> int:
	var data: Dictionary = LEXICON.read_d24(path, BANK.keys())
	if data.is_empty():
		return -1
	if storage and not write_profile(destination, data):
		return -2
	_load_terms(data.matched)
	return words.size()


func save() -> void:
	if storage:
		save_failed = not write_profile(_path, {"version": 1, "attempts": attempts, "last": last_word,
			"records": records, "completed": completed})


func complete(id: String, assisted: bool) -> void:
	# A replay can improve an assisted result, never lower a previous solo result.
	if completed.get(id) != "independent":
		completed[id] = "with_hint" if assisted else "independent"
	save()


func practice(term: String, assisted: bool, scene: int, now := -1) -> void:
	practice_words([term], assisted, scene, now)


func practice_words(terms: Array, assisted: bool, scene: int, now := -1) -> void:
	attempts += 1
	for index in terms.size():
		var term: String = terms[index]
		if term in words:
			# Only the requested term uses this task's scene number. A second
			# target in the same phrase keeps its own sequence of situations.
			_update_word(term, assisted, scene if index == 0 else -1, now)
	save()


func _update_word(term: String, assisted: bool, scene: int, now: int) -> void:
	var record: Dictionary = records.get(term, {"solo": 0, "hinted": 0, "level": 0, "scene": 0})
	var level := clampi(int(record.level), 0, GAP.size() - 1)
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	if assisted:
		record.hinted += 1
		record.level = 0
		record.next = attempts + 1
		record.time = now + 600
	else:
		record.solo += 1
		record.level = mini(level + 1, GAP.size())
		record.next = attempts + GAP[level]
		record.time = now + DAYS[level] * 86400
	# Rotate through three settings on every successful recall, including a
	# supported one. A word first met on the route starts at a different scene.
	record.scene = (scene + 1) % 3 if scene >= 0 else (int(record.scene) + 1) % 3
	record.at = attempts
	records[term] = record
	last_word = term


func recommendation(chapter: int, now := -1) -> Dictionary:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var best := ""
	var best_rank := -INF
	var due_count := 0
	var fresh_count := 0
	var eligible := 0
	var is_due := false
	for term: String in words:
		var entry: Dictionary = BANK[term]
		if int(entry.level) > chapter:
			continue
		eligible += 1
		var record: Dictionary = records.get(term, {})
		var fresh := record.is_empty()
		var due: bool = not fresh and (int(record.next) <= attempts or now >= int(record.time))
		if due:
			due_count += 1
		if fresh:
			fresh_count += 1
		# Prefer a due word, then a new one, then an optional early review.
		# The D24 streak only breaks ties between new, equally simple terms.
		var rank := 300.0 if due else (200.0 if fresh else 100.0)
		if not due and term == last_word:
			rank -= 40.0
		if fresh:
			rank -= 8.0 * int(entry.level) + int(words[term])
		else:
			if int(record.level) == 0:
				rank += 12.0
			rank += clampf(float(attempts - int(record.at)), 0.0, 40.0) * 0.2
		if rank > best_rank:
			best_rank = rank
			best = term
			is_due = due
	if best.is_empty():
		return {}
	var current: Dictionary = records.get(best, {})
	var index := int(current.get("scene", 0))
	var selected: Array = BANK[best].scenes[index]
	return {"word": best, "ru": BANK[best].ru, "scene": index, "title": selected[0], "prompt": selected[1],
		"due": is_due, "fresh": current.is_empty(), "due_count": due_count, "fresh_count": fresh_count,
		"eligible": eligible, "solo": int(current.get("solo", 0)), "hinted": int(current.get("hinted", 0))}
