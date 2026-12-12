extends SceneTree
## Soak: percorre ~30 km com streaming assíncrono + floating origin. Verifica altura sob a câmera em todo frame.
## godot --path project -s res://tests/stream_soak.gd -- --rs=512 --km=30
var rs: int = 512
func _arg(name: String, def: int) -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return int(a.get_slice("=", 1))
	return def
func _init() -> void:
	_run.call_deferred()
func _h(gx: int, gz: int) -> float:
	return 5.0 + float((gx % 50 + 50) % 50) + 0.5 * float(gz)
func _run() -> void:
	rs = _arg("rs", 512)
	var km: int = _arg("km", 30)
	var nx: int = int(ceil(km * 1000.0 / rs)) + 12
	var dir: String = "user://soak_data"
	DirAccess.make_dir_recursive_absolute(dir)
	for old: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + old)
	var t3d := Terrain3D.new()
	root.add_child(t3d)
	var cam := Camera3D.new()
	cam.add_to_group(&"terrain3d_origin_shift")
	root.add_child(cam)
	await process_frame
	await process_frame
	if t3d.region_size != rs:
		t3d.change_region_size(rs)
		await process_frame
	var f := PackedFloat32Array(); f.resize(rs * rs)
	var t_gen: int = Time.get_ticks_usec()
	for gz in range(-1, 2):
		for gx in range(-2, nx):
			f.fill(_h(gx, gz))
			var r := Terrain3DRegion.new()
			r.region_size = rs
			r.location = Vector2i.ZERO  # só o arquivo carrega a posição global; o local é reatribuído no carregamento
			r.height_map = Image.create_from_data(rs, rs, false, Image.FORMAT_RF, f.to_byte_array())
			r.save(dir + "/" + Terrain3DUtil.location_to_filename(Vector2i(gx, gz)))
	print("regioes geradas em disco: %d (%.1f s)" % [(nx + 2) * 3, (Time.get_ticks_usec() - t_gen) / 1e6])
	var s := Terrain3DStreamer.new()
	s.terrain = t3d
	s.focus = cam
	s.directory = dir
	s.capacity = 100
	s.load_radius = 4
	s.unload_radius = 5
	s.recenter_threshold = 6
	root.add_child(s)
	await process_frame
	cam.global_position = Vector3(rs * 0.5, 300, rs * 0.5)
	var shift_log: Array = []
	s.origin_shifted.connect(func(_w: Vector3, o: Vector2i) -> void: shift_log.append(o))
	var shifts: int = 0
	# espera a vizinhança inicial
	for i in 60: await physics_frame
	var step: float = 60.0  # m por physics frame (~3.6 km/s simulado; stress)
	var frames: int = int(km * 1000.0 / step)
	var worst: float = 0.0
	var worst_upd: float = 0.0
	var bad: int = 0
	var checked: int = 0
	var sum_ms: float = 0.0
	for i in frames:
		var t0: int = Time.get_ticks_usec()
		cam.global_position.x += step
		await physics_frame
		var dt: float = (Time.get_ticks_usec() - t0) / 1000.0
		worst = maxf(worst, dt)
		sum_ms += dt
		var us: float = float(s.stats.get("usec", 0)) / 1000.0
		if us > 14.0:
			print("  update lento %.1f ms frame=%d stats=%s shifts_ate_aqui=%d" % [us, i, str(s.stats), shift_log.size()])
		worst_upd = maxf(worst_upd, us)
		# altura esperada pela posição GLOBAL da câmera
		var gp: Vector3 = s.to_global_world(cam.global_position)
		var gx: int = int(floor(gp.x / rs))
		var gz: int = int(floor(gp.z / rs))
		var hh: float = t3d.data.get_height(t3d.to_local(cam.global_position))
		if not is_nan(hh):
			checked += 1
			if absf(hh - _h(gx, gz)) > 0.01:
				bad += 1
	shifts = shift_log.size()
	var gp_end: Vector3 = s.to_global_world(cam.global_position)
	print("SOAK dist=%.1f km shifts=%d ativas=%d origem=%s cam_local_x=%.0f" % [gp_end.x / 1000.0, shifts, t3d.data.get_region_count(), str(t3d.data.get_stream_origin()), cam.global_position.x])
	print("SOAK frame medio=%.2f ms pior=%.2f ms pior_update=%.2f ms alturas_checadas=%d erradas=%d" % [sum_ms / frames, worst, worst_upd, checked, bad])
	print("RESULT %s" % ("OK" if bad == 0 and shifts > 0 and checked > frames * 0.8 else "FAIL"))
	quit()
