extends RefCounted

var _entries: Array[Dictionary] = []
var _phrases: Dictionary = {}
var _words = RegEx.create_from_string("[a-z]+(?:'[a-z]+)*")
var _notes = RegEx.create_from_string("\\([^)]*\\)")


func count_attempts(rows: Array) -> Dictionary:
	var counts = {"independent": 0, "with_hint": 0, "unrecognized": 0}
	for row in rows:
		var mode = _attempt_mode(row)
		if not mode.is_empty():
			counts[mode] += 1
	return counts


func dictionary_size() -> int:
	return _entries.size()


func english_terms() -> Array:
	return _entries.map(func(row: Dictionary) -> String: return str(row["english"]))


func load_d24(path: String) -> bool:
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var headings = file.get_csv_line(";")
	var english = _column(headings, ["английский", "english"])
	var russian = _column(headings, ["русский", "russian"])
	if english == -1 or russian == -1:
		return false

	var entries: Array[Dictionary] = []
	var phrases: Dictionary = {}
	var seen: Dictionary = {}
	while not file.eof_reached():
		var row = file.get_csv_line(";")
		if row.size() <= maxi(english, russian):
			continue
		var term = row[english].strip_edges().replace("\n", " ").replace("\r", " ")
		var key = term.to_lower()
		if term.is_empty() or seen.has(key):
			continue
		var entry_index = entries.size()
		var variants = _notes.sub(term, "", true).split("/", false)
		var usable = false
		for variant in variants:
			var tokens = _tokenize(variant)
			if tokens.is_empty():
				continue
			var first = tokens[0]
			if not phrases.has(first):
				phrases[first] = []
			phrases[first].append({"entry": entry_index, "tokens": tokens})
			usable = true
		if usable:
			entries.append({"english": term, "russian": row[russian].strip_edges()})
			seen[key] = true
	if entries.is_empty():
		return false
	_entries = entries
	_phrases = phrases
	return true


func words_used(rows: Array) -> Array:
	var hits: Dictionary = {}
	for row in rows:
		var mode = _attempt_mode(row)
		if mode != "independent" and mode != "with_hint":
			continue
		var forms: Array[PackedStringArray] = []
		for token in _tokenize(row["text"]):
			forms.append(_word_forms(token))
		var seen: Dictionary = {}
		for start in forms.size():
			for first in forms[start]:
				for phrase in _phrases.get(first, []):
					var index: int = phrase["entry"]
					if not seen.has(index) and _matches(forms, start, phrase["tokens"]):
						seen[index] = true
						if not hits.has(index):
							hits[index] = _entries[index].duplicate()
							hits[index]["independent"] = 0
							hits[index]["with_hint"] = 0
						hits[index][mode] += 1
	var results = hits.values()
	results.sort_custom(_most_used_first)
	return results


func _tokenize(text: String) -> PackedStringArray:
	var clean = text.to_lower().replace("’", "'").replace("‘", "'")
	var tokens = PackedStringArray()
	for item in _words.search_all(clean):
		tokens.append(item.get_string())
	return tokens


static func _attempt_mode(row: Variant) -> String:
	if not row is Dictionary:
		return ""
	var role = row.get("role", "")
	if role == "recognition":
		return "unrecognized"
	var mode = row.get("mode", "")
	var text = row.get("text", "")
	if role == "teacher" and mode in ["independent", "with_hint"] and text is String and not text.strip_edges().is_empty():
		return mode
	return ""


static func _column(headings: PackedStringArray, accepted: Array[String]) -> int:
	for index in headings.size():
		if headings[index].trim_prefix("\uFEFF").strip_edges().to_lower() in accepted:
			return index
	return -1


static func _word_forms(word: String) -> PackedStringArray:
	var forms = PackedStringArray([word])
	if word.length() < 4:
		return forms
	if word.ends_with("'s"):
		forms.append(word.left(-2))
	elif word.ends_with("ies") or word.ends_with("ied"):
		forms.append(word.left(-3) + "y")
	elif word.ends_with("ing") or word.ends_with("ed"):
		var before = word.left(-3) if word.ends_with("ing") else word.left(-2)
		if before.length() >= 3:
			forms.append(before)
			forms.append(before + "e")
			if before[-1] == before[-2] and before[-1] not in "aeiou":
				forms.append(before.left(-1))
	elif word.ends_with("s"):
		forms.append(word.left(-1))
		if word.ends_with("es") and word.length() >= 5:
			forms.append(word.left(-2))
	return forms


static func _matches(forms: Array[PackedStringArray], start: int, tokens: PackedStringArray) -> bool:
	if start + tokens.size() > forms.size():
		return false
	for index in tokens.size():
		if tokens[index] not in forms[start + index]:
			return false
	return true


static func _most_used_first(a: Dictionary, b: Dictionary) -> bool:
	var left: int = a["independent"] + a["with_hint"]
	var right: int = b["independent"] + b["with_hint"]
	return left > right if left != right else a["english"].naturalnocasecmp_to(b["english"]) < 0
