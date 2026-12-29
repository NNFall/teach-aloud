extends Control

## Rendered views of the same classroom. Cards open existing exercises
## without moving any objects or touching the teacher's course progress.
signal chosen(index: int)

const EXERCISES := [
	["hello", "Начало урока", "Поприветствуй класс и задай вопрос.", "2 шага"],
	["box", "Синяя коробка", "Попроси принести коробку.", "2 шага"],
	["cube", "Кубик", "Покажи кубик и объясни поворот.", "2 шага"],
	["window", "Проветри класс", "Попроси открыть окно.", "3 шага"],
	["relay", "Передай дальше", "Попроси передать коробку другу.", "3 шага"],
	["assembly", "Собери робота", "Собери и испытай робота.", "4 детали"],
]
const COLS := 3
const MARGIN := 6.0
const GREEN := Color("255a45")

var cards: Array[Dictionary] = []
var choice := 0
var _map
var _footer: Label
var _keys: Label


func setup(map) -> void:
	_map = map
	name = "ShortExercises"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for index in EXERCISES.size():
		var entry: Array = EXERCISES[index]
		var button: Button = map._button(self, "", false)
		button.name = entry[0]
		button.tooltip_text = entry[2]
		button.pressed.connect(func() -> void: chosen.emit(index))
		button.focus_entered.connect(_focus.bind(index))
		button.add_theme_stylebox_override("normal", map._style(map.WHITE_PAPER, 13, map.RULE))
		button.add_theme_stylebox_override("hover", map._style(Color("f0f3db"), 13, GREEN))
		button.add_theme_stylebox_override("pressed", map._style(Color("e5efdc"), 13, GREEN, 2))
		button.add_theme_stylebox_override("focus", map._style(Color.TRANSPARENT, 13, GREEN, 3))
		var frame: Panel = map._panel(button, Color.WHITE, 9)
		frame.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
		var art := TextureRect.new()
		art.texture = load("res://assets/exercises/%s.jpg" % entry[0])
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.add_child(art)
		art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var heading: Label = map._label(button, entry[1], 19, map.INK, true)
		var hint: Label = map._label(button, entry[2], 14, map.MUTED)
		hint.clip_text = true
		hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		hint.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		var status: Label = map._label(button, entry[3], 13, GREEN, true)
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cards.append({"frame": frame, "button": button, "heading": heading, "hint": hint, "status": status})
	_footer = map._label(self, "Выбери сценку. Все предметы останутся на своих местах.", 14, map.MUTED)
	_keys = map._label(self, "← ↑ ↓ →  Выбрать     Enter  Начать", 14, GREEN, true)
	_keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT


func enter(progress: Dictionary, assembled: int) -> void:
	var current := int(progress.get("index", 0)) - 1
	for i in cards.size():
		var card := cards[i]
		var badge: String = EXERCISES[i][3]
		if i == current:
			badge = "Пройдено" if progress.completed else "%d из %d" % [progress.steps, int(badge.left(1))]
		if i == 5 and assembled > 0:
			badge = "%d из 4" % assembled
		card.status.text = badge
	if current >= 0:
		choice = current
	cards[choice].button.grab_focus()
	_focus(choice)


func _focus(index: int) -> void:
	choice = index


func navigate(key: int) -> bool:
	var next := choice
	match key:
		KEY_LEFT: next = maxi(0, choice - 1)
		KEY_RIGHT: next = mini(cards.size() - 1, choice + 1)
		KEY_UP: next = choice - COLS if choice >= COLS else choice
		KEY_DOWN: next = choice + COLS if choice < COLS else choice
		KEY_ENTER, KEY_KP_ENTER:
			chosen.emit(choice)
			return true
		_: return false
	cards[next].button.grab_focus()
	return true


func layout(width: float, height: float, compact: bool) -> void:
	var gap := 12.0 if compact else 16.0
	var w := floorf((width - 2 * gap) / 3)
	var h := floorf((height - gap - 36) / 2)
	var inset := 12 if compact else 16
	var image_h := h - (77 if compact else 82)
	for i in cards.size():
		var card := cards[i]
		_map._box(card.button, (i % COLS) * (w + gap), floorf(i / float(COLS)) * (h + gap), w, h)
		_map._box(card.frame, MARGIN, MARGIN, w - MARGIN * 2, image_h)
		card.heading.add_theme_font_size_override("font_size", 17 if compact else 20)
		card.hint.add_theme_font_size_override("font_size", 13 if compact else 14)
		card.status.add_theme_font_size_override("font_size", 12 if compact else 13)
		var y := image_h + 9
		_map._box(card.heading, inset, y, w - 2 * inset - 90, 28)
		_map._box(card.status, w - 83 - inset, y + 1, 83, 27)
		_map._box(card.hint, inset, y + 28, w - 2 * inset, 33)
	_map._box(_footer, 1, height - 33, width - 310, 30)
	_map._box(_keys, width - 310, height - 33, 308, 30)
