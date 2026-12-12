extends SceneTree
## Instancer + streaming: instâncias sobrevivem a shift / remove / re-add? Também testa 2º Terrain3D como campo distante.
var rs: int = 256
func _frames(n: int) -> void:
	for i in n: await process_frame
func _init() -> void:
	_run.call_deferred()
func _region(loc: Vector2i, h: float) -> Terrain3DRegion:
	var r := Terrain3DRegion.new()
	r.region_size = rs
	r.location = loc
	var f := PackedFloat32Array(); f.resize(rs * rs); f.fill(h)
	r.height_map = Image.create_from_data(rs, rs, false, Image.FORMAT_RF, f.to_byte_array())
	return r
func _count_mmi(t: Terrain3D) -> String:
	var out: Array[String] = []
	for loc: Vector2i in t.data.get_region_locations():
		var r: Terrain3DRegion = t.data.get_region(loc)
		var d: Dictionary = r.instances
		if d.has(0):
			var total: int = 0
			for cell: Vector2i in (d[0] as Dictionary):
				total += ((d[0] as Dictionary)[cell][0] as Array).size()
			out.append("%s:%d" % [str(loc), total])
	return str(out)
func _run() -> void:
	var t3d := Terrain3D.new()
	root.add_child(t3d)
	root.add_child(Camera3D.new())
	await _frames(3)
	if t3d.region_size != rs:
		t3d.change_region_size(rs); await _frames(2)
	t3d.assets = Terrain3DAssets.new()
	var ma := Terrain3DMeshAsset.new()
	ma.generated_type = Terrain3DMeshAsset.TYPE_TEXTURE_CARD
	t3d.assets.set_mesh_asset(0, ma)
	var data: Terrain3DData = t3d.data
	for z in range(-1, 2):
		for x in range(-1, 2):
			data.add_region(_region(Vector2i(x, z), 20.0), false)
	data.update_maps(Terrain3DRegion.TYPE_MAX, true, false)
	await _frames(3)
	var xf: Array[Transform3D] = []
	for i in 300:
		xf.append(Transform3D(Basis(), Vector3(10 + i * 0.5, 20, 10 + (i % 7) * 3)))
	t3d.instancer.add_transforms(0, xf)
	await _frames(5)
	print("instancias (MMI) apos add: ", _count_mmi(t3d))
	print("enable_streaming: ", data.enable_streaming(30))
	await _frames(5)
	print("instancias apos enable: ", _count_mmi(t3d))
	print("shift: ", data.stream_shift(Vector2i(1, 0)))
	await _frames(5)
	print("instancias apos shift (regiao (0,0) agora em (-1,0)): ", _count_mmi(t3d))
	data.stream_remove_region(Vector2i(-1, 0), true, false)
	await _frames(5)
	print("instancias apos remover: ", _count_mmi(t3d))
	data.stream_add_region(_region(Vector2i(-1, 0), 20.0), true)
	await _frames(5)
	print("instancias apos re-add (regiao nova, sem dados): ", _count_mmi(t3d))
	# --- campo distante: 2º Terrain3D com vertex_spacing 16
	var far := Terrain3D.new()
	far.vertex_spacing = 16.0
	root.add_child(far)
	await _frames(3)
	if far.region_size != rs:
		far.change_region_size(rs); await _frames(2)
	far.data.add_region(_region(Vector2i(0, 0), 50.0), true)
	await _frames(5)
	print("far h=", far.data.get_height(Vector3(1000, 0, 1000)), " near h=", data.get_height(Vector3(10, 0, 10)))
	print("DONE")
	quit()
