extends SceneTree
## Headless integration tests: the GDExtension loads, the Rust core answers
## through it, and the main scene builds without script errors.
## Run: godot --headless --path game -s res://tests/run_tests.gd

var failures := 0


func check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


func bench_has_cart(scene: Node) -> bool:
	return scene.bench.has_cart()


func _initialize() -> void:
	print("repr-comdr integration tests")
	check(ClassDB.class_exists("RepairBench"), "RepairBench class registered by the extension")

	var ids: PackedStringArray = RepairBench.case_ids()
	check(ids.has("001_dead_pla"), "built-in case 001_dead_pla present")

	var b := RepairBench.new()
	check(b.load_case("001_dead_pla"), "load case")
	check(not b.load_case("nope"), "unknown case rejected")
	b.load_case("001_dead_pla")
	check(b.screen() == "off", "screen off before power")
	b.set_power(true)
	check(b.power_led(), "power LED on")
	check(b.screen() == "black", "dead PLA gives black screen")
	check(b.probe_logic("U4", 22) == "floating", "KERNAL /CS floating")
	check(absf(b.measure_dc("U6", 6) - 5.05) < 0.01, "CPU VCC 5.05 V")
	check(is_nan(b.measure_dc("U8", 99)), "unmodelled pin gives NAN")
	check(b.replace("U8") != "", "replace refused while powered")
	b.set_power(false)
	check(b.replace("U8") == "", "replace U8 powered off")
	b.set_power(true)
	check(b.screen() == "ready", "READY after replacing PLA")
	check(b.evaluate() == "fixed", "case evaluates as fixed")

	var e: Dictionary = b.effort()
	check(e.spent > 0 and e.spent < e.budget, "effort charged within budget: %d/%d" % [e.spent, e.budget])
	check(b.hand_back() == "fixed" and b.effort().closed, "hand back closes the case")
	check(b.effort().stars >= 1, "fixed case earns stars")
	check(b.replace_cost("U8") > b.replace_cost("U10"), "64-pin PLA costs more than DRAM")
	check(b.docs("U9").size() >= 2, "SID has documentation links")
	check(b.board_docs().size() >= 3, "board documentation links")

	b.load_case("001_dead_pla")
	check(b.effort().spent == 0, "fresh case starts at zero effort")
	b.set_power(true)
	b.hand_back()
	check(not b.effort().closed and b.effort().spent > 1, "unfixed hand back costs extra")

	b.load_case("002_blown_fuse")
	b.set_power(true)
	check(b.screen() == "ready" and b.audio() == "silent", "blown fuse: picture ok, no sound")

	# Diagnostic cartridge: the real CPU runs our ROM and shows results.
	b.load_case("001_dead_pla")
	check(b.insert_diag_cart() == "", "plug diagnostic cartridge")
	b.set_power(true)
	check(b.insert_diag_cart() != "", "cartridge refused while powered")
	check(b.screen() == "emulated", "cartridge program drives the TV: " + b.screen())
	for i in 20:
		b.run_frame()
	check(b.probe_logic("U8", 50) == "floating", "dead PLA: /ROMH floats under the running CPU")
	var sz: Vector2i = RepairBench.frame_size()
	check(b.frame_rgba().size() == sz.x * sz.y * 4, "frame is RGBA %dx%d" % [sz.x, sz.y])
	b.set_power(false)
	b.replace("U8")
	b.set_power(true)
	for i in 60:
		b.run_frame()
	check(b.probe_logic("U8", 50) == "pulsing", "good PLA: /ROMH pulses")
	b.set_power(false)
	check(b.remove_cart() == "" and not b.has_cart(), "pull cartridge")
	b.set_power(true)
	check(b.screen() == "ready", "without cartridge the old model answers")

	# Main scene builds and runs a few frames.
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	check(scene.component_nodes.has("U8"), "main scene built the board")
	scene._select("U6")
	check(scene.ui.verified.text.contains("verified"), "selection shows verification state")
	scene.ui.power.button_pressed = true
	scene._measure("dc")
	check(scene.ui.reading.text.contains("V DC"), "UI measurement shows a reading: " + scene.ui.reading.text)
	check(scene.ui.docs_box.get_child_count() >= 2, "part panel lists documentation links")
	check(scene.ui.effort.text.contains("Effort"), "effort shown: " + scene.ui.effort.text)
	scene.ui.power.button_pressed = false
	scene.ui.cart.button_pressed = true
	check(bench_has_cart(scene), "UI plugs the cartridge")
	scene.ui.power.button_pressed = true
	await process_frame
	await process_frame
	check(scene.tv_texture != null, "TV shows the emulated picture")

	# Camera input: the left panel swallows the wheel, the 3D view zooms.
	var wheel := func(pos: Vector2) -> void:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_WHEEL_UP
		ev.pressed = true
		ev.position = pos
		scene._unhandled_input(ev)
	var d0: float = scene.cam_dist
	wheel.call(Vector2(20, 20))
	check(scene.cam_dist == d0, "wheel over the left panel does not zoom the scene")
	wheel.call(Vector2(1000, 20))
	check(scene.cam_dist < d0, "wheel over the 3D view zooms")
	var t0: Vector3 = scene.cam_target
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	drag.relative = Vector2(-50, 0)
	drag.position = Vector2(1000, 20)
	scene._unhandled_input(drag)
	check(scene.cam_target.distance_to(t0) > 0.005, "middle drag pans the camera")
	var home := InputEventKey.new()
	home.keycode = KEY_HOME
	home.pressed = true
	scene._unhandled_input(home)
	check(scene.cam_target == scene.CAM_TARGET_HOME, "Home resets the view")

	# The READY screen text fits on the TV.
	scene.ui.power.button_pressed = false
	scene.ui.cart.button_pressed = false
	scene.bench.load_case("001_dead_pla")
	scene.bench.replace("U8")
	scene.bench.set_power(true)
	scene._refresh()
	var tv: Vector2 = (scene.tv_screen.mesh as QuadMesh).size
	var txt: Vector2 = scene.tv_label_size()
	check(scene.bench.screen() == "ready" and txt.x <= tv.x and txt.y <= tv.y,
		"boot screen text %.3fx%.3f m fits the TV %.2fx%.2f m" % [txt.x, txt.y, tv.x, tv.y])

	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
