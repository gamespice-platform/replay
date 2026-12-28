class_name GSKillcamBuffer
extends RefCounted
## The last few seconds of what a client drew, in memory, for a killcam: timed frames and events.
## Opaque Dictionaries, ordered and bounded in gs-sim (GSSimKillcamRing); uncompressed so any instant samples cheaply.
## Without the native library nothing is held and nothing replays.

const _DYNAMIC := &"GSSimKillcamRing"

## How far back frames and events are kept, seconds.
var window_seconds: float = 8.0:
	set(v):
		window_seconds = v
		if _ring != null:
			_ring.set(&"window_seconds", v)
## The most frames held, whatever their spacing (a 240 Hz display would otherwise fill it).
var max_frames: int = 1024:
	set(v):
		max_frames = v
		if _ring != null:
			_ring.set(&"max_frames", v)
## The most events held.
var max_events: int = 64:
	set(v):
		max_events = v
		if _ring != null:
			_ring.set(&"max_events", v)

static var _asked: bool = false

var _ring: RefCounted = null


func _init() -> void:
	if ClassDB.class_exists(_DYNAMIC):
		_ring = ClassDB.instantiate(_DYNAMIC)
	elif not _asked:
		_asked = true
		push_error("gs-replay: the killcam needs the gs-sim native library; nothing is recorded")


## Adds what was drawn at [param time]. A time not after the last frame's is refused (false).
func push_frame(time: float, frame: Dictionary) -> bool:
	return _ring != null and bool(_ring.call(&"push", time, frame)) # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)


## Remembers that [param kind] happened at [param time] (a kill, a shot), with its data.
func note_event(time: float, kind: StringName, data: Dictionary = {}) -> void:
	if _ring != null:
		_ring.call(&"note", time, kind, data)


## The newest event of [param kind] as {time, kind, data}, or {} if none is held. With a [param field], only an
## event whose data holds [param value] there.
func last_event(kind: StringName, field: String = "", value: Variant = null) -> Dictionary:
	return _ring.call(&"last_event", kind, field, value) if _ring != null else {}


## Events from [param from] to [param to], inclusive, oldest first.
func events_between(from: float, to: float, kind: StringName = &"") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _ring != null:
		out.assign(_ring.call(&"events_between", from, to, kind))
	return out


## Frames from [param from] to [param to], inclusive, as {time, frame}, oldest first.
func frames_between(from: float, to: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _ring != null:
		out.assign(_ring.call(&"frames_between", from, to))
	return out


## The two frames around [param time] and how far between them it is:
## {time, a, b, alpha}. Before the first frame or after the last it clamps; {} when empty.
func sample(time: float) -> Dictionary:
	return _ring.call(&"sample", time) if _ring != null else {} # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a frame)


func oldest_time() -> float:
	return _ring.call(&"oldest") if _ring != null else 0.0


func newest_time() -> float:
	return _ring.call(&"newest") if _ring != null else 0.0


## Whether frames are held from [param from] to [param to].
func covers(from: float, to: float) -> bool:
	return frame_count() > 0 and oldest_time() <= from and newest_time() >= to


func frame_count() -> int:
	return _ring.call(&"frame_count") if _ring != null else 0


func event_count() -> int:
	return _ring.call(&"event_count") if _ring != null else 0


func clear() -> void:
	if _ring != null:
		_ring.call(&"clear")


func describe() -> Dictionary:
	return {
		"frames": frame_count(), "events": event_count(), "refused": int(_ring.get(&"refused")) if _ring != null else 0,
		"from": oldest_time(), "to": newest_time(), "window_seconds": window_seconds,
	}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray([
		"killcam buffer: %d frame(s) %.2f-%.2f s, %d event(s), window %.1f s, %d refused" % [
			d["frames"], d["from"], d["to"], d["events"], window_seconds, d["refused"],
		],
	])
