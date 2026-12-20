extends RefCounted

# Each pair covers scenes 1 and 2. Alternatives within one scene are optional
# ways to express the same contextual requirement, not separate requirements.
const EXTRA := {
	"window": [["big", "large", "huge"], ["open"]],
	"door": [["open"], ["closed", "shut"]],
	"battery": [["need", "require", "necessary"], ["motor", "engine", "does it", "it need"]],
	"printer": [["near", "nearby", "close", "here", "around", "in this room", "in the room"], ["need", "require", "necessary", "use"]],
	"button": [["have", "there"], ["what", "why", "for", "use"]],
	"tool": [["need", "require", "necessary"], ["which", "what"]],
	"screen": [["laptop", "computer", "it have", "it has", "it got", "on it"], ["see", "visible", "view"]],
	"small": [["box", "container", "is it", "is this", "is that"], ["motor", "engine", "is it", "is this", "is that"]],
	"big": [["room", "classroom", "is it", "is this", "is that"], ["desk", "table", "is it", "is this", "is that"]],
	"corner": [["what", "anything", "something", "there"], ["put", "place", "set"]],
	"cardboard box": [["there", "have", "any"], ["need", "require", "necessary"]],
	"team": [[], ["work", "ready"]],
	"room": [["big", "large", "huge"], ["comfortable", "okay", "ok", "fine", "feel good", "all right", "alright"]],
	"question": [["have", "got"], ["have", "got", "any"]],
	"answer": [["know", "knew", "known"], []],
	"first": [["who"], ["take", "pick up", "get", "grab"]],
	"today": [["work"], ["what", "plan"]],
	"try": [["again", "one more time", "once more"], ["answer", "respond", "reply", "question"]],
	"turn": [["will", "going to", "i'll", "shall"], ["blue"]],
	"pick up": [["want", "like"], ["blue"]],
	"near": [["desk", "table"], ["window"]],
	"sit down": [[], []],
	"careful": [[], ["box", "crate", "with it", "with that", "with this"]],
	"slow": [["help", "helpful", "easier", "easy", "understand", "good for me"], ["speech", "speak", "talk", "pace", "speed", "voice"]],
	"far": [["door", "is it", "is this", "is that"], ["window", "from it"]],
	"colourful": [[], ["cube", "puzzle"]],
	"greet": [["want", "like"], ["max", "him"]],
	"repeat": [[], ["question", "it", "that"]],
	"check": [["need", "must", "should", "have", "something"], ["answer", "it", "that"]],
	"carry": [["can", "could", "able"], ["blue"]],
	"same": [["these", "they", "those", "object", "thing", "item"], ["color", "colour"]],
	"different": [["these", "they", "those", "object", "thing", "item"], ["color", "colour"]],
	"tomorrow": [["work"], ["learn", "study", "know", "find out"]],
	"mean": [["what"], ["question", "word", "what"]],
	"noise": [["hear", "heard", "sound", "there"], ["hear", "heard"]],
	"because of": [["rain", "rainy", "weather", "storm"], ["noise", "sound"]],
	"problem": [["have", "there", "be", "got"], ["have", "got", "any"]],
	"idea": [["have", "got"], ["have", "got", "any"]],
	"useful": [["tool", "instrument", "it", "this", "that"], ["what", "how", "why"]],
	"plan": [["have", "got"], ["what", "which"]],
}


static func extra_words(term: String, scene: int) -> Array:
	if scene < 1 or scene > 2:
		return []
	var scenes: Array = EXTRA.get(term, [])
	if scenes.is_empty():
		return []
	return scenes[scene - 1].duplicate()
