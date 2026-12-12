Open World Streaming
====================

Normal mode rebuilds the height, control and color `Texture2DArray`s from every region on each add/remove. With dozens of regions that blocks the main thread for hundreds of milliseconds to seconds. **Streaming mode** allocates the arrays once with a fixed number of layers and then touches one layer per change. It also adds a floating origin, so the world size is no longer limited by the 32x32 region map nor by float32 precision.

Measured on Windows/Vulkan (RX 7900 XTX), debug build, 1024 m regions, 8x8 resident, one column (8 regions) in and out: **1259 ms** (add/remove + `update_maps`) vs **~47 ms** (streaming, of which ~13 ms removals and ~34 ms adds). Shifting the origin: ~11 ms (collision + instancer rebuild), ~0 ms for the data itself.

## How it works

* `enable_streaming(capacity)` allocates `capacity` layers (VRAM is reserved up front).
* `stream_add_region()` uploads one layer. `stream_remove_region()` moves the last active region into the freed layer (one upload) and saves the removed one first if it is modified.
* `stream_shift(offset)` re-bases every region location by `-offset` and rewrites only the 32x32 region map. No texture is uploaded.
* Region locations are **relative to a movable window**. `get_stream_origin()` is the window's offset in the infinite grid. Region files are named by the **global** location (`terrain3d_+12_-03.res`), so unlimited files exist on disk while at most 32x32 are addressable at once.
* `stream_scan_directory()` + `stream_update()` do budgeted asynchronous streaming: disk read and decode run on worker threads (`ResourceLoader.load_threaded_request`), the main thread only uploads `max_uploads` finished regions per call and unloads far ones.

## Quick start (GDScript)

Add a `Terrain3DStreamer` node, set `terrain` and `focus`, and put every Node3D that must follow origin shifts in the group `terrain3d_origin_shift`. Or by hand:

```gdscript
var data: Terrain3DData = terrain.data
data.enable_streaming(121)                 # (2*5+1)^2 layers
data.stream_scan_directory("res://terrain_data")

func _physics_process(_dt):
    var p: Vector3 = terrain.to_local(player.global_position)
    var off: Vector2i = data.stream_get_recenter_offset(p, 6)
    if off != Vector2i.ZERO:
        data.stream_shift(off)
        var shift := Vector3(off.x, 0, off.y) * terrain.region_size * terrain.vertex_spacing
        for n in get_tree().get_nodes_in_group("terrain3d_origin_shift"):
            n.global_position -= shift      # same frame
        p = terrain.to_local(player.global_position)
    data.stream_update(p, 4, 5, 2, 4)       # load radius, unload radius, uploads/frame, loads in flight
```

Keep `recenter_threshold + load_radius <= 15`. Use `Terrain3DStreamer.to_global_world()` (or `get_stream_origin()`) for save games, quests and AI so they keep a stable global coordinate.

## Notes and limits

* While streaming, `add_region`, `remove_region`, `update_maps` and `save_directory` are streaming-aware. `load_directory`, `change_region_size` and `set_region_locations` leave or refuse streaming mode.
* A `Terrain3DRegion` can only hold a location within -16..15, so files for regions beyond that are saved by `stream_remove_region`/`stream_save_modified` with the global name, and the in-memory region always carries its window-local location.
* The collision (dynamic mode) is only rebuilt when a changed region overlaps the area around the collision target, or after a shift. Full collision is rebuilt on every commit (not recommended for streaming).
* Instances (instancer) travel with their region through shifts and are dropped with the region on unload.
* Distant terrain beyond the streamed radius is not drawn. A second, coarse `Terrain3D` node (large `vertex_spacing`) can provide the far field.
* Not yet streamed: navigation meshes (bake per area).
