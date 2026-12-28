class_name GSReplayRecorder
extends RefCounted

## The front door: what the server decided, tick by tick, on named channels. Not a Node.
## Call [method advance] at the top of each tick, before that tick's records, so a keyframe is the
## state after everything recorded before it. Records the authority's view, not a client's.

const CHANNEL := "replay"

## What [code]GSSimReplayLog[/code]'s calls answer.

## A chunk was sealed. Emitted for the file and the ring alike.
signal chunk_sealed(chunk: GSReplayChunk)

## Writing to the file stopped: a size limit or an I/O error. The ring, if any, carries on.
signal file_stopped(result: GSResult)

## Ticks a chunk may span before it is sealed. This is the most a crash can lose.
var chunk_ticks: int = 64

## Record bytes a chunk may hold before it is sealed, whatever its span.
var chunk_bytes: int = 256 << 10

## Ticks between automatic keyframes. 0: only the keyframes the game calls for.
var keyframe_interval_ticks: int = 640

## [code]func(tick: int) -> Variant[/code]: the game's whole state, as plain data. Called
## by [method advance]. Without one there are no automatic keyframes, and a seek replays
## from the first record — correct, and slow for a long match.
var keyframe_fn: Callable = Callable()

## A [code]GSReplayFormat.COMPRESSION_*[/code] mode.
var compression: int = GSReplayFormat.COMPRESSION_ZSTD

## A single record larger than this is refused.
var max_record_bytes: int = 1 << 20

## A file stops growing at this many bytes and is finished cleanly. 0 is unbounded.
var max_file_bytes: int = 0

## Where sealed chunks are also kept in memory, for [method save_clip]. Optional.
var ring: GSReplayRing = null

var header: GSReplayHeader = null
var writer: GSReplayWriter = null

var _key: PackedByteArray = PackedByteArray()
var _recording: bool = false
## The unsealed records, their encoding and the tick order.
var _log: RefCounted = GSNativeHooks.make(&"GSSimReplayLog", "nothing is recorded to a replay")
## Records into [member _log] and delivers its sealed chunks (gs-sim's [code]GSSimReplayGlue[/code]).
var _glue: RefCounted = GSNativeHooks.make(&"GSSimReplayGlue", "nothing is recorded to a replay")
var _last_keyframe_tick: int = -1
var _keyframes: int = 0
var _refused: int = 0
var _chunks: int = 0
var _oversize_warned: bool = false


## Takes the chunking, keyframe, compression and size settings from [param config],
## converting its seconds with [param tick_rate].
func configure(config: GSReplayConfig, tick_rate: int) -> GSResult:
	var valid := config.validate()
	if not valid.ok:
		return valid
	chunk_ticks = maxi(1, int(round(config.chunk_seconds * tick_rate)))
	chunk_bytes = config.chunk_kib << 10
	keyframe_interval_ticks = int(round(config.keyframe_seconds * tick_rate))
	compression = GSReplayFormat.compression_from_name(config.compression)
	max_record_bytes = config.max_record_kib << 10
	max_file_bytes = config.max_file_mib << 20
	if config.ring_seconds > 0.0:
		if ring == null:
			ring = GSReplayRing.new()
		ring.window_ticks = int(ceil(config.ring_seconds * tick_rate))
		ring.max_bytes = config.ring_max_mib << 20
	else:
		ring = null
	return GSResult.success(self)


func _init() -> void:
	if _glue != null:
		_glue.serve(self, GSResult, GSReplayChunk, GSLog.warn,
			Vector3i(GSError.CODE_STATE, GSError.CODE_INVALID, GSError.CODE_QUOTA))


## Begins recording. [param path] empty records to the ring only, which is how a server
## keeps evidence without writing every match to disk.
func start(p_header: GSReplayHeader, path: String = "", key: PackedByteArray = PackedByteArray()) -> GSResult:
	if _recording:
		return GSResult.fail(GSError.CODE_STATE, "Already recording.")
	if _log == null:
		return GSResult.fail(GSError.CODE_STATE, "GameSpice Sim is not loaded, so nothing can be recorded.")
	var valid := p_header.validate()
	if not valid.ok:
		return valid
	if path == "" and ring == null:
		return GSResult.fail(GSError.CODE_INVALID, "Nothing to record to: give a path, a ring, or both.")
	header = p_header
	_key = key
	writer = null
	if path != "":
		var w := GSReplayWriter.new()
		w.max_file_bytes = max_file_bytes
		var opened := w.open(path, header, key)
		if not opened.ok:
			return opened.wrap("Could not start recording.")
		writer = w
	# What the ring held belongs to the previous recording: its ticks and map are not these.
	if ring != null:
		ring.clear()
	_recording = true
	_log.call(&"clear")
	_last_keyframe_tick = -1
	_oversize_warned = false
	GSLog.info(CHANNEL, "recording", {
		"game": header.game, "map": header.map, "path": path if path != "" else "(ring only)",
	})
	return GSResult.success(self)


func is_recording() -> bool:
	return _recording


func is_recording_to_file() -> bool:
	return _recording and writer != null and writer.is_open()


## Call at the top of every server tick, before anything of that tick is recorded. Seals a
## chunk that has run long and takes an automatic keyframe when one is due.
# native-twin: GSSimReplayGlue.advance
func advance(tick: int) -> GSResult:
	return _glue.advance(tick)


## Records opaque bytes. The cheapest path, and the one a netcode snapshot takes.
# native-twin: GSSimReplayGlue.record
func record(tick: int, channel: StringName, data: PackedByteArray) -> GSResult:
	return _glue.record(tick, channel, data)


## Records a plain-data Variant — a Dictionary, an Array, numbers, strings, vectors.
## Objects are refused: see [method GSReplayFormat.contains_object].
# native-twin: GSSimReplayGlue.record_value
func record_value(tick: int, channel: StringName, value: Variant) -> GSResult:
	return _glue.record_value(tick, channel, value)


## Records the whole state at [param tick] — the state after every record so far. Seals
## the current chunk and begins the next with it, which is what makes it seekable.
# native-twin: GSSimReplayGlue.keyframe
func keyframe(tick: int, state: Variant) -> GSResult:
	return _glue.keyframe(tick, state)


## What a record call's status means to the caller.
# native-twin: GSSimReplayGlue.taken
func _taken(status: int, tick: int, channel: StringName) -> GSResult:
	return _glue.taken(status, tick, channel)


# native-twin: GSSimReplayGlue.seal
func _seal() -> GSResult:
	return _glue.seal() if _glue != null else GSResult.success(null)


## Seals whatever is pending now. A host about to do something risky can call this so a
## crash loses nothing recorded so far.
func flush() -> GSResult:
	return _seal()


## Stops recording, finishing the file. Returns the file's evidence Dictionary, or an
## empty one when recording only to the ring.
func stop() -> GSResult:
	if not _recording:
		return GSResult.fail(GSError.CODE_STATE, "Not recording.")
	var sealed := _seal()
	_recording = false
	var evidence := {}
	if writer != null:
		var done := writer.finish()
		if not done.ok:
			return done
		evidence = done.value
	GSLog.info(CHANNEL, "recording stopped", {
		"records": _totals().x, "keyframes": _keyframes, "chunks": _chunks, "refused": _refused,
	})
	if not sealed.ok and sealed.code() != GSError.CODE_QUOTA:
		return sealed
	return GSResult.success(evidence)


## Writes the last [param seconds] of the ring to [param path] as a complete replay.
## Seals what is pending first, so the clip runs up to the last thing recorded. The clip is
## keyed with the recording's key unless [param key] names another.
func save_clip(path: String, seconds: float = 0.0, key: PackedByteArray = PackedByteArray()) -> GSResult:
	if ring == null:
		return GSResult.fail(GSError.CODE_STATE, "This recorder has no ring to save from.")
	if header == null:
		return GSResult.fail(GSError.CODE_STATE, "Nothing has been recorded.")
	_seal()
	return ring.save(path, header, seconds, key if not key.is_empty() else _key)


# native-twin: GSSimReplayLog.totals
func _totals() -> Vector2i:
	return _log.totals() if _log != null else Vector2i.ZERO


func describe() -> Dictionary:
	return {
		"recording": _recording,
		"to_file": is_recording_to_file(),
		"records": _totals().x,
		"record_bytes": _totals().y,
		"keyframes": _keyframes,
		"chunks": _chunks,
		"refused": _refused,
		"pending": _log.call(&"pending_count") if _log != null else 0,
		"last_tick": _log.call(&"last_tick") if _log != null else -1,
	}


func describe_lines() -> PackedStringArray:
	var d := describe()
	var lines := PackedStringArray([
		"replay recorder: %s, %d record(s) in %d chunk(s), %d keyframe(s), %d refused, last tick %d" % [
			"recording" if _recording else "stopped", d["records"], d["chunks"],
			d["keyframes"], d["refused"], d["last_tick"],
		],
	])
	if writer != null:
		lines.append_array(writer.describe_lines())
	if ring != null:
		lines.append_array(ring.describe_lines())
	return lines
