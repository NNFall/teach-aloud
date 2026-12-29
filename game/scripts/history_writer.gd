extends RefCounted

# The scene owns the Array. The worker receives only immutable strings and
# never calls the scene tree. Multiple rows in a frame become one snapshot.
var _path: String
var _thread := Thread.new()
var _dirty := false
var _failed := false


func _init(path: String) -> void:
	_path = ProjectSettings.globalize_path(path)


func changed() -> void:
	_dirty = true


func tick(rows: Array) -> void:
	if _thread.is_started():
		if _thread.is_alive():
			return
		_finish()
	if not _dirty:
		return
	_dirty = false
	var snapshot := JSON.stringify(rows)
	if _thread.start(_write.bind(_path, snapshot), Thread.PRIORITY_LOW) != OK:
		_failed = true


func _finish() -> void:
	_failed = _thread.wait_to_finish() != true
	if _failed:
		push_warning("Could not save lesson history. The next update will retry.")


func close(rows: Array) -> bool:
	# Joining an active write is only allowed when leaving the classroom.
	if _thread.is_started():
		_finish()
	if _dirty or _failed:
		_dirty = false
		_failed = not _write(_path, JSON.stringify(rows))
	return not _failed


func _write(path: String, snapshot: String) -> bool:
	# A failed or interrupted write shouldn't truncate the previous lesson.
	var temporary := path + ".tmp-" + str(OS.get_process_id())
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(snapshot)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	if ok and DirAccess.rename_absolute(temporary, path) == OK:
		return true
	DirAccess.remove_absolute(temporary)
	return false
