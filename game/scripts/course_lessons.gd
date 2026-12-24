extends RefCounted

# Targets are deliberately small. A missing article should never keep a
# beginner from finishing a scene. The private coach handles form separately.
const CHAPTERS := [
	{"title": "Одно слово", "subtitle": "1 реплика"},
	{"title": "Короткая фраза", "subtitle": "2–3 слова"},
	{"title": "Диалог", "subtitle": "2 реплики"},
	{"title": "Веди урок", "subtitle": "3 реплики"},
]

# Each group in "need" accepts any listed alternative. The teacher supplies
# the English. The first entry in each group can be revealed on demand.
const LESSONS := [
	{"id": "hello", "title": "Приветствие", "description": "Поздоровайся с классом. Хватит одного слова.",
	"steps": [
		{"label": "Поздоровайся", "prompt": "Просто скажи «привет» по-английски.", "need": [["hello", "hi", "hey", "good morning", "good afternoon", "good evening", "morning", "greetings"]]},
	]},
	{"id": "window", "title": "У окна", "description": "Посмотри в сторону окон и назови одно из них по-английски.",
	"steps": [
		{"label": "Назови окно", "prompt": "Как по-английски «окно»? Достаточно одного слова.", "need": [["window"]]},
	]},
	{"id": "door", "title": "Вход в класс", "description": "Представь, что ученик входит в класс. Назови дверь.",
	"steps": [
		{"label": "Назови дверь", "prompt": "Скажи «дверь» по-английски. Можно одним словом.", "need": [["door"]]},
	]},
	{"id": "air", "title": "Свежий воздух", "description": "В классе стало душно. Попроси ученика открыть окно и дождись результата.",
	"steps": [
		{"label": "Проветри класс", "prompt": "Попроси ученика открыть окно. Назови действие и предмет, затем дождись результата.", "need": [["open", "unlatch"], ["window"]], "min": 2,
		"scene_action": {"verb": "open", "object": "window", "open": true}},
	]},
	{"id": "blue", "title": "Какой цвет?", "description": "Перед уроком нужно выбрать коробку с деталями. Она синяя.",
	"steps": [
		{"label": "Выбери коробку", "prompt": "Скажи ученику, какая коробка нужна: назови цвет и предмет.", "need": [["blue"], ["box", "bin", "container"]], "min": 2},
	]},
	{"id": "battery", "title": "Питание робота", "description": "Вы готовите маленького робота к занятию. Ему нужна батарейка подходящего размера.",
	"steps": [
		{"label": "Найди питание", "prompt": "Скажи ученику, что нужна маленькая батарейка. Назови её размер и предмет.", "need": [["small", "little", "tiny"], ["battery"]], "min": 2},
	]},
	{"id": "plan", "title": "Планы на сегодня", "description": "Поздоровайся с учеником и спроси, чем вы займётесь сегодня.",
	"steps": [
		{"label": "Начни разговор", "prompt": "Поздоровайся с выбранным учеником.", "need": [["hello", "hi", "hey", "good morning", "good afternoon", "good evening", "morning", "greetings"]]},
		{"label": "Узнай планы", "prompt": "Спроси, что вы будете делать сегодня. Упомяни «сегодня».", "need": [["today"]], "min": 3, "question": true},
	]},
	{"id": "quiet", "title": "Шум в коридоре", "description": "В коридоре шумно. Попроси ученика закрыть дверь, затем проверь результат.",
	"steps": [
		{"label": "Сделай потише", "prompt": "Попроси ученика закрыть дверь и дождись результата. Назови действие и предмет.", "need": [["close", "shut"], ["door"]], "min": 2,
		"scene_action": {"verb": "close", "object": "door", "open": false}},
		{"label": "Проверь результат", "prompt": "Спроси, закрыта ли дверь. Ещё раз назови дверь.", "need": [["door"], ["closed", "shut", "close"]], "min": 3, "question": true},
	]},
	{"id": "printer", "title": "Где принтер?", "description": "Скажи, что вам нужен принтер. Спроси ученика, где он находится.",
	"steps": [
		{"label": "Нужна техника", "prompt": "Скажи, что вам нужен принтер.", "need": [["need", "want", "use"], ["printer"]], "min": 2},
		{"label": "Найди принтер", "prompt": "Спроси, где принтер. Используй слово «где».", "need": [["where"], ["printer", "it"]], "min": 2, "question": true},
	]},
	{"id": "delivery", "title": "Две коробки", "description": "Выбери коробку по цвету, поручи доставку и опиши результат. Игра проверит, где коробка.",
	"steps": [
		{"label": "Найди нужную", "prompt": "Скажи, что тебе нужна синяя коробка. Пока назови предмет и цвет.", "need": [["blue"], ["box", "bin", "container"]], "min": 2},
		{"label": "Дай поручение", "prompt": "Попроси принести синюю коробку на твой стол. Дождись доставки.", "need": [["bring", "put", "take", "place", "move", "carry", "deliver", "get", "set", "leave"]], "min": 3, "delivery": true},
		{"label": "Подведи итог", "prompt": "Скажи, что коробка теперь на столе. Упомяни стол и коробку.", "need": [["box", "bin", "container"], ["desk", "table"], ["on", "at", "upon"]], "min": 3},
	]},
	{"id": "puzzle", "title": "Покажи кубик", "description": "Возьми кубик и покажи его. Объясни, как повернуть грань, затем предложи попробовать.",
	"steps": [
		{"label": "Покажи предмет", "prompt": "Возьми кубик с парты клавишей E. Покажи его правой кнопкой мыши и назови.", "need": [["cube", "puzzle", "rubik", "rubik's"]], "show": true},
		{"label": "Объясни движение", "prompt": "Поверни грань на T и опиши, что повернул. Используй глагол «повернуть».", "need": [["turn", "rotate", "twist"]], "min": 2, "rotate": true},
		{"label": "Теперь ученик", "prompt": "Предложи ученику попробовать самому. Скажи «попробовать».", "need": [["try", "give it a go"]], "min": 2},
	]},
	{"id": "teacher", "title": "Твой мини-урок", "description": "Объяви тему, подскажи первый шаг сборки и узнай, есть ли вопросы.",
	"steps": [
		{"label": "Объяви тему", "prompt": "Расскажи классу, что сегодня вы собираете робота.", "need": [["today"], ["robot", "robotics"], ["build", "make", "assemble", "construct", "work"]], "min": 3},
		{"label": "Первый шаг", "prompt": "Предложи сначала проверить батарейку. Упомяни «сначала».", "need": [["first"], ["battery"], ["check", "test", "look"]], "min": 3},
		{"label": "Обратись к классу", "prompt": "Спроси, есть ли у ребят вопросы. Можно очень коротко.", "need": [["question"]], "min": 2, "question": true},
	]},
]
