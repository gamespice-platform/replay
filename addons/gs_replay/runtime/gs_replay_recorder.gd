class_name GSReplayRecorder
extends RefCounted

## The front door: what the server decided, tick by tick, on named channels. Not a Node.
## Call [method advance] at the top of each tick, before that tick's records, so a keyframe is the
## state after everything recorded before it. Records the authority's view, not a client's.

const CHANNEL := "replay"

## What [code]GSSimReplayLog[/code]'s calls answer.
const _SEALED := 1
const _BAD_CHANNEL := 2
const _BACKWARDS := 3
const _TOO_BIG := 4
const _HOLDS_OBJECT := 5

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
func advance(tick: int) -> GSResult:
	if not _recording:
		return GSResult.fail(GSError.CODE_STATE, "Not recording.")
	var status: int = _log.call(&"advance", tick, chunk_ticks, compression)
	if status == _BACKWARDS:
		return _refuse_backwards(tick)
	var sealed := _deliver() if status == _SEALED else GSResult.success(null)
	if keyframe_fn.is_valid() and keyframe_interval_ticks > 0 \
			and (_last_keyframe_tick < 0 or tick - _last_keyframe_tick >= keyframe_interval_ticks):
		var state: Variant = keyframe_fn.call(tick)
		var kf := keyframe(tick, state)
		if not kf.ok:
			return kf
	return sealed


## Records opaque bytes. The cheapest path, and the one a netcode snapshot takes.
func record(tick: int, channel: StringName, data: PackedByteArray) -> GSResult:
	if not _recording:
		return GSResult.fail(GSError.CODE_STATE, "Not recording.")
	return _taken(_log.call(&"record", tick, channel, data, _limits(), compression), tick, channel)


## Records a plain-data Variant — a Dictionary, an Array, numbers, strings, vectors.
## Objects are refused: see [method GSReplayFormat.contains_object].
func record_value(tick: int, channel: StringName, value: Variant) -> GSResult:
	if not _recording:
		return GSResult.fail(GSError.CODE_STATE, "Not recording.")
	return _taken(_log.call(&"record_value", tick, channel, value, _limits(), compression), tick, channel)


## Records the whole state at [param tick] — the state after every record so far. Seals
## the current chunk and begins the next with it, which is what makes it seekable.
func keyframe(tick: int, state: Variant) -> GSResult:
	if not _recording:
		return GSResult.fail(GSError.CODE_STATE, "Not recording.")
	var status: int = _log.call(&"keyframe", tick, state, max_record_bytes, compression)
	if status == _BACKWARDS:
		return _refuse_backwards(tick)
	if status == _HOLDS_OBJECT:
		_refused += 1
		return GSResult.fail(GSError.CODE_INVALID, "A keyframe holds plain data only.", "tick %d" % tick)
	if status == _TOO_BIG:
		_refused += 1
		# Waits the whole interval before the next one: [method advance] would otherwise capture
		# and encode the state again at every tick, only to refuse it again.
		_last_keyframe_tick = tick
		var why := "keyframe at tick %d: over the limit of %d bytes" % [tick, max_record_bytes]  # perf-lint: allow all refused keyframe only, once an interval
		if not _oversize_warned:
			_oversize_warned = true
			GSLog.warn(CHANNEL, "keyframe over the record limit; seeking replays from the one before", {"why": why})  # perf-lint: allow all once a recording
		return GSResult.fail(GSError.CODE_QUOTA, "A replay record is larger than the limit.", why)
	_last_keyframe_tick = tick
	_keyframes += 1
	return _deliver() if status == _SEALED else GSResult.success(null)


func _limits() -> Vector3i:
	return Vector3i(chunk_ticks, chunk_bytes, max_record_bytes)


## What a record call's status means to the caller.
func _taken(status: int, tick: int, channel: StringName) -> GSResult:
	match status:
		_SEALED:
			return _deliver()
		_BAD_CHANNEL:
			_refused += 1
			return GSResult.fail(GSError.CODE_INVALID, "That channel name is not available.", "'%s'" % channel)
		_BACKWARDS:
			return _refuse_backwards(tick)
		_TOO_BIG:
			_refused += 1
			return GSResult.fail(
				GSError.CODE_QUOTA,
				"A replay record is larger than the limit.",
				"channel %s at tick %d: limit %d" % [channel, tick, max_record_bytes]
			)
		_HOLDS_OBJECT:
			_refused += 1
			return GSResult.fail(
				GSError.CODE_INVALID,
				"A replay record holds plain data only.",
				"channel %s at tick %d carried an object" % [channel, tick]
			)
	return GSResult.success(null)


func _refuse_backwards(tick: int) -> GSResult:
	_refused += 1
	# Refused rather than sorted in: every seek and every chunk boundary assumes the stream
	# only moves forward, and a record that arrives late is a bug in the caller's tick.
	return GSResult.fail(
		GSError.CODE_INVALID,
		"Replay ticks only move forward.",
		"tick %d after %d" % [tick, _log.call(&"last_tick")]
	)


## Hands a freshly sealed chunk to the file and the ring.
func _deliver() -> GSResult:
	var parts: Array = _log.call(&"take_chunk")
	if parts.is_empty():
		return GSResult.success(null)
	var chunk := GSReplayChunk.from_parts(parts)
	_chunks += 1

	var result := GSResult.success(chunk)
	if writer != null and writer.is_open():
		var wrote := writer.write_chunk(chunk)
		if not wrote.ok:
			# Finish what is there so the file on disk is complete and verifiable rather than
			# a truncated one that reads like a crash.
			var finished := writer.finish()
			GSLog.warn(CHANNEL, "replay file stopped", {
				"path": writer.path, "why": str(wrote.error),
				"finished": finished.ok,
			})
			file_stopped.emit(wrote)
			result = wrote
	if ring != null:
		ring.push(chunk)
	chunk_sealed.emit(chunk)
	return result


func _seal() -> GSResult:
	if _log == null or not _log.call(&"seal", compression):
		return GSResult.success(null)
	return _deliver()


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


func _totals() -> Vector2i:
	return _log.call(&"totals") if _log != null else Vector2i.ZERO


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
