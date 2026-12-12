extends SceneTree

func _init() -> void:
	var total := 0
	var failed := 0
	var dir := DirAccess.open("res://tests/unit")
	if dir == null:
		push_error("missing res://tests/unit")
		quit(1)
		return
	for file in dir.get_files():
		if not (file.begins_with("test_") and file.ends_with(".gd")):
			continue
		var script: GDScript = load("res://tests/unit/" + file)
		if script == null or not script.can_instantiate():
			total += 1
			failed += 1
			print("FAIL %s  could not load (parse error or missing dependency)" % file)
			continue
		for m in script.get_script_method_list():
			var method: String = m["name"]
			if not method.begins_with("test_"):
				continue
			var t = script.new()
			t.call(method)
			total += 1
			if t.failures.is_empty():
				print("PASS %s::%s" % [file, method])
			else:
				failed += 1
				for f in t.failures:
					print("FAIL %s::%s  %s" % [file, method, f])
	print("%d tests, %d failed" % [total, failed])
	quit(1 if failed > 0 else 0)
