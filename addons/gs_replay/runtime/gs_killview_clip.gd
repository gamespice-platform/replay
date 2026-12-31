class_name GSKillViewClip
extends RefCounted

## Reads a killer-view clip (from [method GSKillViewRing.clip_for]) as a [GSKillcamBuffer]
## whose frames are {p, q, fov, cur, aux}; [code]GSSimKillcam.view_at[/code] turns a sample of it back into a view.

## Kill event kind in the buffer; the kill is at time 0.
const KIND_KILL := &"kill"

## A clip longer than this is refused: the sender is not ours.
const MAX_SAMPLES := 4096


## The buffer for [param clip], failing with CODE_PARSE for anything that is not a clip.
static func to_buffer(clip: Dictionary) -> GSResult:
	var buffer := GSKillcamBuffer.new()
	buffer.window_seconds = 120.0
	buffer.max_frames = MAX_SAMPLES
	var error := GSSimKillcam.read_clip(clip, buffer)
	if not error.is_empty():
		return GSResult.fail(GSError.CODE_PARSE, error)
	return GSResult.success(buffer)


## A clip and its info as one event body of at most [param max_bytes]; a long clip is thinned
## (every other sample, again) rather than refused.
static func pack(clip: Dictionary, info: Dictionary, max_bytes: int = 15000) -> PackedByteArray:
	var thin := clip.duplicate()
	var flat: PackedFloat32Array = thin.get("f", PackedFloat32Array())
	var stride := GSKillViewRing.STRIDE
	var bytes := var_to_bytes({"clip": thin, "info": info})
	while bytes.size() > max_bytes and flat.size() / stride > 4:
		var kept := PackedFloat32Array()
		for row in range(0, flat.size() / stride, 2):
			kept.append_array(flat.slice(row * stride, (row + 1) * stride))
		flat = kept
		thin["f"] = flat
		bytes = var_to_bytes({"clip": thin, "info": info})
	return bytes


## Reads a [method pack] body: {ok, clip, info}. Never decodes objects.
static func unpack(body: PackedByteArray) -> Dictionary:
	var out := {"ok": false, "clip": {}, "info": {}}
	var value: Variant = bytes_to_var(body) if not body.is_empty() else null
	if value is Dictionary and (value as Dictionary).get("clip") is Dictionary:
		out["clip"] = (value as Dictionary)["clip"]
		var info: Variant = (value as Dictionary).get("info", {})
		out["info"] = info if info is Dictionary else {}
		out["ok"] = true
	return out
