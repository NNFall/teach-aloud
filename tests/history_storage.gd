extends SceneTree

const WRITER := preload("res://scripts/history_writer.gd")
const SESSION := preload("res://scripts/session.gd")


class SlowStorage extends "res://scripts/history_writer.gd":
	var started := Semaphore.new()
	var resume := Semaphore.new()
	var copies: Array = []

	func _write(_file: String, snapshot: String) -> bool:
		if copies.is_empty():
			started.post()
			resume.wait()
		copies.push_back(JSON.parse_string(snapshot))
		return true


class RetryStorage extends "res://scripts/history_writer.gd":
	var attempts := 0

	func _write(_file: String, _snapshot: String) -> bool:
		attempts += 1
		return attempts > 1


var checks := 0
var failures := 0
var events: Array = []


func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or "--no-service" not in OS.get_cmdline_user_args():
		quit(3)
		return
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("PASS " if ok else "FAIL ", label)


func _run() -> void:
	var path := "user://test-history-%d-%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	var writer := SlowStorage.new(path)
	var lesson := SESSION.new()
	root.add_child(lesson)
	lesson._history_writer = writer
	lesson.turn_recorded.connect(func(row: Dictionary) -> void: events.append(row))
	lesson._remember("teacher", "Hello.", "leo", "independent", "voice")
	lesson._remember("student", "Hi!", "leo", "cloud")
	_check(events.size() == 2 and lesson.history.size() == 2, "recorded rows are immediately available")
	writer.tick(lesson.history)
	var limit := Time.get_ticks_msec() + 3000
	var working := false
	while Time.get_ticks_msec() < limit and not working:
		working = writer.started.try_wait()
		if not working:
			await process_frame
	_check(working, "background write started")
	# The first write is blocked. Saving new turns must not join it, mutate
	# its snapshot or queue a second concurrent write.
	for i in 160:
		lesson._remember("teacher", "line %d" % i, "leo", "independent", "voice")
		writer.tick(lesson.history)
		if i % 16 == 0:
			await process_frame
	_check(events.size() == 162 and lesson.history.size() == SESSION.HISTORY_LIMIT, "signals and cap survive a blocked disk")
	_check(writer._thread.is_alive() and writer._dirty, "updates coalesce while the first write is blocked")
	writer.resume.post()
	lesson.queue_free()
	await process_frame
	await process_frame
	_check(writer.copies.size() == 2, "exit drains only the newest pending snapshot")
	_check(writer.copies.front().size() == 2 and writer.copies.back().size() == 150, "in-flight snapshot was immutable")
	_check(writer.copies.back().back().text == "line 159" and not writer._thread.is_started(), "last phrase saved and worker joined")

	var storage := WRITER.new(path)
	var rows := [{"text": "Good morning!"}]
	storage.changed()
	storage.tick(rows)
	_check(storage.close(rows), "first save")
	rows.push_back({"text": "Спасибо, Лео!"})
	storage.changed()
	storage.tick(rows)
	_check(storage.close(rows), "second save replaces the first")
	_check(JSON.parse_string(FileAccess.get_file_as_string(path)) == rows, "saved rows and Unicode round-trip")
	_check(not FileAccess.file_exists(path + ".tmp-" + str(OS.get_process_id())), "no temporary copy after success")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var retry := RetryStorage.new(path)
	retry.changed()
	retry.tick(rows)
	_check(retry.close(rows) and retry.attempts == 2, "retry a failed snapshot at shutdown")
	var dry := SESSION.new()
	root.add_child(dry)
	dry._test_mode = true
	dry._history_writer = WRITER.new(path)
	dry._remember("student", "Preview", "max", "test")
	dry.queue_free()
	await process_frame
	await process_frame
	_check(not FileAccess.file_exists(path), "no-service lessons stay in memory")
	print("QA_RESULT failures=%d checks=%d" % [failures, checks])
	quit(1 if failures else 0)
