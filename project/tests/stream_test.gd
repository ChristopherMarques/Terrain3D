extends SceneTree
## Teste de correção + performance do modo streaming do Terrain3DData.
## godot --path project -s res://tests/stream_test.gd -- --rs=512 --n=8
var rs: int = 512
func _arg(name: String, def: int) -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return int(a.get_slice("=", 1))
	return def
func _region(loc: Vector2i, h: float) -> Terrain3DRegion:
	var r := Terrain3DRegion.new()
	r.region_size = rs
	r.location = loc
	var f := PackedFloat32Array(); f.resize(rs * rs); f.fill(h)
	r.height_map = Image.create_from_data(rs, rs, false, Image.FORMAT_RF, f.to_byte_array())
	return r
func _frames(n: int) -> float:
	var worst: float = 0.0
	for i in n:
		var t0: int = Time.get_ticks_usec()
		await process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - t0) / 1000.0)
	return worst
var fails: int = 0
func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok: fails += 1
func _init() -> void:
	_run.call_deferred()
func _run() -> void:
	rs = _arg("rs", 512)
	var n: int = _arg("n", 8)
	var t3d := Terrain3D.new()
	root.add_child(t3d)
	root.add_child(Camera3D.new())
	await _frames(3)
	if t3d.region_size != rs:
		t3d.change_region_size(rs)
		await _frames(2)
	var data: Terrain3DData = t3d.data
	var ox: int = -(n / 2)
	# --- carga inicial normal n×n; altura = 10 + x + 100*z (identifica a região)
	for z in n:
		for x in n:
			data.add_region(_region(Vector2i(ox + x, ox + z), 10.0 + x + 100.0 * z), false)
	data.update_maps(Terrain3DRegion.TYPE_MAX, true, false)
	await _frames(3)
	_check(data.get_region_count() == n * n, "carga inicial %d regioes" % (n * n))
	var probe := Vector3((ox + 2.5) * rs, 0, (ox + 3.5) * rs)
	var h_before: float = data.get_height(probe)
	_check(is_equal_approx(h_before, 10.0 + 2 + 300.0), "altura antes do streaming = %.1f" % h_before)
	# --- enable streaming com capacidade maior
	var t0: int = Time.get_ticks_usec()
	var err: int = data.enable_streaming(n * n + 16)
	print("enable_streaming: %.1f ms err=%d" % [(Time.get_ticks_usec() - t0) / 1000.0, err])
	_check(err == OK and data.is_streaming(), "enable_streaming OK")
	await _frames(3)
	_check(is_equal_approx(data.get_height(probe), h_before), "altura preservada apos enable")
	# --- cruzamento: remove coluna esquerda (n regioes), adiciona coluna direita (n regioes), 1 commit
	var worst_cross: float = 0.0
	for step in 3:
		var fresh: Array[Terrain3DRegion] = []
		for z in n:
			fresh.append(_region(Vector2i(ox + n + step, ox + z), 10.0 + (n + step) + 100.0 * z))
		var a0: int = Time.get_ticks_usec()
		for z in n:
			data.stream_remove_region(Vector2i(ox + step, ox + z), false, false)
		var a1: int = Time.get_ticks_usec()
		for r: Terrain3DRegion in fresh:
			data.stream_add_region(r, false)
		var a2: int = Time.get_ticks_usec()
		data.stream_commit()
		print("  remove=%.1f ms add=%.1f ms commit=%.1f ms" % [(a1 - a0) / 1000.0, (a2 - a1) / 1000.0, (Time.get_ticks_usec() - a2) / 1000.0])
		var ms: float = (Time.get_ticks_usec() - a0) / 1000.0
		var wf: float = await _frames(5)
		print("STREAM CROSS%d: main=%.1f ms, pior frame depois=%.1f ms, regioes=%d" % [step, ms, wf, data.get_region_count()])
		worst_cross = maxf(worst_cross, ms)
	_check(data.get_region_count() == n * n, "contagem estavel apos cruzamentos")
	# alturas exatas em todas as regioes ativas apos mover layers
	var bad: int = 0
	for loc: Vector2i in data.get_region_locations():
		var x: int = loc.x - ox
		var z: int = loc.y - ox
		var hh: float = data.get_height(Vector3((loc.x + 0.5) * rs, 0, (loc.y + 0.5) * rs))
		if not is_equal_approx(hh, 10.0 + x + 100.0 * z):
			bad += 1
	_check(bad == 0, "alturas exatas em todas as %d regioes apos remove/add (%d erradas)" % [data.get_region_count(), bad])
	# GPU: região do mapa no shader coerente (layer) — lê de volta a textura de altura
	var img: Image = RenderingServer.texture_2d_layer_get(data.get_height_maps_rid(), 0)
	_check(img != null and img.get_width() == rs, "layer 0 legivel na GPU (%s)" % str(img.get_size() if img else "null"))
	# --- shift (floating origin)
	var loc_a := Vector2i(ox + 4, ox + 4)  # existe (colunas 3..10)
	var h_a: float = data.get_height(Vector3((loc_a.x + 0.5) * rs, 0, (loc_a.y + 0.5) * rs))
	var s0: int = Time.get_ticks_usec()
	var serr: int = data.stream_shift(Vector2i(2, 1))
	var sms: float = (Time.get_ticks_usec() - s0) / 1000.0
	var sw: float = await _frames(5)
	print("STREAM SHIFT: %.2f ms err=%d pior frame depois=%.1f ms origem=%s" % [sms, serr, sw, str(data.get_stream_origin())])
	var loc_b: Vector2i = loc_a - Vector2i(2, 1)
	_check(data.has_region(loc_b), "regiao reencontrada em local %s apos shift" % str(loc_b))
	_check(is_equal_approx(data.get_height(Vector3((loc_b.x + 0.5) * rs, 0, (loc_b.y + 0.5) * rs)), h_a), "altura identica apos shift")
	_check(data.stream_local_to_global(loc_b) == loc_a, "local->global consistente")
	# --- persistencia + stream_update assíncrono
	var dir: String = "user://stream_test_data"
	DirAccess.make_dir_recursive_absolute(dir)
	for loc: Vector2i in data.get_region_locations():
		var r: Terrain3DRegion = data.get_region(loc)
		r.save(dir + "/" + Terrain3DUtil.location_to_filename(loc + data.get_stream_origin()))
	var found: int = data.stream_scan_directory(dir)
	print("arquivos encontrados: ", found)
	_check(found == n * n, "scan encontra todos os arquivos (%d)" % found)
	# esvazia tudo e deixa o stream_update trazer de volta em volta do foco
	for loc: Vector2i in data.get_region_locations().duplicate():
		data.stream_remove_region(loc, false, false)
	data.stream_commit()
	_check(data.get_region_count() == 0, "tudo descarregado")
	var focus := Vector3(0, 0, 0)
	var frames: int = 0
	var worst_upd: float = 0.0
	while frames < 600:
		var u0: int = Time.get_ticks_usec()
		var st: Dictionary = data.stream_update(focus, 2, 4, 2, 4)
		worst_upd = maxf(worst_upd, (Time.get_ticks_usec() - u0) / 1000.0)
		await process_frame
		frames += 1
		if frames > 5 and int(st.get("inflight", 0)) == 0 and int(st.get("requested", 0)) == 0 and int(st.get("loaded", 0)) == 0:
			break
	print("stream_update: %d frames, pior chamada=%.2f ms, ativas=%d" % [frames, worst_upd, data.get_region_count()])
	_check(data.get_region_count() > 0, "stream_update carregou regioes do disco (%d)" % data.get_region_count())
	# colisão: raio contra o terreno streamado
	await _frames(5)
	print("origem local tem regiao: ", data.has_regionp(Vector3(10, 0, 10)), " h=", data.get_height(Vector3(10, 0, 10)), " ativas=", data.get_region_locations())
	var space := root.world_3d.direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(10, 3000, 10), Vector3(10, -500, 10))
	var res: Dictionary = space.intersect_ray(q)
	print("raio de colisao: ", res.get("position", "sem hit"))
	_check(not res.is_empty(), "colisao dinamica atinge terreno streamado (precisa estar no raio do alvo)")
	print("RESULT fails=%d" % fails)
	quit(fails)
