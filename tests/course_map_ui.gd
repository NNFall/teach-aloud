extends SceneTree

const MAP := preload("res://scripts/course_map.gd")
var failures: Array[String] = []
var launches: Array[int] = []
var reviews := 0
var dismissals := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var host := Control.new()
	root.add_child(host)
	var course := MAP.new()
	host.add_child(course)
	course.setup()
	_expect(not course.visible, "closed before present")
	course.selected.connect(func(index: int) -> void: launches.append(index))
	course.review_requested.connect(func() -> void: reviews += 1)
	course.dismissed.connect(func() -> void: dismissals += 1)

	var data := _fixture()
	for dimensions in [Vector2(1280, 720), Vector2(960, 540), Vector2(1520, 720)]:
		host.size = dimensions
		course.present(data)
		await process_frame
		await process_frame
		print("%s shell %s detail %s review %s" % [dimensions, course._shell.size, course._detail.size, course._review.size])
		_expect(course._shell.position.x >= 20 and course._shell.position.y >= 14, "shell margins")
		_expect(course._review.get_rect().end.y + 3 < course._footer.position.y, "review ends above footer")
		_expect(course._route.get_rect().end.x < course._detail.position.x, "route ends before detail")
		_expect(course._detail.get_rect().end.y < course._review.position.y, "detail ends above review")
		_check_text(course._lesson_description, course._lesson_note.position.y, "lesson description")
		_check_text(course._review_description, course._review_button.position.y, "review description")
		for node in course._nodes:
			_check_text(node["title"], node["button"].size.y + 4, "route node title")
		for row in 4:
			_check_text(course._chapter_titles[row], course._chapter_subtitles[row].position.y, "chapter heading")
			_check_text(course._chapter_subtitles[row], (row + 1) * course._route.size.y / 4.0, "chapter subtitle")

	course.handle_key(KEY_ENTER)
	_expect(launches == [1], "Enter resumes current lesson")
	course.handle_key(KEY_RIGHT)
	_expect(course._choice == 2 and course._launch.disabled, "arrow previews locked lesson")
	_expect(course._lesson_note.text.ends_with("2"), "previous lesson required")
	course.handle_key(KEY_ENTER)
	_expect(launches == [1], "locked lesson never launches")
	course.handle_key(KEY_DOWN)
	_expect(course._choice == 3, "arrow follows column into snake row")
	course.handle_key(KEY_UP)
	course.handle_key(KEY_LEFT)
	course.handle_key(KEY_LEFT)
	_expect(course._choice == 0 and course._launch.text == "Повторить занятие", "done lesson replay")
	course.handle_key(KEY_ENTER)
	_expect(launches == [1, 0], "done lesson launches on Enter")
	course._review_button.grab_focus()
	course.handle_key(KEY_ENTER)
	_expect(reviews == 1, "focused review launches on Enter")
	course.handle_key(KEY_ESCAPE)
	course.handle_key(KEY_M)
	_expect(dismissals == 2, "Esc and M dismiss")

	data["review_count"] = 0
	data["matched"] = 0
	data["review_enabled"] = false
	course.present(data)
	_expect(course._review_button.disabled, "review disabled when import is missing")
	_expect(course._review_description.text.contains("История занятия"), "missing import tells how to find it")
	data["review_active"] = true
	course.present(data)
	_expect(not course._review_button.disabled and course._review_button.text == "Продолжить", "active review can resume")

	for failure in failures:
		printerr(failure)
	print("Course map checks %s" % ("passed" if failures.is_empty() else "failed"))
	quit(0 if failures.is_empty() else 1)


func _check_text(label: Label, available: float, subject: String) -> void:
	var height := label.get_line_height() * label.get_line_count()
	_expect(label.position.y + height <= available, "%s overlaps: %s (%d px, %d lines, start %d, end %d)" % [subject, label.text, height, label.get_line_count(), label.position.y, available])


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func _fixture() -> Dictionary:
	var chapters: Array[Dictionary] = []
	for title in ["Одно слово", "Короткая фраза", "Диалог", "Веди урок"]:
		chapters.append({"title": title, "subtitle": "Поговори с учеником"})
	var lessons: Array[Dictionary] = []
	for index in 12:
		lessons.append({"title": "Попрощайся с классом", "description": "Попроси ученика перенести синюю коробку и показать, куда он её поставил. Уточни, нужна ли ему помощь с другой коробкой.", "turns": 3, "done": index == 0, "assisted": index == 0, "locked": index > 1})
	return {"chapters": chapters, "lessons": lessons, "focus": 1, "active": 1, "review_count": 14, "review_active": false, "review_text": "Употреби знакомые слова в другой ситуации и расскажи ученику, что изменилось.", "review_enabled": true, "matched": 10, "total_done": 1}
