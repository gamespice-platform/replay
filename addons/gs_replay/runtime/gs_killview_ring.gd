class_name GSKillViewRing
extends RefCounted

## Server side of the kill-cam: a small ring of recent view samples per entity (player or bot),
## and the clip of a killer's view cut when somebody dies. Records nothing while the rules are off.

const CHANNEL := "replay.killview"

## Floats per sample: time, position 3, rotation 4, fov, cursor 2, then [constant AUX] game-defined.
## 23 floats at 30 Hz (`mp_killview_hz`) is 2760 bytes a second of view; a 4 s clip about 11 KB.
const STRIDE := 23

## Game-defined floats per sample (held weapon, aim, ammo, spread, the last shot's recoil...) a presenter redraws the killer's screen from.
const AUX := 12

## The clip format: 3 has [constant AUX] 12; a 2 (8 aux) still reads, padded.
const VERSION := 3

## Most entities tracked; a view of each costs a few KiB.
var max_entities: int = 256

## GameSpice Sim's class holding one entity's samples natively,
## reached by name so this addon loads without the extension.
const NATIVE_TRACK_CLASS := &"GSSimKillViewTrack"

var rules: GSKillViewRules = null

var _tracks: Dictionary = {}
## id -> time of its newest kept sample.
var _newest: Dictionary = {}
var _pending: Array[Dictionary] = []


func _init(p_rules: GSKillViewRules = null) -> void:
	rules = p_rules if p_rules != null else GSKillViewRules.new()


## Notes where [param id] looked at [param time]; [param cursor] is its crosshair in 0..1 screen
## space. False when off, too soon after the last sample (rate), or the entity table is full.
func record(id: Variant, time: float, xform: Transform3D, fov: float, cursor: Vector2 = Vector2(0.5, 0.5), aux: PackedFloat32Array = PackedFloat32Array()) -> bool:
	if not rules.enabled or not is_due(id, time):
		return false
	var track: Object = _tracks.get(id)
	if track == null:
		if _tracks.size() >= max_entities:
			return false
		track = _new_track(track_cap())
		if track == null:
			return false
		_tracks[id] = track
	track.record(time, xform, fov, cursor if rules.include_cursor else Vector2.ZERO, aux)
	_newest[id] = time
	return true


## Whether [method record] would keep a sample of [param id] at [param time] by the rate
## ([member GSKillViewRules.record_hz]): true for an entity with none. Ask it before building a view
## that may be refused. The table being full is not checked here.
func is_due(id: Variant, time: float) -> bool:
	var last: Variant = _newest.get(id)
	return last == null or time - float(last) >= 1.0 / rules.record_hz - 0.0001


## Samples one entity's track holds: the rules' whole history at their rate.
func track_cap() -> int:
	return maxi(int(ceil(rules.history_seconds() * rules.record_hz)) + 2, 4)


static var _asked := false


# Null, said once, without GameSpice Sim: then nothing is recorded and no kill view is sent.
func _new_track(cap: int) -> Object:
	if not ClassDB.class_exists(NATIVE_TRACK_CLASS):
		if not _asked:
			_asked = true
			push_error("The kill view records through GameSpice Sim's %s, which is not loaded." % NATIVE_TRACK_CLASS)
		return null
	var track: Object = ClassDB.instantiate(NATIVE_TRACK_CLASS)
	track.call(&"setup", cap)
	return track


## Remembers a death so [method collect] can send the clip once [member GSKillViewRules.post_seconds]
## have passed. Fails with CODE_STATE when off, a suicide, or the killer has no recorded view.
func note_kill(killer: Variant, victim: Variant, time: float, info: Dictionary = {}) -> GSResult:
	if not rules.enabled:
		return GSResult.fail(GSError.CODE_STATE, "The kill view is off.")
	if (typeof(killer) == typeof(victim) and killer == victim) or not _tracks.has(killer):
		return GSResult.fail(GSError.CODE_STATE, "No recorded view for the killer.", str(killer))
	_pending.append({"killer": killer, "victim": victim, "time": time, "info": info})
	return GSResult.success()


## The ready clips at [param now]: [{victim, killer, clip}]. A clip that cannot be cut is dropped.
func collect(now: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var keep: Array[Dictionary] = []
	for p in _pending:
		if now < float(p["time"]) + rules.post_seconds:
			keep.append(p)
			continue
		var res := clip_for(p["killer"], float(p["time"]), p["info"])
		if res.ok:
			out.append({"victim": p["victim"], "killer": p["killer"], "clip": res.value})
		else:
			GSLog.debug(CHANNEL, "kill clip dropped", {"killer": str(p["killer"]), "why": res.error.message})
	_pending = keep
	return out


## The wire form of [param killer]'s view around [param kill_time]: plain Variants (no objects),
## times relative to the kill, ready for [method GSKillViewClip.to_buffer].
func clip_for(killer: Variant, kill_time: float, info: Dictionary = {}) -> GSResult:
	var track: Object = _tracks.get(killer)
	if track == null or track.samples() == 0:
		return GSResult.fail(GSError.CODE_STATE, "No recorded view for the killer.", str(killer))
	var from := kill_time - rules.lead_seconds
	var to := kill_time + rules.post_seconds
	var flat: PackedFloat32Array = track.clip(from, to, kill_time)
	if flat.is_empty():
		return GSResult.fail(GSError.CODE_STATE, "The killer's view does not cover the kill.", str(killer))
	return GSResult.success({
		"v": VERSION, "killer": killer, "cursor": rules.include_cursor, "f": flat, "info": info,
	})


func forget(id: Variant) -> void:
	_tracks.erase(id)
	_newest.erase(id)


func clear() -> void:
	_tracks.clear()
	_newest.clear()
	_pending.clear()


func entity_count() -> int:
	return _tracks.size()


func sample_count(id: Variant) -> int:
	var track: Object = _tracks.get(id)
	return 0 if track == null else track.samples()


func pending_count() -> int:
	return _pending.size()


func describe() -> Dictionary:
	return {"enabled": rules.enabled, "entities": _tracks.size(), "pending": _pending.size()}


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"killview ring: %s, %d entit(ies), %d pending kill(s)" % [
			"on" if rules.enabled else "off", _tracks.size(), _pending.size(),
		],
	])
