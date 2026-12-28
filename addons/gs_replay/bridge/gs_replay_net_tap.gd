class_name GSReplayNetTap
extends RefCounted

## Records the payloads a netcode manager sends through its [code]send_fn[/code], for one [member peer_id] (-1: all).
## One peer only: each peer's deltas decode against its own acks, so mixed streams decode as neither.
## The payloads are deltas, so seeking needs the game's [member GSReplayRecorder.keyframe_fn].

const CHANNEL := "replay"

var recorder: GSReplayRecorder = null

## [code]func() -> int[/code]. Empty reads [code]manager.clock.tick[/code] if there is one.
var tick_fn: Callable = Callable()

var channel: StringName = &"net"

## The peer whose stream is recorded. 0 (broadcast) sends are always recorded, since they
## reach it too. -1 records every peer.
var peer_id: int = -1

## Sends and records (gs-sim's [code]GSSimReplayNetTap[/code]); its `send` is the manager's send_fn while attached.
var _native: RefCounted = GSNativeHooks.make(&"GSSimReplayNetTap", "net payloads are not recorded to a replay")
var _manager: Object = null
var _original: Callable = Callable()
var _wrapper: Callable = Callable()
var _recorded: int = 0
var _bytes: int = 0


func attach(manager: Object) -> GSResult:
	if manager == null or not ("send_fn" in manager):
		return GSResult.fail(GSError.CODE_INVALID, "That has no send_fn to record.")
	if _native == null:
		return GSResult.fail(GSError.CODE_STATE, "A net tap needs GameSpice Sim's native library.")
	detach()
	_manager = manager
	var current: Variant = manager.get("send_fn")
	_original = current if current is Callable else Callable()
	_native.call(&"serve", self)
	_wrapper = Callable(_native, &"send")
	manager.set("send_fn", _wrapper)
	return GSResult.success(self)


## Puts the original send_fn back — but only if the manager still holds this tap's, so a
## host that replaced it since is not undone.
func detach() -> void:
	if _manager != null and is_instance_valid(_manager):
		var current: Variant = _manager.get("send_fn")
		if current is Callable and current == _wrapper:
			_manager.set("send_fn", _original)
	_manager = null
	_original = Callable()


## Asked by the native half when the recorder turned a payload down.
func _refused(_to_peer: int, result: GSResult) -> void:
	GSLog.debug(CHANNEL, "net payload not recorded", {"why": str(result.error)})


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"replay net tap: %s, peer %s, %d payload(s), %d bytes" % [
			"attached" if _manager != null else "detached",
			"all" if peer_id < 0 else str(peer_id), _recorded, _bytes,
		],
	])
