extends SceneTree

# The scene routes real keyboard, mouse and text-entry signals.
# Isolate this check from the player's files and audio service.

var scene
var frames = 0
var bad = 0
var checks = 0
var w
var teacher
var pupils
var lesson
func _initialize():
	go.call_deferred()
func advance(n):
	for i in range(n):
		await physics_frame
		frames += 1
func test(check, label):
	checks += 1
	print(("PASS " if check else "FAIL "),label)
	if not check: bad += 1
func press(key):
	var ev=InputEventKey.new()
	ev.keycode=key
	ev.physical_keycode=key
	ev.pressed=true
	root.push_input(ev)
	await advance(2)
	ev.pressed=false
	root.push_input(ev)
	await advance(2)
func type_answer(text):
	await press(KEY_ENTER)
	test(scene.ui.is_editing(), "text focus")
	if scene.ui.is_editing():
		scene.ui._text_input.text=text
		scene.ui._text_input.text_submitted.emit(text)
		await advance(4)
func face(position):
	var cam=teacher.camera
	var dir=(position-cam.global_position).normalized()
	teacher.rotation.y=atan2(-dir.x,-dir.z)
	cam.rotation.x=asin(dir.y)
	await advance(4)
func place_at(pos):
	teacher.global_position = pos
	teacher.velocity=Vector3.ZERO
	await advance(6)
func last_reply():
	if lesson.history.size()>0: return str(lesson.history.back().text)
	return ""
func go():
	if "--no-service" not in OS.get_cmdline_user_args():
		quit(3)
		return
	var scene_file=load("res://main.tscn")
	scene=scene_file.instantiate()
	root.add_child(scene)
	current_scene=scene
	await advance(30)
	if not scene._ready_for_play:
		print("FAIL ready")
		quit(2)
		return
	scene._in_focus=true
	w=scene.world
	teacher=scene.player
	pupils=scene.students
	lesson=scene.session
	test(w.items.size()>=6 and pupils.actors.size()==2, "six or more items and two pupils")
	test(lesson.history.is_empty() and not scene.voice.connected, "test session isolated")
	var red=w.target_position("red_box")
	var dest=w.place_position("teacher_desk","blue_box")
	test(dest.is_finite(),"desk free")
	await press(KEY_P)
	test(scene.slides.active,"slides on")
	await press(KEY_RIGHT)
	test(scene.slides.context().index==2,"next slide")
	await press(KEY_Q)
	test(last_reply().ends_with("?"), "pupil asks about slide")
	await press(KEY_P)
	await type_answer("Leo, take the box and put it on my desk.")
	test(last_reply()=="Which one?" and not pupils.is_busy("leo"), "ambiguous question, no movement, got "+last_reply())
	await type_answer("The blue one.")
	test(pupils.is_busy("leo"),"starts on clarification")
	var holding_seen=false
	for i in range(1500):
		if not pupils.is_busy("leo"): break
		await advance(1)
		if not holding_seen and w.held_by("leo")=="blue_box":
			holding_seen=true
			await advance(12)
	test(holding_seen,"Leo picked up blue")
	test(w.target_position("red_box").is_equal_approx(red),"red undisturbed")
	test(w.target_position("blue_box").distance_to(dest)<0.02 and w.held_by("leo")=="","reached teacher desk "+str(w.target_position("blue_box"))+" reply "+last_reply())
	await place_at(Vector3(-0.49,0.04,-3.66))
	await press(KEY_F)
	await advance(50)
	test(teacher.seated and -teacher.camera.global_basis.z.z>0.95,"seated facing pupils")
	await press(KEY_P)
	await advance(40)
	await press(KEY_F)
	await advance(52)
	test(not teacher.seated,"stood up")
	await place_at(Vector3(-0.53,0.04,0.02))
	var cube=w.target_position("cube")
	await face(cube+Vector3.UP*0.03)
	test(scene.interaction.selected()=="cube","teacher points at the cube")
	await press(KEY_E)
	await advance(30)
	test(w.held_by("teacher")=="cube", "pick up puzzle")
	await press(KEY_T)
	await advance(28)
	await face(Vector3(-1.9,1.0,2.7))
	var show=InputEventMouseButton.new()
	show.button_index=MOUSE_BUTTON_RIGHT
	show.pressed=true
	root.push_input(show)
	await advance(32)
	test(scene.interaction.showing and lesson.get_context().teacher_holding=="cube","showing puzzle in context")
	show.pressed=false
	root.push_input(show)
	await press(KEY_TAB)
	test(lesson.active_student=="max","choose Max")
	await press(KEY_ESCAPE)
	test(scene.ui.is_menu(),"menu opens")
	await advance(18)
	await press(KEY_ESCAPE)
	test(not scene.ui.is_menu(),"menu closes")
	print("TOTAL ",checks," FAIL ",bad," frames ",frames)
	scene._shutdown_voice()
	quit(1 if bad else 0)
