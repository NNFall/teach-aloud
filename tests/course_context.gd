extends SceneTree

const Context = preload("res://scripts/course_context.gd")
const Lexicon = preload("res://scripts/course_lexicon.gd")
const Bank = preload("res://scripts/course_situations.gd").BANK

# Each pair uses the target word in both answers; only the first fits the
# additional context. These are lexical checks, not a full grammar judge.
const CASES := [
	["window", 1, "A big window", "A window"],
	["window", 1, "A large window", "A window"],
	["window", 2, "Is the window open?", "Is the window shut?"],
	["door", 1, "Open the door", "Door please"],
	["door", 2, "Is the door shut?", "Is the door open?"],
	["battery", 1, "I need a battery", "My battery"],
	["battery", 2, "Does the motor need a battery?", "Do you need a battery?"],
	["battery", 2, "Does it need a battery?", "Do you need a battery?"],
	["printer", 1, "Is there a printer nearby?", "Is there a printer?"],
	["printer", 1, "Is there a printer in this room?", "Is there a printer?"],
	["printer", 2, "Will we need a printer?", "Is this a printer?"],
	["printer", 2, "Will we use a printer?", "Is this a printer?"],
	["button", 1, "Does it have a button?", "The button"],
	["button", 2, "What is the button for?", "This button"],
	["tool", 1, "I need a tool", "A tool"],
	["tool", 2, "Which tool do you need?", "Do you have a tool?"],
	["screen", 1, "Does the laptop have a screen?", "Where is the screen?"],
	["screen", 1, "Does it have a screen?", "Where is the screen?"],
	["screen", 2, "Can you see the screen?", "Is this a screen?"],
	["small", 1, "Is the box small?", "Small, please"],
	["small", 1, "Is it small?", "Small, please"],
	["small", 2, "Is the motor small?", "It is small"],
	["big", 1, "Is the room big?", "It is big"],
	["big", 1, "Is it big?", "It is big"],
	["big", 2, "Is the desk big?", "It is big"],
	["corner", 1, "Is there anything in the corner?", "Is this the corner?"],
	["corner", 2, "Put the box in this corner", "The corner is here"],
	["cardboard box", 1, "Is there a cardboard box?", "This cardboard box"],
	["cardboard box", 2, "Do you need a cardboard box?", "Is that a cardboard box?"],
	["team", 2, "Are you ready to work as a team?", "Do you have a team?"],
	["room", 1, "Is the room large?", "Is that a room?"],
	["room", 2, "Are you comfortable in this room?", "Is this the room?"],
	["question", 1, "I have a question", "My question"],
	["question", 2, "Any questions?", "Is it a question?"],
	["answer", 1, "I know the answer", "The answer"],
	["first", 1, "Who is first?", "I am first?"],
	["first", 2, "First, pick the box up", "Do it first"],
	["today", 1, "I am working today", "Today is good"],
	["today", 2, "What are we doing today?", "Do we work today?"],
	["try", 1, "Please try once more", "Please try"],
	["try", 2, "Try to answer the question", "Please try"],
	["turn", 1, "I'll turn it", "Turn it"],
	["turn", 2, "Turn the blue box", "Turn the red box"],
	["pick up", 1, "I want to pick up the box", "Pick up the box"],
	["pick up", 2, "Pick the blue box up", "Pick the red box up"],
	["near", 1, "Is the box near the desk?", "Is the box near?"],
	["near", 2, "Are you sitting near the window?", "Are you sitting near me?"],
	["careful", 2, "Be careful with it", "Be careful now"],
	["slow", 1, "Slow speech helps me", "The speech is slow"],
	["slow", 2, "I prefer slow speech", "It is slow"],
	["far", 1, "Is the door far?", "Far away"],
	["far", 1, "Is it far?", "Far away"],
	["far", 2, "Is the box far from the window?", "Is the box far?"],
	["colourful", 2, "Is the cube colourful?", "Is this colourful?"],
	["greet", 1, "I want to greet them", "I greet them"],
	["greet", 2, "Please greet Max", "Please greet Leo"],
	["greet", 2, "Please greet him", "Please greet Leo"],
	["repeat", 2, "Please repeat your question", "Please repeat today"],
	["repeat", 2, "Please repeat that", "Please repeat today"],
	["check", 1, "I need to check something", "I check things"],
	["check", 2, "Please check the answer", "Please check today"],
	["check", 2, "Please check it", "Please check today"],
	["carry", 1, "I can carry the box", "I carry the box"],
	["carry", 2, "Carry the blue box", "Carry the red box"],
	["same", 1, "Are these the same?", "Is this the same?"],
	["same", 2, "Are the boxes the same color?", "Are the boxes the same?"],
	["different", 1, "Are these different?", "Is this different?"],
	["different", 2, "Are the boxes different colours?", "Are the boxes different?"],
	["tomorrow", 1, "I will work tomorrow", "Tomorrow is good"],
	["tomorrow", 2, "What do you want to learn tomorrow?", "What will we do tomorrow?"],
	["tomorrow", 2, "What do you want to study tomorrow?", "What will we do tomorrow?"],
	["mean", 1, "What does the word mean?", "You mean something"],
	["mean", 2, "What does the word in your question mean?", "You mean this"],
	["mean", 2, "What does this mean?", "You mean this"],
	["noise", 1, "I hear a noise", "This noise"],
	["noise", 2, "Can you hear the noise?", "Is there noise?"],
	["because of", 1, "I was late because of rain", "I was late because of it"],
	["because of", 2, "I can't hear because of the noise", "I can't hear because of you"],
	["problem", 1, "There is a problem", "This problem"],
	["problem", 2, "Do you have a problem?", "Is this a problem?"],
	["idea", 1, "I have an idea", "My idea"],
	["idea", 2, "Do you have an idea?", "Is this an idea?"],
	["useful", 1, "It's useful", "Useful thing"],
	["useful", 2, "What is it useful for?", "Is it useful?"],
	["plan", 1, "I have a plan", "My plan"],
	["plan", 2, "What is our plan for class?", "Do we have a plan for class?"],
]

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		print("FAIL ", label)


func matches_group(text: String, options: Array) -> bool:
	for option: String in options:
		if Lexicon.matches(text, option):
			return true
	return false


func _run() -> void:
	check(Context.EXTRA.size() == Bank.size(), "one context entry per bank word")
	for term: String in Bank:
		check(Context.EXTRA.has(term), "context registered for " + term)
		check(Context.extra_words(term, 0).is_empty(), "first scene stays simple for " + term)
		check(Context.extra_words(term, -1).is_empty() and Context.extra_words(term, 3).is_empty(), "invalid scene is empty for " + term)
		for scene in [1, 2]:
			var group := Context.extra_words(term, scene)
			for option in group:
				check(option is String and not option.is_empty() and option != term, "valid extra option for " + term)
	var covered := {}
	for row: Array in CASES:
		var term: String = row[0]
		var group := Context.extra_words(term, row[1])
		covered["%s/%d" % [term, row[1]]] = true
		check(not group.is_empty(), "case has context for %s/%d" % [term, row[1]])
		check(Lexicon.matches(row[2], term) and matches_group(row[2], group), "natural answer for %s/%d" % [term, row[1]])
		check(Lexicon.matches(row[3], term) and not matches_group(row[3], group), "missing context for %s/%d" % [term, row[1]])
	for term: String in Bank:
		for scene in [1, 2]:
			if not Context.extra_words(term, scene).is_empty():
				check(covered.has("%s/%d" % [term, scene]), "case covers %s/%d" % [term, scene])
	check(Context.extra_words("unknown", 1).is_empty(), "unknown word is unrestricted")
	for row: Array in [["team", 1], ["answer", 2], ["sit down", 1], ["sit down", 2], ["careful", 1], ["repeat", 1], ["colourful", 1]]:
		check(Context.extra_words(row[0], row[1]).is_empty(), "open answer for %s/%d" % [row[0], row[1]])
	var copy := Context.extra_words("window", 1)
	copy.clear()
	check(not Context.extra_words("window", 1).is_empty(), "caller cannot mutate shared context")
	print("QA_RESULT failures=", failures, " checks=", checks)
	quit(0 if failures == 0 else 1)
