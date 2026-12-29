extends RefCounted

## Deterministic parser for isolated QA and the --no-service demonstration path.
## It does not replace server dialogue when the network service is unavailable.
## It only proposes contract actions; the game checks and carries them out.

const MAX_ACTIONS: int = 4
const ACTORS: Array[String] = ["leo", "max"]

var _punctuation: RegEx
var _spaces: RegEx
var _leading_articles: RegEx
var _trailing_one: RegEx


func _init() -> void:
	_punctuation = RegEx.new()
	_punctuation.compile("[^a-z0-9_ ]+")
	_spaces = RegEx.new()
	_spaces.compile("\\s+")
	_leading_articles = RegEx.new()
	_leading_articles.compile("^(?:the|a|an)\\s+")
	_trailing_one = RegEx.new()
	_trailing_one.compile("\\s+ones?$")


## API used by session/core: parse spoken text against the same JSON-safe world
## context used by the online dialogue endpoint.
func parse(text: String, context: Dictionary, pending: Dictionary = {}) -> Dictionary:
	var phrase: String = _normalize(text)
	if phrase.is_empty():
		return _result("Could you say that again?", [], pending, false)
	if phrase in ["hello", "hi", "hey", "good morning", "good afternoon", "good evening"]:
		return _conversation(phrase, context)
	if phrase in ["hello leo", "hello max", "hi leo", "hi max", "hey leo", "hey max"]:
		return _result("Hello, teacher.")

	var addressed_to: String = _addressed_actor(phrase)
	var active_actor: String = str(context.get("active_student", "leo")).to_lower()
	if addressed_to != "" and addressed_to != active_actor and active_actor in ACTORS:
		return _result("I'm %s." % active_actor.capitalize())

	phrase = _strip_address_and_politeness(phrase)
	var intents: Array[Dictionary] = _parse_plan(phrase)
	if not intents.is_empty():
		return _resolve_plan(intents, context)

	if not pending.is_empty() and pending.get("kind", "") == "offline_clarification":
		if _is_cancel(phrase):
			return _result("Okay.")
		return _continue_pending(phrase, context, pending)

	return _conversation(phrase, context)


func _parse_plan(phrase: String) -> Array[Dictionary]:
	var plan: Array[Dictionary] = []
	if phrase.is_empty():
		return plan

	# Preserve the object through natural two-step requests such as:
	# "take the blue box and put it on my desk".
	var bring_chain: Array[String] = _capture(
		phrase,
		"^(?:bring|fetch|carry|get|give|hand|pass) (?:me|us|the teacher) (.+?) (?:and|then) (.+)$"
	)
	if not bring_chain.is_empty():
		var first_brought_object: String = bring_chain[1].strip_edges()
		var second_brought_step: Dictionary = _parse_single(bring_chain[2].strip_edges())
		if not second_brought_step.is_empty():
			var brought_follow_object: String = str(second_brought_step.get("object_text", ""))
			if brought_follow_object in ["", "it", "them", "that", "this", "the same", "the same one"]:
				second_brought_step["object_text"] = first_brought_object
				plan.push_back(_intent("take", first_brought_object))
				plan.push_back(second_brought_step)
				return plan

	var chain: Array[String] = _capture(
		phrase,
		"^(?:take|get|pick up|grab|collect|bring|fetch|carry) (.+?) (?:and|then) (.+)$"
	)
	if not chain.is_empty():
		var first_object: String = chain[1].strip_edges()
		var second: String = chain[2].strip_edges()
		var follow_up: Dictionary = _parse_single(second)
		if not follow_up.is_empty():
			var follow_object: String = str(follow_up.get("object_text", ""))
			if follow_object in ["", "it", "them", "that", "this", "the same", "the same one"]:
				follow_up["object_text"] = first_object
				plan.push_back(_intent("take", first_object))
				plan.push_back(follow_up)
				return plan

	var single: Dictionary = _parse_single(phrase)
	if not single.is_empty():
		plan.push_back(single)
	return plan


func _parse_single(phrase: String) -> Dictionary:
	var found: Array[String]
	if phrase in ["sit", "sit down", "take a seat", "sit at your desk"]:
		return _intent("sit")
	if phrase in ["stand", "stand up", "get up", "rise"]:
		return _intent("stand")
	if phrase in ["next slide", "go to the next slide", "show the next slide", "one more slide"]:
		return _intent("next_slide")
	if phrase in ["previous slide", "go to the previous slide", "go back one slide", "show the last slide"]:
		return _intent("previous_slide")

	found = _capture(phrase, "^(?:take a look|have a look) at (.+)$")
	if not found.is_empty():
		return _intent("look", found[1])

	# Put/place/set the object on a surface or in a corner.
	found = _capture(
		phrase,
		"^(?:put|place|set|leave|drop) (.+?) (on top of|next to|onto|on|in|into|at|by|near|under|beside) (.+)$"
	)
	if not found.is_empty():
		return _intent("place", found[1], found[2] + " " + found[3])

	found = _capture(phrase, "^(?:put|place|set|leave|drop) (.+?) (here|there)$")
	if not found.is_empty():
		return _intent("place", found[1], found[2])

	found = _capture(phrase, "^(?:put|place|set|leave|drop) (.+?) down$")
	if not found.is_empty():
		return _intent("place", found[1], "")

	# Handing and fetching are modelled as take + give/place. The core decides
	# whether the proposed sequence is physically possible.
	found = _capture(phrase, "^(?:bring|fetch|get|carry) (?:me|us|the teacher) (.+)$")
	if not found.is_empty():
		var result: Dictionary = _intent("give", found[1], "teacher")
		result["acquire"] = true
		return result

	found = _capture(phrase, "^(?:give|hand|pass) (?:me|us) (.+)$")
	if not found.is_empty():
		var result: Dictionary = _intent("give", found[1], "teacher")
		result["acquire"] = true
		return result

	found = _capture(phrase, "^(?:bring|fetch|get|carry|take|grab|pick up) (.+?) (?:to|over to|for) (me|us|the teacher)$")
	if not found.is_empty():
		var result: Dictionary = _intent("give", found[1], "teacher")
		result["acquire"] = true
		return result
	found = _capture(phrase, "^(?:bring|fetch|carry) (.+?) (?:here|over here)$")
	if not found.is_empty():
		return _intent("place", found[1], "here")

	found = _capture(phrase, "^(?:bring|fetch|carry) (.+?) (?:to|over to) (leo|max)$")
	if not found.is_empty():
		var result: Dictionary = _intent("give", found[1], found[2])
		result["acquire"] = true
		return result

	found = _capture(phrase, "^(?:give|hand|pass) (.+?) (?:to|over to) (me|us|the teacher|leo|max)$")
	if not found.is_empty():
		var recipient: String = "teacher" if found[2] in ["me", "us", "the teacher"] else found[2]
		var result: Dictionary = _intent("give", found[1], recipient)
		result["acquire"] = true
		return result
	found = _capture(phrase, "^(?:can i|may i) have (.+)$")
	if not found.is_empty():
		var result: Dictionary = _intent("give", found[1], "teacher")
		result["acquire"] = true
		return result
	found = _capture(phrase, "^(?:show me|show us) (.+)$")
	if not found.is_empty():
		return _intent("point", found[1])

	# A box can be brought to a desk without naming an explicit handoff.
	found = _capture(phrase, "^(?:bring|carry|take) (.+?) (?:to|over to) (.+)$")
	if not found.is_empty():
		return _intent("place", found[1], found[2])

	found = _capture(phrase, "^(?:take|get|pick up|grab|collect|hold) (.+)$")
	if not found.is_empty():
		return _intent("take", found[1])
	found = _capture(phrase, "^(?:pick|take) (.+?) up$")
	if not found.is_empty():
		return _intent("take", found[1])

	# Walk/come/move without an object.
	found = _capture(phrase, "^(?:go|walk|move|come) (?:to|over to|towards|toward) (.+)$")
	if not found.is_empty():
		return _intent("move", "", found[1])
	found = _capture(phrase, "^(?:go|walk|move|come) (here|there)$")
	if not found.is_empty():
		return _intent("move", "", found[1])

	# Look, point and turn accept either an item or a named place.
	found = _capture(phrase, "^(?:look|watch) (?:at|toward|towards) (.+)$")
	if not found.is_empty():
		return _intent("look", found[1])
	found = _capture(phrase, "^(?:point|show) (?:at|to|toward|towards) (.+)$")
	if not found.is_empty():
		return _intent("point", found[1])
	found = _capture(phrase, "^turn (?:to|toward|towards|at) (.+)$")
	if not found.is_empty():
		return _intent("turn", found[1])
	found = _capture(phrase, "^(?:turn|rotate) (?:the )?(.+?) around$")
	if not found.is_empty():
		return _intent("turn", found[1])
	found = _capture(phrase, "^(?:turn|rotate) (?:the )?(.+)$")
	if not found.is_empty():
		return _intent("turn", found[1])

	# Container/door actions are offered only when the item explicitly says it
	# can open or close.
	found = _capture(phrase, "^(open|close) (?:the )?(.+)$")
	if not found.is_empty():
		return _intent(found[1], found[2])

	if phrase in ["raise your hand", "put your hand up", "hand up"]:
		return _intent("raise_hand")
	if phrase in ["stop", "stop moving", "wait", "please wait"]:
		return _intent("stop")
	return {}


func _resolve_plan(intents: Array[Dictionary], context: Dictionary) -> Dictionary:
	var actions: Array[Dictionary] = []
	var holding: String = str(context.get("holding", ""))
	var normalized_intents: Array[Dictionary] = intents.duplicate(true)

	for index: int in range(normalized_intents.size()):
		var intent: Dictionary = normalized_intents[index]
		var verb: String = str(intent.get("verb", ""))
		var object_id: String = ""
		var target_id: String = ""

		if verb in ["take", "place", "give", "look", "turn", "point", "open", "close"]:
			var object_ref: String = str(intent.get("object_text", ""))
			var object_result: Dictionary = _resolve_entity(object_ref, "items", context, verb)
			if verb in ["look", "turn", "point", "open", "close"]:
				object_result = _resolve_entity(object_ref, "things", context, verb)
			if verb in ["take", "place", "give", "look", "turn", "point"] and holding != "" and _is_held_pronoun(object_ref):
				object_result = {"ok": true, "id": holding}
			# Later steps in a compound request refer to the object selected in an
			# earlier step. Use the simulated hand, not only the original context.
			if not bool(object_result.get("ok", false)) and holding != "" and verb in ["place", "give", "turn", "look", "point"]:
				var options: Array[String] = _string_array(object_result.get("choices", []))
				if options.has(holding):
					object_result = {"ok": true, "id": holding}
			if not bool(object_result.get("ok", false)):
				if verb in ["open", "close"]:
					return _result("That does not open.")
				return _ask_pending(
					str(object_result.get("question", "Which one?")),
					normalized_intents, index, "object", object_result.get("choices", [])
				)
			object_id = str(object_result.get("id", ""))
			intent["object_text"] = object_id
			normalized_intents[index] = intent

		if verb in ["place", "move"]:
			var target_ref: String = str(intent.get("target_text", ""))
			var target_result: Dictionary = _resolve_entity(target_ref, "targets", context, verb)
			if not bool(target_result.get("ok", false)):
				return _ask_pending(
					str(target_result.get("question", "Where?")),
					normalized_intents, index, "target", target_result.get("choices", [])
				)
			target_id = str(target_result.get("id", ""))
			if verb == "place":
				var place_target: Dictionary = _entry_by_id(context, target_id, "targets")
				if not bool(place_target.get("placeable", false)):
					return _result("I can't put it there.")
			intent["target_text"] = target_id
			normalized_intents[index] = intent
		elif verb == "give":
			var target_ref: String = str(intent.get("target_text", ""))
			if target_ref in ["teacher", "leo", "max"]:
				target_id = target_ref
			else:
				var recipient: Dictionary = _resolve_entity(target_ref, "people", context, verb)
				if not bool(recipient.get("ok", false)):
					return _ask_pending("Who should I give it to?", normalized_intents, index, "target", [])
				target_id = str(recipient.get("id", ""))
			intent["target_text"] = target_id
			normalized_intents[index] = intent

		if verb == "open" or verb == "close":
			var item_info: Dictionary = _entry_by_id(context, object_id, "things")
			if not bool(item_info.get("openable", false)):
				return _result("That does not open.")

		if verb == "take":
			if holding == object_id:
				continue
			var holder: String = _holder_for(context, object_id)
			if holder == "teacher":
				return _result("You are holding it. Please put it down.")
			var active_actor: String = str(context.get("active_student", "leo"))
			if holder in ACTORS and holder != active_actor:
				return _result("%s has it." % holder.capitalize())
			if holding != "":
				return _result("I am holding something else.")
			actions.push_back(_action("take", object_id, ""))
			holding = object_id
		elif verb == "place":
			if holding != object_id:
				if holding != "":
					return _result("I am holding something else.")
				actions.push_back(_action("take", object_id, ""))
				holding = object_id
			actions.push_back(_action("place", object_id, target_id))
			holding = ""
		elif verb == "give":
			if holding != object_id:
				if holding != "":
					return _result("I am holding something else.")
				actions.push_back(_action("take", object_id, ""))
				holding = object_id
			actions.push_back(_action("give", object_id, target_id))
			holding = ""
		elif verb in ["look", "turn", "point", "open", "close"]:
			actions.push_back(_action(verb, object_id, ""))
		elif verb in ["move", "sit", "stand", "raise_hand", "next_slide", "previous_slide", "stop"]:
			actions.push_back(_action(verb, "", target_id))

		if actions.size() > MAX_ACTIONS:
			return _result("Let's do one thing at a time.")

	return _result("Okay.", actions)


func _continue_pending(phrase: String, context: Dictionary, pending: Dictionary) -> Dictionary:
	var intents: Array[Dictionary] = []
	var raw_intents: Variant = pending.get("intents", [])
	if raw_intents is Array:
		for value: Variant in raw_intents:
			if value is Dictionary:
				intents.push_back(value.duplicate(true))
	if intents.is_empty():
		return _result("Could you say that again?")

	var index: int = int(pending.get("index", 0))
	if index < 0 or index >= intents.size():
		return _result("Could you say that again?")
	var slot: String = str(pending.get("slot", "object"))
	var answer: String = _clean_answer(phrase)
	var choices: Array[String] = _string_array(pending.get("choices", []))
	var intent: Dictionary = intents[index]
	var domain: String = "items" if slot == "object" else "targets"
	if slot == "target" and str(intent.get("verb", "")) == "give":
		domain = "people"

	var selected: Dictionary = _resolve_entity(answer, domain, context, str(intent.get("verb", "")), choices)
	if not bool(selected.get("ok", false)):
		return _ask_pending(
			str(selected.get("question", pending.get("question", "Which one?"))),
			intents,
			index,
			slot,
			selected.get("choices", choices)
		)

	if slot == "object":
		intent["object_text"] = str(selected.get("id", ""))
	else:
		intent["target_text"] = str(selected.get("id", ""))
	intents[index] = intent
	return _resolve_plan(intents, context)


func _resolve_entity(reference: String, domain: String, context: Dictionary, verb: String, choices: Array[String] = []) -> Dictionary:
	var effective_reference: String = reference
	if domain == "targets" and verb == "place":
		var location_only: String = _location_query(reference)
		if not location_only.is_empty():
			effective_reference = location_only
	var query: String = _clean_reference(effective_reference)
	var entries: Array[Dictionary] = _entries_for(context, domain)
	var ids: Array[String] = []

	if domain == "people":
		for person: String in ["teacher", "leo", "max"]:
			if _alias_matches(query, person) or query == person:
				ids.push_back(person)
	else:
		var exact_ids: Array[String] = []
		var loose_ids: Array[String] = []
		for entry: Dictionary in entries:
			var identifier: String = str(entry.get("id", ""))
			if identifier.is_empty():
				continue
			if domain == "targets" and verb == "place" and not bool(entry.get("placeable", false)):
				continue
			if domain == "things" and verb in ["open", "close"] and not bool(entry.get("openable", false)):
				continue
			if _entry_exact_matches(query, entry, domain):
				if not exact_ids.has(identifier):
					exact_ids.push_back(identifier)
			elif _entry_matches(query, entry, domain):
				if not loose_ids.has(identifier):
					loose_ids.push_back(identifier)
		ids = exact_ids if not exact_ids.is_empty() else loose_ids

	# A deictic reference should use the current mouse aim/selection when it
	# points to a compatible object. An explicit colour/name still has priority.
	var pointer_id: String = _pointer_id(context)
	if domain != "people" and pointer_id != "":
		var deictic: bool = _is_deictic(reference)
		var descriptor: String = _descriptor(reference)
		var pointer_info: Dictionary = _entry_by_id(context, pointer_id, domain)
		if not pointer_info.is_empty():
			if ids.has(pointer_id) and deictic and (descriptor.is_empty() or descriptor in ["corner", "box", "desk", "item", "thing"] or _entry_matches(descriptor, pointer_info, domain)):
				ids = [pointer_id]
			elif deictic and descriptor.is_empty():
				ids = [pointer_id]
			elif deictic and descriptor in ["corner", "box", "desk", "item", "thing"]:
				if _entry_matches(descriptor, pointer_info, domain):
					ids = [pointer_id]
			elif deictic and _entry_matches(descriptor, pointer_info, domain):
				ids = [pointer_id]

	if ids.is_empty() and domain != "people" and _is_deictic(reference) and pointer_id != "":
		var pointed_entry: Dictionary = _entry_by_id(context, pointer_id, domain)
		var pointed_choices_match: bool = choices.is_empty() or choices.has(pointer_id)
		var descriptor: String = _descriptor(reference)
		var selection_word: bool = descriptor.is_empty() or descriptor.contains("left") or descriptor.contains("right") or descriptor.begins_with("one ")
		if not pointed_entry.is_empty() and pointed_choices_match and selection_word:
			ids = [pointer_id]

	if ids.size() > 1:
		var ordinal: int = _ordinal_choice(reference, choices)
		if ordinal >= 0 and ordinal < choices.size() and ids.has(choices[ordinal]):
			ids = [choices[ordinal]]

	if ids.size() > 1 and verb in ["place", "give", "turn", "look", "point"]:
		var held: String = str(context.get("holding", ""))
		if held != "" and ids.has(held):
			ids = [held]

	if domain == "targets":
		var corner_candidates: Array[String] = ids.duplicate()
		if corner_candidates.is_empty() and not choices.is_empty():
			corner_candidates = choices.duplicate()
		if corner_candidates.is_empty():
			for entry: Dictionary in _entries_for(context, "targets"):
				var identifier: String = str(entry.get("id", ""))
				if str(entry.get("kind", "")).to_lower() == "corner" or identifier.begins_with("corner_"):
					corner_candidates.push_back(identifier)
		var spatial: Array[String] = _resolve_corner_relation(reference, context, corner_candidates)
		if not spatial.is_empty():
			ids = spatial

	if ids.size() == 1:
		return {"ok": true, "id": ids[0]}

	var question: String = "Which one?"
	if domain == "targets":
		question = _target_question(reference, entries, ids)
	elif domain == "people":
		question = "Who should I give it to?"
	return {"ok": false, "question": question, "choices": ids}


func _entries_for(context: Dictionary, domain: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if domain == "items" or domain == "things":
		result.append_array(_read_entries(context.get("items", [])))
	if domain == "targets" or domain == "things":
		result.append_array(_read_entries(context.get("targets", [])))
	if domain == "targets" or domain == "things":
		result.append_array(_read_entries(context.get("students", [])))
	return result


func _read_entries(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if value is Array:
		for item: Variant in value:
			if item is Dictionary:
				result.push_back(item)
	elif value is Dictionary:
		for key: Variant in value.keys():
			var item: Variant = value[key]
			if item is Dictionary:
				var entry: Dictionary = item.duplicate(true)
				if not entry.has("id"):
					entry["id"] = str(key)
				result.push_back(entry)
	return result


func _entry_by_id(context: Dictionary, identifier: String, domain: String) -> Dictionary:
	if domain == "people":
		return {"id": identifier, "label": identifier}
	for entry: Dictionary in _entries_for(context, domain):
		if str(entry.get("id", "")) == identifier:
			return entry
	return {}


func _entry_matches(query: String, entry: Dictionary, domain: String) -> bool:
	if query.is_empty():
		return false
	for alias: String in _aliases(entry, domain):
		if _alias_matches(query, alias):
			return true
	return false


func _entry_exact_matches(query: String, entry: Dictionary, domain: String) -> bool:
	if query.is_empty():
		return false
	for alias: String in _aliases(entry, domain):
		if _clean_reference(alias) == query:
			return true
	return false


func _aliases(entry: Dictionary, domain: String) -> Array[String]:
	var aliases: Array[String] = []
	for field: String in ["id", "label", "name", "kind", "type", "surface"]:
		var value: Variant = entry.get(field, "")
		if value is String and not str(value).is_empty():
			aliases.push_back(str(value))
	var raw_aliases: Variant = entry.get("aliases", [])
	if raw_aliases is String:
		aliases.push_back(raw_aliases)
	elif raw_aliases is Array:
		for alias: Variant in raw_aliases:
			if alias is String:
				aliases.push_back(alias)

	var identifier: String = str(entry.get("id", "")).to_lower()
	if identifier != "":
		aliases.push_back(identifier.replace("_", " "))
		aliases.append_array(_built_in_aliases(identifier, domain))
	return aliases


func _built_in_aliases(identifier: String, domain: String) -> Array[String]:
	var result: Array[String] = []
	match identifier:
		"blue_box":
			result = ["blue box", "blue", "box"]
		"red_box":
			result = ["red box", "red", "box"]
		"teacher_desk":
			result = ["my desk", "teacher desk", "teacher's desk", "desk"]
		"board":
			result = ["whiteboard", "class board", "the board"]
		"board_chip":
			result = ["arduino", "arduino board", "control board"]
		"cube":
			result = ["cube", "block", "small cube"]
		"door":
			result = ["door", "classroom door"]
		"window":
			result = ["window", "the window"]
		"battery":
			result = ["battery", "cell"]
		"wheel":
			result = ["wheel", "robot wheel"]
		"motor":
			result = ["motor", "robot motor"]
		"corner_1":
			result = ["corner one", "first corner", "corner 1"]
		"corner_2":
			result = ["corner two", "second corner", "corner 2"]
		"corner_3":
			result = ["corner three", "third corner", "corner 3"]
		"corner_4":
			result = ["corner four", "fourth corner", "corner 4"]
	return result


func _alias_matches(query: String, alias: String) -> bool:
	var clean_query: String = _clean_reference(query)
	var clean_alias: String = _clean_reference(alias)
	if clean_query.is_empty() or clean_alias.is_empty():
		return false
	if clean_query == clean_alias:
		return true
	var query_words: PackedStringArray = clean_query.split(" ", false)
	var alias_words: PackedStringArray = clean_alias.split(" ", false)
	var all_query_words: bool = true
	for word: String in query_words:
		if not alias_words.has(word):
			all_query_words = false
			break
	return all_query_words


func _resolve_corner_relation(reference: String, context: Dictionary, matched: Array[String]) -> Array[String]:
	var clean: String = _clean_reference(reference)
	var all_corner_matches: bool = not matched.is_empty()
	for identifier: String in matched:
		var is_corner: bool = identifier.begins_with("corner_")
		for entry: Dictionary in _entries_for(context, "targets"):
			if str(entry.get("id", "")) == identifier and str(entry.get("kind", "")).to_lower() == "corner":
				is_corner = true
				break
		if not is_corner:
			all_corner_matches = false
			break
	if not clean.contains("corner") and not all_corner_matches:
		return []
	var anchor: String = ""
	for marker: String in ["next to ", "near ", "by "]:
		var position: int = clean.find(marker)
		if position >= 0:
			anchor = clean.substr(position + marker.length()).strip_edges()
			break
	if anchor.is_empty():
		return []
	var anchors: Array[String] = []
	for entry: Dictionary in _entries_for(context, "things"):
		if _entry_matches(anchor, entry, "things"):
			var identifier: String = str(entry.get("id", ""))
			if identifier != "":
				anchors.push_back(identifier)
	if anchors.size() != 1:
		return []
	var anchor_entry: Dictionary = _entry_by_id(context, anchors[0], "things")
	var anchor_position: Vector3 = _entry_position(anchor_entry)
	if not anchor_position.is_finite():
		return []
	var corners: Array[Dictionary] = []
	for entry: Dictionary in _entries_for(context, "targets"):
		var identifier: String = str(entry.get("id", ""))
		if str(entry.get("kind", "")).to_lower() == "corner" or identifier.begins_with("corner_"):
			corners.push_back(entry)
	var best: float = INF
	var winners: Array[String] = []
	for corner: Dictionary in corners:
		var position: Vector3 = _entry_position(corner)
		if not position.is_finite():
			continue
		var distance: float = Vector2(position.x, position.z).distance_squared_to(Vector2(anchor_position.x, anchor_position.z))
		var identifier: String = str(corner.get("id", ""))
		if distance + 0.0001 < best:
			best = distance
			winners = [identifier]
		elif absf(distance - best) <= 0.0001:
			winners.push_back(identifier)
	return winners


func _target_question(reference: String, entries: Array[Dictionary], ids: Array[String]) -> String:
	var is_corner: bool = _clean_reference(reference).contains("corner")
	if ids.size() > 1:
		is_corner = true
		for identifier: String in ids:
			var matched: bool = false
			for entry: Dictionary in entries:
				if str(entry.get("id", "")) == identifier and (str(entry.get("kind", "")).to_lower() == "corner" or identifier.begins_with("corner_")):
					matched = true
					break
			if not matched:
				is_corner = false
				break
	if is_corner:
		return "Which corner?"
	if _clean_reference(reference).contains("desk"):
		return "Which desk?"
	return "Where?"


func _ordinal_choice(reference: String, choices: Array[String]) -> int:
	var phrase: String = _clean_reference(reference)
	if phrase.contains("first") or phrase == "one":
		return 0
	if phrase.contains("second") or phrase == "two":
		return 1
	if phrase.contains("third") or phrase == "three":
		return 2
	if phrase.contains("fourth") or phrase == "four":
		return 3
	return -1


func _pointer_id(context: Dictionary) -> String:
	for key: String in ["pointed", "selected"]:
		var value: Variant = context.get(key, "")
		if value is Dictionary:
			value = value.get("id", "")
		var identifier: String = str(value)
		if identifier != "" and identifier != "null":
			return identifier
	return ""


func _holder_for(context: Dictionary, identifier: String) -> String:
	for entry: Dictionary in _entries_for(context, "items"):
		if str(entry.get("id", "")) == identifier:
			return str(entry.get("holder", ""))
	return ""


func _entry_position(entry: Dictionary) -> Vector3:
	var raw: Variant = entry.get("position", Vector3.INF)
	if raw is Vector3:
		return raw
	if raw is Array and raw.size() >= 3:
		return Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
	return Vector3.INF


func _intent(verb: String, object_text: String = "", target_text: String = "") -> Dictionary:
	return {"verb": verb, "object_text": object_text.strip_edges(), "target_text": target_text.strip_edges()}


func _action(verb: String, object_id: String, target_id: String) -> Dictionary:
	return {"verb": verb, "object": object_id, "target": target_id}


func _ask_pending(question: String, intents: Array[Dictionary], index: int, slot: String, choices: Variant) -> Dictionary:
	var choice_ids: Array[String] = _string_array(choices)
	var saved: Dictionary = {
		"kind": "offline_clarification",
		"intents": intents.duplicate(true),
		"index": index,
		"slot": slot,
		"missing": slot,
		"choices": choice_ids,
		"question": question,
	}
	return {"reply": question, "actions": [], "pending": saved, "understood": true}


func _result(reply: String, actions: Array[Dictionary] = [], pending_value: Dictionary = {}, understood: bool = true) -> Dictionary:
	return {"reply": reply, "actions": actions, "pending": pending_value, "understood": understood}


func _conversation(phrase: String, context: Dictionary) -> Dictionary:
	# Diagram labels are part of the authored scene, so the no-service
	# test fixture can answer these without an image recognition service.
	var page: Dictionary = context.get("slide", {})
	if page.get("active", false) and page.has("pointer") and page.has("detail"):
		if phrase in ["what am i pointing at", "what am i pointing to", "what is this", "what is that", "what is inside this circle"]:
			return _result("It's %s." % page.detail)
	# The --no-service classroom fixture reads the same simulated instrument.
	var air: Dictionary = context.get("room_air", {})
	if air.is_empty():
		for target in context.get("targets", []):
			if target is Dictionary and target.get("id") == "window":
				air = {"draft": target.get("open", false)}
	if phrase in ["are you cold", "is it cold", "is it cold here", "is it cold in here", "do you feel cold"]:
		return _result("Yes, I feel cold." if int(air.get("temperature_c", 23)) <= 19 else "No, I'm fine.")
	if phrase in ["how is the air", "is there a draft", "is there a draught", "feel a breeze"]:
		return _result("I feel a breeze." if air.get("draft", false) else "The air is still.")
	if phrase in ["what is the temperature", "what's the temperature", "whats the temperature", "how warm is it"]:
		return _result("It's %d degrees." % int(air.get("temperature_c", 23)))
	if phrase.begins_with("good morning "):
		return _result("Good morning, teacher.")
	if phrase.begins_with("good afternoon "):
		return _result("Good afternoon, teacher.")
	if phrase.begins_with("good evening "):
		return _result("Good evening, teacher.")
	if phrase.begins_with("hello ") or phrase.begins_with("hi ") or phrase.begins_with("hey "):
		return _result("Hello, teacher.")
	if phrase in ["hello", "hi", "hey", "good morning", "good afternoon", "good evening"]:
		if phrase == "good morning":
			return _result("Good morning, teacher.")
		if phrase == "good afternoon":
			return _result("Good afternoon, teacher.")
		return _result("Hello, teacher.")
	if phrase in ["thank you", "thanks", "thank you very much", "thanks a lot"]:
		return _result("You're welcome.")
	if phrase in ["good job", "well done", "nice work"]:
		return _result("Thank you.")
	if phrase in ["how are you", "are you okay", "are you all right"]:
		return _result("I'm okay, thank you.")
	if phrase in ["are you ready", "are you ready to start"]:
		return _result("Yes, I'm ready.")
	if phrase in ["do you understand", "do you understand me"]:
		return _result("Yes, I understand.")
	if phrase in ["can you help me", "can you help", "will you help me", "help me", "help"]:
		return _result("Yes, I can help.")
	if phrase in ["i do not know", "i don't know", "i am not sure", "i'm not sure"]:
		return _result("That's okay. Take your time.")
	if phrase in ["repeat", "repeat that", "repeat it", "say that again", "can you repeat that", "repeat please"]:
		return _result("Could you say that again?")
	if phrase in ["what can you do", "what can you help with"]:
		return _result("I can help with the robot.")
	if phrase in ["what is your name", "what's your name", "who are you"]:
		var actor_name: String = str(context.get("active_student", "leo")).capitalize()
		return _result("I am %s." % actor_name)
	if phrase in ["do you like robots", "do you like robot class"]:
		return _result("Yes, I like robots.")
	if phrase in ["what do you like", "what is your favorite thing"]:
		return _result("I like making robots.")
	if phrase in ["what are you making", "what are we making", "what are we building"]:
		return _result("We are making a robot.")
	if phrase in ["is this a robot", "is that a robot", "is it a robot"]:
		var pointed: String = _pointer_id(context).to_lower()
		if pointed.contains("robot"):
			return _result("Yes, it is.")
		return _result("I am not sure. Can you tell me?")
	if phrase in ["what are we doing", "what are we doing today", "what is our lesson today"]:
		var slide: Variant = context.get("slide", {})
		if slide is Dictionary and bool(slide.get("active", false)):
			return _result("We are learning about the robot.")
		return _result("We are learning about robots.")
	if phrase in ["what do you want to do", "what should we do"]:
		return _result("I want to build a robot.")
	if phrase in ["what do you see", "what can you see", "what is this", "what is that", "what is it", "what do you see here"]:
		return _describe_pointed(context)
	if phrase in ["what do you call this", "what is this called", "what do you call that", "what is that called"]:
		return _describe_pointed(context)
	if phrase in ["what are you holding", "what do you have"]:
		return _describe_holding(context)
	var box_question := _capture(phrase, "^(who has|who is holding|do you have|are you holding) (?:the )?(blue|red) (?:parts )?(?:box|one)(?: now)?$")
	if not box_question.is_empty():
		var holder := _holder_for(context, box_question[2] + "_box")
		var mine := holder == str(context.get("active_student", "leo"))
		if not box_question[1].begins_with("who"):
			return _result("Yes, I have it." if mine else "No, I don't.")
		if mine:
			return _result("I have it.")
		if holder in ACTORS:
			return _result("%s has it." % holder.capitalize())
		return _result("You have it." if holder == "teacher" else "No one is holding it.")
	if phrase in ["what happened", "what is wrong", "what went wrong"]:
		return _event_reply(context)
	if phrase.begins_with("what is inside ") or phrase.begins_with("what is in the box") or (phrase.begins_with("what is in ") and phrase.contains("box")):
		return _result("There are robot parts inside.")

	if phrase.begins_with("what does ") and (phrase.ends_with(" do") or phrase.contains(" do ")):
		return _explain_object(phrase, context)
	if phrase.begins_with("what is ") and (phrase.contains(" for") or phrase.contains(" used for")):
		return _explain_object(phrase, context)
	if phrase.begins_with("what is on ") or phrase.begins_with("what is in "):
		return _describe_surface(phrase, context)
	if phrase.begins_with("what do we need ") or phrase.begins_with("what do we use ") or phrase.begins_with("what do you need "):
		return _explain_object(phrase, context)
	if phrase.begins_with("what is "):
		return _explain_object(phrase, context)
	if phrase.begins_with("can you explain ") or phrase.begins_with("could you explain ") or phrase.begins_with("explain ") or phrase.begins_with("describe "):
		return _explain_object(phrase, context)
	if phrase.begins_with("tell me "):
		return _explain_object(phrase, context)
	if phrase.begins_with("where is ") or phrase.begins_with("where are "):
		return _where_object(phrase, context)
	if phrase in ["yes", "yes please", "okay", "ok", "all right", "alright"]:
		return _result("Okay.")
	if phrase in ["no", "no thank you", "not now"]:
		return _result("All right.")

	return _result("Could you say that again?", [], {}, false)


func _describe_pointed(context: Dictionary) -> Dictionary:
	var identifier: String = _pointer_id(context)
	if identifier == "":
		return _result("Can you point at it?")
	if identifier in ACTORS:
		return _result("It's %s." % identifier.capitalize())
	var entry: Dictionary = _entry_by_id(context, identifier, "things")
	if entry.is_empty():
		return _result("Can you point at it?")
	var label: String = _display_name(entry)
	if label.is_empty():
		return _result("I see it.")
	return _result("It's %s." % _article(label))


func _describe_holding(context: Dictionary) -> Dictionary:
	var identifier: String = str(context.get("holding", ""))
	if identifier.is_empty():
		return _result("I am not holding anything.")
	var entry: Dictionary = _entry_by_id(context, identifier, "items")
	var label: String = _display_name(entry)
	if label.is_empty():
		label = identifier.replace("_", " ")
	return _result("I am holding %s." % _article(label))


func _explain_object(phrase: String, context: Dictionary) -> Dictionary:
	var object_id: String = ""
	var entries: Array[Dictionary] = _entries_for(context, "items")
	for entry: Dictionary in entries:
		for alias: String in _aliases(entry, "items"):
			var clean_alias: String = _clean_reference(alias)
			if clean_alias != "" and phrase.contains(clean_alias):
				object_id = str(entry.get("id", ""))
				break
		if object_id != "":
			break
	if object_id == "":
		var pointer_id: String = _pointer_id(context)
		if pointer_id != "":
			object_id = pointer_id
	if object_id == "":
		object_id = str(context.get("holding", ""))
	var identifier: String = object_id.to_lower()
	if identifier.contains("battery") or identifier.contains("cell"):
		return _result("It gives power to the robot.")
	if identifier.contains("motor"):
		return _result("It makes the wheel turn.")
	if identifier.contains("wheel"):
		return _result("It helps the robot move.")
	if identifier.contains("board_chip") or identifier.contains("arduino"):
		return _result("It controls the robot.")
	if identifier.contains("sensor"):
		return _result("It helps the robot sense things.")
	if identifier.contains("wire") or identifier.contains("cable"):
		return _result("It connects the parts.")
	if identifier.contains("box"):
		return _result("It can hold our parts.")
	if identifier.contains("robot") or identifier == "cube":
		return _result("It can move and carry things.")
	return _result("I'm not sure. Can you tell me?")


func _where_object(phrase: String, context: Dictionary) -> Dictionary:
	var reference: String = phrase.trim_prefix("where is ").trim_prefix("where are ").strip_edges()
	var found: Dictionary = _resolve_entity(reference, "items", context, "look")
	if not bool(found.get("ok", false)):
		return _result("I can't see it.")
	var entry: Dictionary = _entry_by_id(context, str(found.get("id", "")), "items")
	var holder: String = str(entry.get("holder", ""))
	if holder != "":
		if holder == str(context.get("active_student", "leo")):
			return _result("I am holding it.")
		if holder == "teacher":
			return _result("The teacher has it.")
		if holder in ACTORS:
			return _result("%s has it." % holder.capitalize())
	var surface: String = str(entry.get("surface", ""))
	if surface != "":
		var target: Dictionary = _entry_by_id(context, surface, "targets")
		var label: String = _display_name(target)
		if label == "":
			label = surface.replace("_", " ")
		return _result("It's on the %s." % label.to_lower())
	return _result("It's over there.")


func _describe_surface(phrase: String, context: Dictionary) -> Dictionary:
	var surface_ref: String = ""
	if phrase.begins_with("what is on "):
		surface_ref = phrase.trim_prefix("what is on ").strip_edges()
	else:
		surface_ref = phrase.trim_prefix("what is in ").strip_edges()
	var target_result: Dictionary = _resolve_entity(surface_ref, "targets", context, "look")
	if not bool(target_result.get("ok", false)):
		return _result("Can you show me the place?")
	var surface_id: String = str(target_result.get("id", ""))
	var labels: Array[String] = []
	for entry: Dictionary in _entries_for(context, "items"):
		if str(entry.get("surface", "")) == surface_id and str(entry.get("holder", "")) == "":
			var name: String = _display_name(entry)
			if name != "":
				labels.push_back(name.to_lower())
	if labels.is_empty():
		return _result("I don't see anything there.")
	if labels.size() == 1:
		return _result("I see %s." % _article(labels[0]))
	return _result("I see some parts there.")


func _event_reply(context: Dictionary) -> Dictionary:
	var events: Variant = context.get("events", context.get("recent_events", []))
	if events is Array and not events.is_empty():
		var last: Variant = events[events.size() - 1]
		if last is Dictionary:
			var message: String = str(last.get("message", ""))
			if not message.is_empty():
				return _result(message)
	return _result("I'm not sure yet.")


func _display_name(entry: Dictionary) -> String:
	var label: String = str(entry.get("label", entry.get("name", ""))).strip_edges()
	if label.is_empty():
		label = str(entry.get("id", "")).replace("_", " ")
	return label


func _article(label: String) -> String:
	var clean: String = label.strip_edges().to_lower()
	if clean.begins_with("a ") or clean.begins_with("an ") or clean.begins_with("the "):
		return clean
	var first: String = clean.split(" ", false)[0] if not clean.is_empty() else "it"
	return ("an " if first.begins_with("a") or first.begins_with("e") or first.begins_with("i") or first.begins_with("o") or first.begins_with("u") else "a ") + clean


func _addressed_actor(phrase: String) -> String:
	var words: PackedStringArray = phrase.split(" ", false)
	if words.size() > 0 and words[0] in ACTORS:
		return words[0]
	if words.size() > 1 and words[0] == "hey" and words[1] in ACTORS:
		return words[1]
	return ""


func _strip_address_and_politeness(phrase: String) -> String:
	var words: PackedStringArray = phrase.split(" ", false)
	while words.size() > 1 and words[0] in ["hey", "hi", "hello", "leo", "max", "please"]:
		words.remove_at(0)
	var clean: String = " ".join(words).strip_edges()
	var prefixes: Array[String] = [
		"would you please ", "could you please ", "can you please ", "will you please ",
		"would you mind ", "would you ", "could you ", "can you ", "will you ", "please ",
		"i want you to ", "i need you to ", "please, "
	]
	var changed: bool = true
	while changed:
		changed = false
		for prefix: String in prefixes:
			if clean.begins_with(prefix):
				clean = clean.trim_prefix(prefix).strip_edges()
				if prefix == "would you mind ":
					for pair: Array in [["taking ", "take "], ["getting ", "get "], ["bringing ", "bring "], ["giving ", "give "], ["putting ", "put "], ["placing ", "place "], ["moving ", "move "]]:
						if clean.begins_with(str(pair[0])):
							clean = str(pair[1]) + clean.trim_prefix(str(pair[0]))
							break
				changed = true
				break
	if clean.ends_with(" please"):
		clean = clean.trim_suffix(" please").strip_edges()
	return clean


func _clean_answer(phrase: String) -> String:
	var clean: String = phrase.strip_edges()
	for prefix: String in ["no, ", "no ", "yes, ", "i mean ", "it is ", "it's ", "the one is ", "the one "]:
		if clean.begins_with(prefix):
			clean = clean.trim_prefix(prefix).strip_edges()
	return clean


func _clean_reference(reference: String) -> String:
	var clean: String = _normalize(reference)
	clean = _leading_articles.sub(clean, "", true).strip_edges()
	for deictic: String in ["this ", "that ", "these ", "those "]:
		if clean.begins_with(deictic):
			clean = clean.trim_prefix(deictic).strip_edges()
			break
	clean = _trailing_one.sub(clean, "", true).strip_edges()
	if clean == "one":
		clean = ""
	var words: PackedStringArray = clean.split(" ", false)
	for index: int in range(words.size()):
		var word: String = words[index]
		if word == "boxes":
			words[index] = "box"
		elif word.ends_with("ies") and word.length() > 3:
			words[index] = word.left(word.length() - 3) + "y"
		elif word.ends_with("s") and not word.ends_with("ss") and word not in ["this", "his", "is", "was"] and word.length() > 3:
			words[index] = word.left(word.length() - 1)
	clean = " ".join(words).strip_edges()
	return clean


func _descriptor(reference: String) -> String:
	var clean: String = _clean_reference(reference)
	var words: PackedStringArray = clean.split(" ", false)
	var kept: Array[String] = []
	for word: String in words:
		if word not in ["this", "that", "these", "those", "it", "them", "one", "here", "there", "please", "in", "into", "on", "onto", "top", "of", "at", "by", "near", "next", "to", "under", "beside"]:
			kept.push_back(word)
	return " ".join(kept).strip_edges()


func _location_query(reference: String) -> String:
	var clean: String = _normalize(reference)
	for prefix: String in ["on top of ", "next to ", "beside ", "under ", "onto ", "into ", "near ", "by ", "on ", "in ", "at "]:
		if clean.begins_with(prefix):
			return clean.trim_prefix(prefix).strip_edges()
	return clean


func _is_deictic(reference: String) -> bool:
	var clean: String = _normalize(reference)
	var words: PackedStringArray = clean.split(" ", false)
	for word: String in ["this", "that", "these", "those", "it", "them", "here", "there", "one"]:
		if words.has(word):
			return true
	return false


func _is_held_pronoun(reference: String) -> bool:
	return _clean_reference(reference) in ["it", "them", "that", "this", "one", "same", "the same"]


func _is_cancel(phrase: String) -> bool:
	return phrase in ["never mind", "forget it", "cancel", "no", "leave it", "stop"]


func _string_array(value: Variant) -> Array[String]:
	var result: Array[String] = []
	if value is Array:
		for item: Variant in value:
			if item is String and not str(item).is_empty():
				result.push_back(str(item))
	return result


func _capture(text: String, expression: String) -> Array[String]:
	var regex: RegEx = RegEx.new()
	var error: Error = regex.compile(expression)
	if error != OK:
		return []
	var found: RegExMatch = regex.search(text)
	if found == null:
		return []
	var result: Array[String] = []
	for index: int in range(found.get_group_count() + 1):
		result.push_back(found.get_string(index))
	return result


func _normalize(text: String) -> String:
	var clean: String = text.to_lower().replace("’", "'").strip_edges()
	var replacements: Dictionary = {
		"can't": "cannot", "couldn't": "could not", "wouldn't": "would not", "shouldn't": "should not",
		"don't": "do not", "doesn't": "does not", "didn't": "did not", "isn't": "is not", "aren't": "are not",
		"i'm": "i am", "you're": "you are", "we're": "we are", "it's": "it is", "what's": "what is", "who's": "who is",
		"that's": "that is", "there's": "there is", "here's": "here is", "i've": "i have", "we've": "we have",
	}
	for contraction: String in replacements.keys():
		clean = clean.replace(contraction, str(replacements[contraction]))
	clean = _punctuation.sub(clean, " ", true)
	clean = _spaces.sub(clean, " ", true).strip_edges()
	return clean
