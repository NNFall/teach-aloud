extends RefCounted

# Only these phrasal verbs can have an object between the verb and particle.
const SEPARABLE_PHRASES := [
	"pick up", "put down", "turn on", "turn off", "take off", "put on",
	"give back", "pick out", "take out", "fill in", "put away", "take away",
	"clean up", "set up",
]
const GAP_BLOCKERS := [
	"and", "or", "but", "then", "because", "while", "before", "after",
	"can", "could", "will", "would", "should", "must", "is", "are", "was", "were",
]
const IRREGULAR := {
	"be": ["am", "is", "are", "was", "were", "been", "being"],
	"bring": ["brought"], "build": ["built"], "do": ["did", "done", "does", "doing"],
	"get": ["got", "gotten", "getting"], "give": ["gave", "given"],
	"go": ["went", "gone", "goes", "going"], "have": ["had", "has", "having"],
	"leave": ["left"], "make": ["made"], "put": ["putting"], "say": ["said", "says"],
	"see": ["saw", "seen", "seeing"], "sit": ["sat", "sitting"],
	"take": ["took", "taken"], "teach": ["taught"], "tell": ["told"],
	"think": ["thought"], "slow": ["slowly", "slower", "slowest"],
	"careful": ["carefully"], "colourful": ["colorful"],
}
const DOUBLED_VERBS := ["stop", "sit", "put", "get", "run", "cut", "plan", "drop", "grab", "begin", "forget", "prefer"]
const NOUN_TERMS := ["box", "battery", "tool", "question", "door", "window", "corner", "desk", "robot", "class", "teacher", "student"]
const CONTRACTIONS := {
	"what's": ["what", "is"], "where's": ["where", "is"], "who's": ["who", "is"],
	"how's": ["how", "is"], "that's": ["that", "is"], "this's": ["this", "is"],
	"it's": ["it", "is"], "there's": ["there", "is"], "here's": ["here", "is"],
	"i'm": ["i", "am"], "you're": ["you", "are"], "we're": ["we", "are"],
	"they're": ["they", "are"], "don't": ["do", "not"], "doesn't": ["does", "not"],
	"didn't": ["did", "not"], "isn't": ["is", "not"], "aren't": ["are", "not"],
	"wasn't": ["was", "not"], "weren't": ["were", "not"], "can't": ["can", "not"],
	"couldn't": ["could", "not"], "won't": ["will", "not"], "wouldn't": ["would", "not"],
	"shouldn't": ["should", "not"],
}


# `total` counts valid rows, including rows outside the course vocabulary.
# For a repeated term the first row wins, as D24 exports newest entries first.
static func read_d24(path: String, allowed: Array) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() == 0:
		return {}
	var headings := file.get_csv_line(";")
	var english := _column(headings, ["английский", "english"])
	var russian := _column(headings, ["русский", "russian"])
	var streak := _column(headings, ["верно подряд", "streak", "correct consecutively", "correct consecutive", "correct in a row", "correct streak", "consecutive correct", "correct_in_a_row", "consecutive_correct"])
	if english < 0 or russian < 0:
		return {}

	var allowed_forms := {}
	for item in allowed:
		if not item is String:
			continue
		var canonical: String = item.strip_edges().to_lower()
		if canonical.is_empty():
			continue
		for alternative in canonical.split("/", false):
			var form := normalized_term(alternative)
			if form.is_empty():
				continue
			if not allowed_forms.has(form):
				allowed_forms[form] = []
			if canonical not in allowed_forms[form]:
				allowed_forms[form].append(canonical)

	var total := 0
	var matched := {}
	var last_column := maxi(english, maxi(russian, streak))
	while file.get_position() < file.get_length():
		var row := file.get_csv_line(";")
		if row.size() <= last_column:
			continue
		var term := row[english].strip_edges()
		var count: String = row[streak].strip_edges() if streak >= 0 else "0"
		if term.is_empty() or not count.is_valid_int() or int(count) < 0:
			continue
		var forms: Array[String] = []
		for alternative in _without_notes(term).split("/", false):
			var form := normalized_term(alternative)
			if not form.is_empty():
				forms.append(form)
		if forms.is_empty():
			continue
		total += 1
		for form in forms:
			for canonical in allowed_forms.get(form, []):
				if not matched.has(canonical):
					matched[canonical] = int(count)
	if total == 0:
		return {}
	return {"total": total, "matched": matched}


static func normalized_term(term: String) -> String:
	var parts := PackedStringArray()
	for alternative in _without_notes(term).split("/", false):
		var tokens := _tokens(alternative, true)
		# D24 convention uses an initial "to" for verbs, not for destinations.
		if tokens.size() > 1 and tokens[0] == "to" and tokens[1] not in ["a", "an", "the", "my", "your", "his", "her", "our", "their", "this", "that", "these", "those"]:
			tokens.remove_at(0)
		if not tokens.is_empty():
			parts.append(" ".join(tokens))
	return " / ".join(parts)


static func matches(text: String, term: String) -> bool:
	for alternative in _without_notes(term).split("/", false):
		var normalized := normalized_term(alternative)
		if normalized.is_empty():
			continue
		var phrase := _tokens(normalized, true)
		for segment in _segments(text):
			var words := _tokens(segment, true)
			if _contains_phrase(words, phrase):
				return true
			if normalized in SEPARABLE_PHRASES and _contains_separated(words, phrase):
				return true
	return false


static func word_count(text: String) -> int:
	var count := 0
	var previous := ""
	var has_letters := RegEx.create_from_string("[a-z]")
	for word in _tokens(text, false):
		if word in ["um", "uh", "mhm"] or has_letters.search(word) == null:
			continue
		if word != previous:
			count += 1
		previous = word
	return count


static func is_question(text: String) -> bool:
	var words := _tokens(text, true)
	if words.is_empty():
		return false
	if "?" in text:
		return true
	var index := 0
	while index < words.size() and words[index] in ["um", "uh", "mhm", "please", "hey", "hi", "hello", "leo", "mia", "max", "teacher"]:
		index += 1
	if index >= words.size():
		return false
	if words[index] == "any":
		for word in words.slice(index + 1):
			if _word_matches(word, "question"):
				return true
	return words[index] in ["what", "where", "when", "who", "whose", "which", "why", "how", "do", "does", "did", "can", "could", "will", "would", "should", "may", "might", "is", "are", "am", "was", "were", "have", "has", "had"]


static func _column(headings: PackedStringArray, accepted: Array) -> int:
	for index in headings.size():
		var heading := headings[index].trim_prefix("\uFEFF").strip_edges().trim_prefix("\"").trim_suffix("\"").to_lower()
		if heading in accepted:
			return index
	return -1


static func _without_notes(value: String) -> String:
	var notes := RegEx.create_from_string("\\([^()]*\\)")
	var result := value
	while notes.search(result) != null:
		result = notes.sub(result, " ", true)
	return result


static func _tokens(value: String, expand_contractions: bool) -> PackedStringArray:
	var clean := value.to_lower().replace("’", "'").replace("‘", "'")
	var pattern := RegEx.create_from_string("[a-z0-9_]+(?:'[a-z0-9_]+)*")
	var result := PackedStringArray()
	for found in pattern.search_all(clean):
		var token: String = found.get_string()
		if expand_contractions and CONTRACTIONS.has(token):
			result.append_array(PackedStringArray(CONTRACTIONS[token]))
		else:
			result.append(token)
	return result


static func _segments(value: String) -> PackedStringArray:
	var punctuation := RegEx.create_from_string("[.!?;:\\r\\n]+")
	return punctuation.sub(value, "\n", true).split("\n", false)


static func _contains_phrase(words: PackedStringArray, phrase: PackedStringArray) -> bool:
	if phrase.is_empty() or phrase.size() > words.size():
		return false
	for start in range(words.size() - phrase.size() + 1):
		var found := true
		for offset in phrase.size():
			if not _word_matches(words[start + offset], phrase[offset]):
				found = false
				break
		if found:
			return true
	return false


static func _contains_separated(words: PackedStringArray, phrase: PackedStringArray) -> bool:
	if phrase.size() != 2:
		return false
	for start in words.size():
		if not _word_matches(words[start], phrase[0]):
			continue
		for end in range(start + 2, mini(start + 7, words.size())):
			if words[end - 1] in GAP_BLOCKERS:
				break
			if words[end] == phrase[1]:
				return true
	return false


static func _word_matches(word: String, base: String) -> bool:
	if word == base or word == base + "'s":
		return true
	if word in IRREGULAR.get(base, []):
		return true
	if base.length() < 3:
		return false
	if base.ends_with("y") and base[-2] not in "aeiou":
		if word == base.left(-1) + "ies" or word == base.left(-1) + "ied":
			return true
	elif base.ends_with("s") or base.ends_with("x") or base.ends_with("z") or base.ends_with("ch") or base.ends_with("sh"):
		if word == base + "es":
			return true
	elif word == base + "s":
		return true
	if base in NOUN_TERMS:
		return false
	if base.ends_with("e"):
		return word == base + "d" or word == base.left(-1) + "ing"
	if base in DOUBLED_VERBS and (word == base + base[-1] + "ed" or word == base + base[-1] + "ing"):
		return true
	return word == base + "ed" or word == base + "ing"
