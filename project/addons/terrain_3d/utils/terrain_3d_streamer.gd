# Copyright © 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors.
# Drives Terrain3DData streaming for open worlds: asynchronous region load/unload around a focus node,
# plus automatic floating-origin re-centering so the world is effectively unbounded (float32-safe).
#
# Setup:
#   1. Save regions to a directory with Terrain3D (file names carry the GLOBAL region location).
#   2. Add this node anywhere, assign `terrain` and `focus` (player / camera).
#   3. Put every Node3D that must follow origin shifts in group "terrain3d_origin_shift"
#      (player, props, water, atmosphere roots...). Prefer parenting them under one root and grouping only it.
#   4. Keep load_radius + recenter_threshold <= 15 so loaded regions always fit the 32x32 window.
class_name Terrain3DStreamer
extends Node

signal origin_shifted(world_shift: Vector3, region_offset: Vector2i)

const GROUP: StringName = &"terrain3d_origin_shift"

@export var terrain: Terrain3D
@export var focus: Node3D
## Directory with terrain3d_*.res files. Empty = terrain.data_directory
@export_dir var directory: String = ""
## Layers allocated once in VRAM. Must cover (2*unload_radius+1)^2 regions.
@export_range(1, 1024) var capacity: int = 121
## Regions (Chebyshev) around the focus that are requested/kept
@export_range(1, 15) var load_radius: int = 4
## Regions beyond this are unloaded (hysteresis: keep > load_radius)
@export_range(1, 15) var unload_radius: int = 5
## GPU layer uploads per frame (each ~1-4 ms depending on region size)
@export_range(1, 16) var uploads_per_frame: int = 2
## Threaded disk loads in flight
@export_range(1, 16) var max_inflight: int = 4
## Re-center the 32x32 window when the focus is this many regions from its center
@export_range(1, 12) var recenter_threshold: int = 6
## Run every N physics frames (1 = every frame)
@export_range(1, 30) var update_interval: int = 1
@export var auto_start: bool = true

var stats: Dictionary = {}
var _tick: int = 0
var _started: bool = false


func _ready() -> void:
	if auto_start and not Engine.is_editor_hint():
		start.call_deferred()


func start() -> Error:
	if terrain == null or terrain.data == null:
		push_error("Terrain3DStreamer: terrain not set")
		return ERR_UNCONFIGURED
	var data: Terrain3DData = terrain.data
	if recenter_threshold + load_radius > 15:
		push_warning("Terrain3DStreamer: recenter_threshold + load_radius > 15, loaded regions may not fit the window")
	if capacity < (2 * unload_radius + 1) * (2 * unload_radius + 1):
		push_warning("Terrain3DStreamer: capacity %d is below the %d regions the unload radius can hold" % [capacity, (2 * unload_radius + 1) * (2 * unload_radius + 1)])
	var err: Error = OK if data.is_streaming() else data.enable_streaming(capacity) as Error
	if err != OK:
		return err
	var dir: String = directory if not directory.is_empty() else terrain.data_directory
	if not dir.is_empty():
		data.stream_scan_directory(dir)
	_started = true
	return OK


func stop() -> void:
	_started = false


func _physics_process(_delta: float) -> void:
	if not _started or focus == null or terrain == null:
		return
	_tick += 1
	if _tick % update_interval != 0:
		return
	update_now()


## One streaming step: floating-origin check, then budgeted async load/unload
func update_now() -> void:
	var data: Terrain3DData = terrain.data
	var local_pos: Vector3 = terrain.to_local(focus.global_position)
	var offset: Vector2i = data.stream_get_recenter_offset(local_pos, recenter_threshold)
	if offset != Vector2i.ZERO:
		recenter(offset)
		local_pos = terrain.to_local(focus.global_position)
	stats = data.stream_update(local_pos, load_radius, unload_radius, uploads_per_frame, max_inflight)


## Shifts the data window by `offset` regions and moves the grouped nodes so nothing visibly moves
func recenter(offset: Vector2i) -> void:
	var data: Terrain3DData = terrain.data
	if data.stream_shift(offset) != OK:
		return
	var world_shift := Vector3(offset.x, 0.0, offset.y) * float(terrain.region_size) * terrain.vertex_spacing
	for n: Node in get_tree().get_nodes_in_group(GROUP):
		var n3: Node3D = n as Node3D
		if n3 != null and n3 != terrain:
			n3.global_position -= world_shift
	origin_shifted.emit(world_shift, offset)


## Global (infinite-grid) world position of a node-local position, for save games, quests and AI
func to_global_world(p_position: Vector3) -> Vector3:
	var o: Vector2i = terrain.data.get_stream_origin()
	return p_position + Vector3(o.x, 0.0, o.y) * float(terrain.region_size) * terrain.vertex_spacing
